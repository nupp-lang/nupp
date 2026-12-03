/**
 * @file
 * @brief Tracks child processes and completes watches on the reactor owner
 * thread.
 *
 * Process completions on the reactor's owner thread. No callback holds guest
 * state. The child record survives both result collection and uv_close.
 */
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#elif defined(__APPLE__)
#define _DARWIN_C_SOURCE
#else
#define _POSIX_C_SOURCE 200809L
#endif
#include "process.h"
#include "reactor.h"
#include <uv.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include "winpipe.h"
#include <io.h>
#else
#include <unistd.h>
#endif

#ifdef __APPLE__
#include <libproc.h>
#endif

typedef struct Wait {
  struct Wait *next;
  uint64_t poller;
} Wait;

typedef struct Child {
  struct Child *next;
  uv_process_t handle;
  Wait *waits;
  uint64_t id;
  int64_t result;
  int closed, consumed;

  /* Whether the child leads a process group, which a kill then ends. */
  int grouped;
  int killsignal;
#ifdef _WIN32
  HANDLE job;
  uv_timer_t jobtimer;
  int jobclosed;
#endif
} Child;

static _Thread_local Child *children;
static _Thread_local uint64_t issued;
static _Thread_local size_t child_count, wait_count;

/* shortcut: bounded native child and watch records; revisit when the runtime
 * has a larger process admission budget. Closing records count until drained.
 */
enum {
  MAX_CHILDREN = 4096,
  MAX_WAITS = 8192,
  EXITED = 16,
  EVENT_BITS = 5,
  KILL_SIGNAL = 9,
  TERM_SIGNAL = 15,
  STANDARD_STREAMS = 3
};

static Child *child_at (uint64_t id) {
  if (!id) {
    return NULL;
  }

  for (Child *child = children; child; child = child->next) {
    if (child->id == id) {
      return child;
    }
  }

  return NULL;
}

static void dispose (Child *child) {
  if (!child->closed || !child->consumed || child->waits) {
    return;
  }

#ifdef _WIN32

#define JOB_EXIT_BASE UINT32_C(0xe0000000)
#define JOB_CHECK_MILLIS 50

  if (!child->jobclosed) {
    return;
  }

#endif

  Child **at = &children;

  while (*at && *at != child) {
    at = &(*at)->next;
  }

  if (!*at) {
    abort();
  }

  *at = child->next;
  child_count--;
  free(child);
}

static void closed (uv_handle_t *handle) {
  Child *child = handle->data;
  child->closed = 1;
  dispose(child);
}

#ifdef _WIN32

/** The Job Object owns descendants that outlive the root. Its completion
 * notifications can be lost, so release only after querying the kernel. */
static void jobclosed (uv_handle_t *handle) {
  Child *child = handle->data;
  child->jobclosed = 1;
  dispose(child);
}

static void closejob (Child *child) {
  CloseHandle(child->job);
  child->job = NULL;
  uv_close((uv_handle_t *)&child->jobtimer, jobclosed);
}

static int activejob (Child *child) {
  JOBOBJECT_BASIC_ACCOUNTING_INFORMATION counts;

  return QueryInformationJobObject(child->job,
                                   JobObjectBasicAccountingInformation, &counts,
                                   sizeof(counts), NULL) &&
         counts.ActiveProcesses != 0;
}

static void checkjob (uv_timer_t *timer) {
  Child *child = timer->data;

  if (!activejob(child)) {
    closejob(child);
  }
}

static int winerror (int status) {
  switch (status) {
    case UV_EACCES:
      return -EACCES;
    case UV_EBADF:
      return -EBADF;
    case UV_EINVAL:
      return -EINVAL;
    case UV_ENAMETOOLONG:
      return -ENAMETOOLONG;
    case UV_ENOENT:
      return -ENOENT;
    case UV_ENOMEM:
      return -ENOMEM;
    case UV_ENOTDIR:
      return -ENOTDIR;
    case UV_EPERM:
      return -EPERM;
    case UV_ESRCH:
      return -ESRCH;
    default:
      return -EIO;
  }
}

static int openjob (uv_loop_t *loop, Child *child) {
  HANDLE job = CreateJobObjectW(NULL, NULL);

  if (!job) {
    return winerror(uv_translate_sys_error((int)GetLastError()));
  }

  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {0};
  limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;

  if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits,
                               sizeof(limits))) {
    int status = winerror(uv_translate_sys_error((int)GetLastError()));
    CloseHandle(job);

    return status;
  }

  int status = uv_timer_init(loop, &child->jobtimer);

  if (status < 0) {
    CloseHandle(job);

    return winerror(status);
  }

  child->job = job;
  child->jobtimer.data = child;

  return 0;
}

#endif

static void exited (uv_process_t *handle, int64_t code, int signal) {
  Child *child = handle->data;
#ifdef _WIN32

  /* A process can exit on its own between a kill and the IOCP callback. */
  signal = (uint32_t)code == JOB_EXIT_BASE + (unsigned)child->killsignal
               ? child->killsignal
               : 0;

  if (!activejob(child) ||
      uv_timer_start(&child->jobtimer, checkjob, JOB_CHECK_MILLIS,
                     JOB_CHECK_MILLIS) < 0) {
    closejob(child);
  }

#endif
  child->result = signal ? 512 + signal : 256 + (code & 255);
  uv_close((uv_handle_t *)handle, closed);
}

static int64_t start (uv_loop_t *loop, uv_process_options_t *options) {
  if (child_count == MAX_CHILDREN) {
    return -EAGAIN;
  }

  Child *child = calloc(1, sizeof(*child));

  if (!child) {
    return -ENOMEM;
  }

#ifdef _WIN32
  int status = openjob(loop, child);

  if (status < 0) {
    free(child);

    return status;
  }

  status = uv_spawn_with_job(loop, &child->handle, options, child->job);
#else
  int count = options->stdio_count;
  int local[STANDARD_STREAMS];
  int *flags = local;

  if (count > STANDARD_STREAMS) {
    flags = malloc(sizeof(*flags) * (size_t)count);

    if (!flags) {
      free(child);

      return -ENOMEM;
    }
  }

  for (int i = 0; i < count; i++) {
    flags[i] = (options->stdio[i].flags & UV_INHERIT_FD)
                   ? fcntl(options->stdio[i].data.fd, F_GETFL)
                   : -1;
  }

  /* uv_spawn does not drive the loop. The owner publishes the identity
   * before the next loop turn can report even an immediate exit. */
  int status = uv_spawn(loop, &child->handle, options);
  child->grouped = (options->flags & UV_PROCESS_DETACHED) != 0;

  /* libuv can clear O_NONBLOCK on an inherited description shared with
   * this process. Child pipe ends are already blocking. */
  for (int i = 0; i < count; i++) {
    if (flags[i] < 0 || !(flags[i] & O_NONBLOCK)) {
      continue;
    }

    int fd = options->stdio[i].data.fd;
    int current = fcntl(fd, F_GETFL);

    if (current >= 0 && !(current & O_NONBLOCK)) {
      fcntl(fd, F_SETFL, current | O_NONBLOCK);
    }
  }

  if (flags != local) {
    free(flags);
  }

#endif

  child->handle.data = child;
  child->next = children;
  children = child;
  child_count++;

  if (status < 0) {

    /* With three inherited descriptors libuv has no stream to open after
     * spawn. A failed spawn still initializes the process handle. */
    child->consumed = 1;
#ifdef _WIN32
    closejob(child);
    status = winerror(status);
#endif
    uv_close((uv_handle_t *)&child->handle, closed);

    return status;
  }

  child->id = ++issued;

  return (int64_t)((child->id << 32) | (uint32_t)child->handle.pid);
}

char **nupp_process_environ (void) {
  uv_env_item_t *items;
  int count;

  if (uv_os_environ(&items, &count) < 0) {
    return NULL;
  }

  size_t size = ((size_t)count + 1) * sizeof(char *);

  for (int i = 0; i < count; i++) {
    size_t name = strlen(items[i].name), value = strlen(items[i].value);

    if (size > SIZE_MAX - 2 || name > SIZE_MAX - size - 2 ||
        value > SIZE_MAX - size - 2 - name) {
      uv_os_free_environ(items, count);

      return NULL;
    }

    size += name + value + 2;
  }

  char **vector = (char **)malloc(size);

  if (vector) {
    char *bytes = (char *)(vector + count + 1);

    for (int i = 0; i < count; i++) {
      size_t name = strlen(items[i].name), value = strlen(items[i].value);
      vector[i] = bytes;
      memcpy(bytes, items[i].name, name);
      bytes[name] = '=';
      memcpy(bytes + name + 1, items[i].value, value + 1);
      bytes += name + value + 2;
    }

    vector[count] = NULL;
  }

  uv_os_free_environ(items, count);

  return vector;
}

int nupp_process_envsame (const char *left, size_t leftsize, const char *right,
                          size_t rightsize) {
#ifdef _WIN32

  if (!leftsize || !rightsize || leftsize > INT_MAX || rightsize > INT_MAX) {
    return leftsize == rightsize && !leftsize;
  }

  int a = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, left,
                              (int)leftsize, NULL, 0);
  int b = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, right,
                              (int)rightsize, NULL, 0);

  if (!a || !b) {
    return 0;
  }

  wchar_t *wide = malloc(((size_t)a + (size_t)b) * sizeof(*wide));

  if (!wide) {
    return 0;
  }

  int same = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, left,
                                 (int)leftsize, wide, a) == a &&
             MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, right,
                                 (int)rightsize, wide + a, b) == b &&
             CompareStringOrdinal(wide, a, wide + a, b, TRUE) == CSTR_EQUAL;
  free(wide);

  return same;
#else

  return leftsize == rightsize && memcmp(left, right, leftsize) == 0;
#endif
}

int nupp_process_signal (int64_t pid, int64_t signal) {
  if (pid <= 0 || pid > INT_MAX || signal < 0 || signal > INT_MAX) {
    return -EINVAL;
  }

  int status = uv_kill((int)pid, (int)signal);
#ifdef _WIN32

  return status < 0 ? winerror(status) : status;
#else

  return status;
#endif
}

uint64_t nupp_process_cpus (void) {
  return uv_available_parallelism();
}

const char *nupp_process_systemname (uint64_t field) {
  switch (field) {
    case 0:
#ifdef _WIN32

      return "windows";
#elif defined(__APPLE__)

      return "macos";
#else

      return "linux";
#endif
    case 1:
#if defined(__aarch64__) || defined(__arm64__) || defined(_M_ARM64)

      return "aarch64";
#else

      return "x86_64";
#endif
    case 2:
      return "little";
    default:
      return NULL;
  }
}

#ifndef _WIN32
static const char *path_of (char **env) {
  for (; env && *env; ++env) {
    if (strncmp(*env, "PATH=", 5) == 0) {
      return *env + 5;
    }
  }

  return NULL;
}

static int64_t spawn_path (uv_loop_t *loop, uv_process_options_t *options,
                           const char *path) {
  const char *file = options->file;
  size_t namelen = strlen(file);
  size_t pathlen = path ? strlen(path) : 0;

  if (namelen > SIZE_MAX - 3 || pathlen > SIZE_MAX - namelen - 3) {
    return -ENAMETOOLONG;
  }

  size_t capacity = pathlen + namelen + 3;
  char *candidate = malloc(capacity);

  if (!candidate) {
    return -ENOMEM;
  }

  int64_t status = -ENOENT;
  int denied = 0;
  const char *at = path ? path : "";

  for (;;) {
    const char *end = strchr(at, ':');
    size_t length = end ? (size_t)(end - at) : strlen(at);

    if (length > INT_MAX) {
      status = -ENAMETOOLONG;
      break;
    }

    int written = snprintf(candidate, capacity, "%.*s/%s",
                           length ? (int)length : 1, length ? at : ".", file);

    if (written < 0 || (size_t)written >= capacity) {
      status = -ENAMETOOLONG;
      break;
    }

    options->file = candidate;
    status = start(loop, options);

    if (!path) {
      break;
    }

    if (status != -ENOENT && status != -ENOTDIR && status != -EACCES) {
      break;
    }

    if (status == -EACCES) {
      denied = 1;
    }

    if (!end) {
      status = denied ? -EACCES : -ENOENT;
      break;
    }

    at = end + 1;
  }

  free(candidate);

  return status;
}
#endif

#ifdef _WIN32
static int system_shell (char *path, size_t room) {
  wchar_t directory[MAX_PATH];
  UINT length = GetSystemDirectoryW(directory, MAX_PATH);

  if (!length || length >= MAX_PATH) {
    return UV_ENOENT;
  }

  int count =
      WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, directory, -1, path,
                          (int)(room - sizeof("\\cmd.exe")), NULL, NULL);

  if (!count) {
    return UV_ENOENT;
  }

  memcpy(path + count - 1, "\\cmd.exe", sizeof("\\cmd.exe"));

  return 0;
}

static int64_t start_shell (uv_loop_t *loop, uv_process_options_t *options) {
  char local[4 * MAX_PATH + sizeof("\\cmd.exe")];
  char *path = local;
  size_t room = sizeof(local);
  int status = uv_os_getenv("COMSPEC", local, &room);

  if (status == UV_ENOBUFS) {
    path = malloc(room);

    if (!path) {
      return -ENOMEM;
    }

    status = uv_os_getenv("COMSPEC", path, &room);
  }
  else if (status == UV_ENOENT) {
    status = system_shell(local, sizeof(local));
  }

  int64_t result;

  if (status < 0) {
    result = winerror(status);
  }
  else if (!*path) {
    result = -ENOENT;
  }
  else {
    /* cmd parses the text after /C itself. The final argument already has
     * the outer quotes /S strips. */
    options->file = path;
    options->flags |= UV_PROCESS_WINDOWS_VERBATIM_ARGUMENTS;
    result = start(loop, options);
  }

  if (path != local) {
    free(path);
  }

  return result;
}
#endif

#ifdef __APPLE__

/* Whether a child is handed descriptor `entry` names: one past the standard
 * streams, open without FD_CLOEXEC, and not a kqueue, which no child has. */
static int handed (const struct proc_fdinfo *entry) {
  int fd = entry->proc_fd;

  if (fd < STANDARD_STREAMS || entry->proc_fdtype == PROX_FDTYPE_KQUEUE) {
    return 0;
  }

  int flags = fcntl(fd, F_GETFD);

  return flags >= 0 && !(flags & FD_CLOEXEC);
}

/* libuv starts a Darwin child with POSIX_SPAWN_CLOEXEC_DEFAULT, which closes
 * every descriptor it is not handed. This hands it each one open here without
 * FD_CLOEXEC, as exec leaves them to a child on every other POSIX host: a
 * descriptor a parent names to its child, as the test runner names its
 * progress stream. The table, which is `streams` when there is nothing more
 * to hand on, and its length in `count`; NULL when it cannot be made. */
static uv_stdio_container_t *inherited (uv_stdio_container_t *streams,
                                        int *count) {
  *count = STANDARD_STREAMS;
  int size = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, NULL, 0);

  if (size <= 0) {
    return streams;
  }

  struct proc_fdinfo *open = malloc((size_t)size);

  if (!open) {
    return NULL;
  }

  int listed = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, open, size) /
               (int)sizeof(*open);
  int highest = STANDARD_STREAMS - 1;

  for (int i = 0; i < listed; i++) {
    if (handed(&open[i]) && open[i].proc_fd > highest) {
      highest = open[i].proc_fd;
    }
  }

  if (highest < STANDARD_STREAMS) {
    free(open);

    return streams;
  }

  uv_stdio_container_t *table = calloc((size_t)highest + 1, sizeof(*table));

  if (!table) {
    free(open);

    return NULL;
  }

  memcpy(table, streams, sizeof(*streams) * STANDARD_STREAMS);

  for (int fd = STANDARD_STREAMS; fd <= highest; fd++) {
    table[fd].flags = UV_IGNORE;
  }

  for (int i = 0; i < listed; i++) {
    if (handed(&open[i]) && open[i].proc_fd <= highest) {
      table[open[i].proc_fd].flags = UV_INHERIT_FD;
      table[open[i].proc_fd].data.fd = open[i].proc_fd;
    }
  }

  free(open);
  *count = highest + 1;

  return table;
}
#endif

int64_t nupp_process_spawn (const char *file, char **args, char **env,
                            const char *cwd, int64_t input, int64_t output,
                            int64_t error, uint64_t mode) {
  if (!file || !args || !args[0] || input < -1 || output < -1 || error < -1 ||
      input > INT_MAX || output > INT_MAX || error > INT_MAX) {
    return -EINVAL;
  }

  if (!*file) {
    return -ENOENT;
  }

  if (issued == (uint64_t)INT32_MAX) {
    return -EOVERFLOW;
  }

  uv_loop_t *loop = nupp_uv_loop();

  if (!loop) {
    return -ENOMEM;
  }

  uv_stdio_container_t stdio[STANDARD_STREAMS];
  int64_t fds[] = {input, output, error};

  for (int i = 0; i < STANDARD_STREAMS; i++) {
    stdio[i].flags = UV_INHERIT_FD;
    stdio[i].data.fd = fds[i] < 0 ? i : (int)fds[i];
  }

  uv_process_options_t options = {.exit_cb = exited,
                                  .file = file,
                                  .args = args,
                                  .env = env,
                                  .cwd = cwd,

  /* libuv creates a session/group before the child can execute, unless
   * the child is to join this process's group. */
#ifdef _WIN32
                                  .flags = UV_PROCESS_WINDOWS_HIDE,
#else
                                  .flags = (mode & NUPP_PROCESS_JOIN)
                                               ? 0
                                               : UV_PROCESS_DETACHED,
#endif
                                  .stdio_count = STANDARD_STREAMS,
                                  .stdio = stdio};

#ifdef _WIN32

  if (mode & NUPP_PROCESS_WINDOWS_SHELL) {
    return start_shell(loop, &options);
  }

  if ((mode & NUPP_PROCESS_SEARCH) || strchr(file, '/') || strchr(file, '\\') ||
      (file[0] && file[1] == ':')) {
    return start(loop, &options);
  }

  size_t size = strlen(file) + sizeof(".\\");
  char *local = malloc(size);

  if (!local) {
    return -ENOMEM;
  }

  snprintf(local, size, ".\\%s", file);
  options.file = local;
  int64_t result = start(loop, &options);
  free(local);

  return result;
#else
#ifdef __APPLE__
  options.stdio = inherited(stdio, &options.stdio_count);

  if (!options.stdio) {
    return -ENOMEM;
  }

#endif

  int64_t result;

  /* The previous posix_spawnp looked at the parent's PATH even if exec
   * received a different environment. libuv looks at the offered env. */
  const char *parent = getenv("PATH");
  const char *given = env ? path_of(env) : parent;

  int search = (mode & NUPP_PROCESS_SEARCH) != 0;
  int samepath =
      (!parent && !given) || (parent && given && strcmp(parent, given) == 0);

  if (strchr(file, '/') || (search && samepath)) {
    result = start(loop, &options);
  }
  else {
    result = spawn_path(loop, &options,
                        !search  ? NULL
                        : parent ? parent
                                 : "/usr/bin:/bin");
  }

  if (options.stdio != stdio) {
    free(options.stdio);
  }

  return result;
#endif
}

int64_t nupp_process_pipe (uint64_t read_nonblock, uint64_t write_nonblock) {
  int fds[2];
  int status = uv_pipe(fds, read_nonblock ? UV_NONBLOCK_PIPE : 0,
                       write_nonblock ? UV_NONBLOCK_PIPE : 0);

  if (status < 0) {
#ifdef _WIN32

    return winerror(status);
#else

    return status;
#endif
  }

#ifdef _WIN32
  uint64_t retained[2] = {read_nonblock, write_nonblock};

  for (int i = 0; i < 2; i++) {
    if (!retained[i]) {
      continue;
    }

    int key = nuppwinpipeopen(fds[i], i == 1);

    if (key < 0) {
      for (int j = 0; j < 2; j++) {
        if (nuppwinpipekey(fds[j])) {
          nuppwinpipeclose(fds[j]);
        }
        else {
          _close(fds[j]);
        }
      }

      return key;
    }

    fds[i] = key;
  }

#endif

#ifdef F_SETNOSIGPIPE

  /* A closed child's stdin is an EPIPE on the parent's retained end. The
   * blocking end inherited by a child keeps its usual SIGPIPE behavior. */
  if (write_nonblock && fcntl(fds[1], F_SETNOSIGPIPE, 1) < 0) {
    status = -errno;
    close(fds[0]);
    close(fds[1]);

    return status;
  }

#endif

  return (int64_t)(((uint64_t)fds[1] << 32) | (uint32_t)fds[0]);
}

int64_t nupp_process_watch (uint64_t poller, uint64_t id) {
  if (!nupp_uv_valid_poller(poller)) {
    return -EBADF;
  }

  Child *child = child_at(id);

  if (!child || child->result) {
    return -ESRCH;
  }

  for (Wait *wait = child->waits; wait; wait = wait->next) {
    if (wait->poller == poller) {
      return 0;
    }
  }

  if (wait_count == MAX_WAITS) {
    return -EAGAIN;
  }

  Wait *wait = malloc(sizeof(*wait));

  if (!wait) {
    return -ENOMEM;
  }

  *wait = (Wait){.next = child->waits, .poller = poller};
  child->waits = wait;
  wait_count++;

  return 0;
}

static void unwatch (Child *child, uint64_t poller) {
  Wait **at = &child->waits;

  while (*at && (*at)->poller != poller) {
    at = &(*at)->next;
  }

  if (!*at) {
    return;
  }

  Wait *wait = *at;
  *at = wait->next;
  free(wait);
  wait_count--;
  dispose(child);
}

int64_t nupp_process_unwatch (uint64_t poller, uint64_t id) {
  if (!nupp_uv_valid_poller(poller)) {
    return -EBADF;
  }

  Child *child = child_at(id);

  if (child) {
    unwatch(child, poller);
  }

  return 0;
}

int64_t nupp_process_event (uint64_t poller) {
  for (Child *child = children; child; child = child->next) {
    if (!child->result) {
      continue;
    }

    for (Wait *wait = child->waits; wait; wait = wait->next) {
      if (wait->poller != poller) {
        continue;
      }

      int64_t event = (int64_t)((child->id << EVENT_BITS) | EXITED);
      unwatch(child, poller);

      return event;
    }
  }

  return 0;
}

void nupp_process_forget_poller (uint64_t poller) {
  for (Child *child = children, *next; child; child = next) {
    next = child->next;
    unwatch(child, poller);
  }
}

int64_t nupp_process_reap (uint64_t id) {
  Child *child = child_at(id);

  if (!child || child->consumed) {
    return -ECHILD;
  }

  int64_t result = child->result;

  if (result) {
    child->consumed = 1;
    dispose(child);
  }

  return result;
}

int64_t nupp_process_kill (uint64_t id, uint64_t signal) {
  Child *child = child_at(id);

  if (!child || child->result) {
    return -ESRCH;
  }

  if (signal > INT_MAX) {
    return -EINVAL;
  }

#ifdef _WIN32

  if (signal == 0) {
    return 0;
  }

  if (signal != KILL_SIGNAL && signal != TERM_SIGNAL) {
    return -EINVAL;
  }

  if (child->killsignal) {
    return 0;
  }

  if (!TerminateJobObject(child->job, JOB_EXIT_BASE + (unsigned)signal)) {
    return winerror(uv_translate_sys_error((int)GetLastError()));
  }

  child->killsignal = (int)signal;

  return 0;
#else

  /* Darwin can return EPERM for a group whose members are already exiting.
   * Once SIGKILL succeeds, leave libuv to collect the pending exit. */
  if (signal == KILL_SIGNAL && child->killsignal == KILL_SIGNAL) {
    return 0;
  }

  pid_t target = child->grouped ? -child->handle.pid : child->handle.pid;

  if (kill(target, (int)signal)) {
    return -errno;
  }

  if (signal == KILL_SIGNAL) {
    child->killsignal = KILL_SIGNAL;
  }

  return 0;
#endif
}

int nupp_process_shutdown (void) {
  for (Child *child = children, *next; child; child = next) {
    next = child->next;

    if (child->id && !child->result) {
      int64_t status = nupp_process_kill(child->id, KILL_SIGNAL);

      if (status < 0 && status != -ESRCH) {
        return (int)status;
      }
    }

#ifdef _WIN32
    else if (child->job &&
             !TerminateJobObject(child->job, JOB_EXIT_BASE + KILL_SIGNAL)) {
      return winerror(uv_translate_sys_error((int)GetLastError()));
    }
#endif

    while (child->waits) {
      Wait *wait = child->waits;
      child->waits = wait->next;
      free(wait);
      wait_count--;
    }

    child->consumed = 1;
    dispose(child);
  }

  return 0;
}

int nupp_process_pending (void) {
  return children != NULL;
}
