/**
 * @file
 * @brief Starts, watches and ends worker instances (worker.h).
 *
 * Every worker is a record in one process-wide list under one lock. The
 * worker's thread owns its instance; the record holds only bytes and flags,
 * so no Nupp value or heap pointer is ever reachable from another thread.
 */
#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif

#include "worker.h"

#include <errno.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <uv.h>

#ifndef _WIN32
#include <fcntl.h>
#include <unistd.h>
#endif

/* A worker's thread gets the stack a process's main thread has, since an
 * instance needs as much native stack wherever it runs. */
enum { WORKER_STACK_BYTES = 8 * 1024 * 1024 };

/* How long the process's own instance ending waits for cancelled workers,
 * and how much of a wake descriptor one read of a drain takes. */
enum { SHUTDOWN_WAIT_MS = 5000, DRAIN_BYTES = 256 };

enum { NANOSECONDS_PER_MILLISECOND = 1000000 };

enum { PROGRESS_INTERVAL_MS = 50 };

/* A graph's maximum payload plus its frame and the reply status byte. */
enum { ISOLATED_MESSAGE_LIMIT = 256 * 1024 * 1024 + 22 };

/* One save per running pool worker, plus the main instance. */
enum { ISOLATED_WORKER_LIMIT = NUPP_WORKER_THREADS + 1 };

enum state { QUEUED, RUNNING, ENDED };

struct NuppNotifier {
  atomic_int holds;
  atomic_int ended;
  int reader, writer;
};

typedef struct Worker {
  struct Worker *next;
  uint64_t id;
  uv_thread_t thread;
  unsigned char *request;
  uint64_t requestbytes;

  /* Written by the worker's thread alone, before it marks itself ended. */
  unsigned char *reply;
  uint64_t replybytes;
  int result;
  atomic_int ended;
  atomic_int cancelled;

  /* The parent can change the interval while this worker runs. Only the
   * worker reads and writes its last publication time. The shared report
   * bytes and sequence are read under the worker lock. */
  atomic_uint_fast64_t progressinterval;
  uint64_t progresspublished;
  uint64_t progresssequence;
  uint64_t progressbytes;
  unsigned char *progress;

  /* The notifier of the instance that started it. */
  NuppNotifier *parent;

  /* Under the lock: its own instance's notifier, once it has one. */
  NuppNotifier *own;
  enum state state;
  int started;
  int joined;
  int isolated;
} Worker;

static uv_once_t once = UV_ONCE_INIT;
static uv_mutex_t lock;
static uv_cond_t changed;
static NuppInstanceRunner runner;
static Worker *workers;
static uint64_t issued;
static int live[2];
static int running;
static int poolrunning;

/* The worker the calling thread's instance is, or NULL in the process's own,
 * and the notifier of the calling thread's instance. */
static _Thread_local Worker *current;
static _Thread_local NuppNotifier *instancenotifier;

/* Why the calling thread's last notifier could not be made. */
static _Thread_local int notifiererror = ENOSYS;

static void initialize (void) {
  if (uv_mutex_init(&lock) || uv_cond_init(&changed)) {
    abort(); /* No worker can be tracked without the lock. */
  }
}

static void ensure (void) {
  uv_once(&once, initialize);
}

/* ------------------------------------------------------------------------
 * Wake descriptors
 * ------------------------------------------------------------------------ */

#ifdef _WIN32
static NuppNotifier *makenotifier (void) {
  return NULL; /* No pollable pipe here yet: the provider polls instead. */
}

static void closenotifier (NuppNotifier *notifier) {
  free(notifier);
}
#else
static int nonblocking (int descriptor) {
  int flags = fcntl(descriptor, F_GETFL);

  return flags < 0 || fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) < 0 ||
         fcntl(descriptor, F_SETFD, FD_CLOEXEC) < 0;
}

static NuppNotifier *makenotifier (void) {
  int ends[2];

  if (pipe(ends)) {
    notifiererror = errno;

    return NULL;
  }

  NuppNotifier *notifier = calloc(1, sizeof(*notifier));
  notifiererror = notifier ? EINVAL : ENOMEM;

  if (!notifier || nonblocking(ends[0]) || nonblocking(ends[1])) {
    free(notifier);
    close(ends[0]);
    close(ends[1]);

    return NULL;
  }

  notifier->reader = ends[0];
  notifier->writer = ends[1];

  return notifier;
}

static void closenotifier (NuppNotifier *notifier) {
  close(notifier->reader);
  close(notifier->writer);
  free(notifier);
}
#endif

NuppNotifier *nupp_notifier_acquire (void) {
  if (!instancenotifier) {
    NuppNotifier *made = makenotifier();

    if (!made) {
      return NULL;
    }

    atomic_init(&made->holds, 1);
    instancenotifier = made;

    if (current) {
      ensure();
      uv_mutex_lock(&lock);
      current->own = made;
      atomic_fetch_add(&made->holds, 1);

      /* A cancel that came first found no notifier to signal. */
      if (atomic_load_explicit(&current->cancelled, memory_order_acquire)) {
        nupp_notifier_signal(made);
      }

      uv_mutex_unlock(&lock);
    }
  }

  atomic_fetch_add(&instancenotifier->holds, 1);

  return instancenotifier;
}

void nupp_notifier_release (NuppNotifier *notifier) {
  if (notifier && atomic_fetch_sub(&notifier->holds, 1) == 1) {
    closenotifier(notifier);
  }
}

void nupp_notifier_signal (NuppNotifier *notifier) {
  if (!notifier || atomic_load(&notifier->ended)) {
    return;
  }

#ifndef _WIN32

  /* A full pipe is readable already, so a refused write loses nothing. */
  const char byte = 1;
  ssize_t written = write(notifier->writer, &byte, 1);
  (void)written;
#endif
}

int64_t nupp_worker_wake_descriptor (void) {
  NuppNotifier *notifier = nupp_notifier_acquire();

  if (!notifier) {
    return -notifiererror;
  }

  int64_t descriptor = notifier->reader;
  nupp_notifier_release(notifier);

  return descriptor;
}

int64_t nupp_worker_wake_drain (void) {
  if (!instancenotifier) {
    return 0;
  }

#ifndef _WIN32
  char bytes[DRAIN_BYTES];

  while (read(instancenotifier->reader, bytes, sizeof bytes) > 0) {
  }

#endif

  return 0;
}

/* ------------------------------------------------------------------------
 * Workers
 * ------------------------------------------------------------------------ */

/* The record of worker `id`, under the lock. */
static Worker *find (uint64_t id) {
  for (Worker *worker = workers; worker; worker = worker->next) {
    if (worker->id == id) {
      return worker;
    }
  }

  return NULL;
}

static Worker *lookup (uint64_t id) {
  ensure();
  uv_mutex_lock(&lock);
  Worker *worker = find(id);
  uv_mutex_unlock(&lock);

  return worker;
}

static void dispose (Worker *worker) {
  nupp_notifier_release(worker->parent);
  free(worker->request);
  free(worker->reply);
  free(worker->progress);
  free(worker);
}

void nupp_worker_set_runner (NuppInstanceRunner run) {
  runner = run;
}

/* Marks `worker` ended and tells its parent, under the lock. */
static void finish (Worker *worker) {
  worker->state = ENDED;
  atomic_store_explicit(&worker->ended, 1, memory_order_release);
  nupp_notifier_signal(worker->parent);
  uv_cond_broadcast(&changed);
}

static int launch (Worker *worker);

/* Starts the oldest queued worker while a thread is free, under the lock. */
static void admit (void) {
  while (poolrunning < NUPP_WORKER_THREADS) {
    Worker *oldest = NULL;

    for (Worker *worker = workers; worker; worker = worker->next) {
      if (worker->state == QUEUED && (!oldest || worker->id < oldest->id)) {
        oldest = worker;
      }
    }

    if (!oldest) {
      return;
    }

    if (launch(oldest)) {
      oldest->result = 1;
      finish(oldest);
    }
  }
}

static void body (void *argument) {
  Worker *worker = argument;
  current = worker;
  int result = runner() ? 1 : 0;
  nupp_worker_instance_end();
  current = NULL;
  uv_mutex_lock(&lock);
  worker->result = result;
  nupp_notifier_release(worker->own);
  worker->own = NULL;
  running--;
  poolrunning -= !worker->isolated;
  finish(worker);
  admit();
  uv_mutex_unlock(&lock);
}

/* Gives queued `worker` a thread, under the lock: 0 or an error number. */
static int launch (Worker *worker) {
  uv_thread_options_t options = {.flags = UV_THREAD_HAS_STACK_SIZE,
                                 .stack_size = WORKER_STACK_BYTES};
  worker->state = RUNNING;
  int status = uv_thread_create_ex(&worker->thread, &options, body, worker);

  if (status) {
    return status;
  }

  worker->started = 1;
  running++;
  poolrunning += !worker->isolated;

  return 0;
}

static int64_t startworker (const void *request, uint64_t bytes, int isolated) {
  uint64_t limit =
      isolated ? ISOLATED_MESSAGE_LIMIT : NUPP_WORKER_MESSAGE_LIMIT;

  if ((bytes && !request) || bytes > limit) {
    return -EINVAL;
  }

  if (!runner) {
    return -ENOSYS;
  }

  Worker *worker = calloc(1, sizeof(*worker));

  if (!worker) {
    return -ENOMEM;
  }

  worker->request = malloc(bytes ? (size_t)bytes : 1);

  if (!worker->request) {
    free(worker);

    return -ENOMEM;
  }

  if (bytes) {
    memcpy(worker->request, request, (size_t)bytes);
  }

  worker->requestbytes = bytes;
  worker->isolated = isolated;
  atomic_init(&worker->progressinterval, PROGRESS_INTERVAL_MS);
  worker->parent = nupp_notifier_acquire();
  ensure();
  uv_mutex_lock(&lock);

  int maxlive = isolated ? ISOLATED_WORKER_LIMIT : NUPP_WORKER_LIMIT;

  if (live[isolated] >= maxlive) {
    uv_mutex_unlock(&lock);
    dispose(worker);

    return -EAGAIN;
  }

  worker->id = ++issued;
  worker->state = QUEUED;

  if (isolated || poolrunning < NUPP_WORKER_THREADS) {
    int status = launch(worker);

    if (status) {
      uv_mutex_unlock(&lock);
      dispose(worker);

      return status;
    }
  }

  worker->next = workers;
  workers = worker;
  live[isolated]++;
  uv_mutex_unlock(&lock);

  return (int64_t)worker->id;
}

int64_t nupp_worker_start (const void *request, uint64_t bytes) {
  return startworker(request, bytes, 0);
}

int64_t nupp_worker_start_isolated (const void *request, uint64_t bytes) {
  return startworker(request, bytes, 1);
}

int64_t nupp_worker_is_isolated (void) {
  return current && current->isolated;
}

int64_t nupp_worker_status (uint64_t id) {
  ensure();
  uv_mutex_lock(&lock);
  Worker *worker = find(id);
  int64_t status = -ESRCH;

  if (worker) {
    status = worker->state == QUEUED  ? NUPP_WORKER_QUEUED
             : worker->state == ENDED ? NUPP_WORKER_ENDED
                                      : NUPP_WORKER_RUNNING;
  }

  uv_mutex_unlock(&lock);

  return status;
}

int64_t nupp_worker_join (uint64_t id) {
  Worker *worker = lookup(id);

  if (!worker) {
    return -ESRCH;
  }

  uv_mutex_lock(&lock);

  while (worker->state == QUEUED) {
    uv_cond_wait(&changed, &lock);
  }

  int joined = worker->joined, started = worker->started;
  worker->joined = 1;
  uv_mutex_unlock(&lock);

  if (!joined && started && uv_thread_join(&worker->thread)) {
    return -EINVAL;
  }

  return started ? worker->result : NUPP_WORKER_NEVER_STARTED;
}

int64_t nupp_worker_cancel (uint64_t id) {
  ensure();
  uv_mutex_lock(&lock);
  Worker *worker = find(id);

  if (!worker) {
    uv_mutex_unlock(&lock);

    return -ESRCH;
  }

  atomic_store_explicit(&worker->cancelled, 1, memory_order_release);

  if (worker->state == QUEUED) {
    finish(worker);
  }
  else {
    nupp_notifier_signal(worker->own);
  }

  uv_mutex_unlock(&lock);

  return 0;
}

/* Ended worker `id`, or NULL with `*status` saying why not. */
static Worker *ended (uint64_t id, int64_t *status) {
  Worker *worker = lookup(id);

  if (!worker) {
    *status = -ESRCH;
  }
  else if (!atomic_load_explicit(&worker->ended, memory_order_acquire)) {
    *status = -EAGAIN;
    worker = NULL;
  }

  return worker;
}

int64_t nupp_worker_reply_bytes (uint64_t id) {
  int64_t status = 0;
  Worker *worker = ended(id, &status);

  return worker ? (int64_t)worker->replybytes : status;
}

int64_t nupp_worker_reply_copy (uint64_t id, void *buffer, uint64_t room) {
  int64_t status = 0;
  Worker *worker = ended(id, &status);

  if (!worker) {
    return status;
  }

  if ((worker->replybytes && !buffer) || room < worker->replybytes) {
    return -ENOBUFS;
  }

  if (worker->replybytes) {
    memcpy(buffer, worker->reply, (size_t)worker->replybytes);
  }

  return (int64_t)worker->replybytes;
}

int64_t nupp_worker_release (uint64_t id) {
  ensure();
  uv_mutex_lock(&lock);
  Worker **link = &workers;

  while (*link && (*link)->id != id) {
    link = &(*link)->next;
  }

  Worker *worker = *link;

  if (!worker || !worker->joined) {
    uv_mutex_unlock(&lock);

    return worker ? -EBUSY : -ESRCH;
  }

  *link = worker->next;
  live[worker->isolated]--;
  uv_mutex_unlock(&lock);
  dispose(worker);

  return 0;
}

int64_t nupp_worker_request_bytes (void) {
  return current ? (int64_t)current->requestbytes : -1;
}

int64_t nupp_worker_request_copy (void *buffer, uint64_t room) {
  if (!current) {
    return -ESRCH;
  }

  if ((current->requestbytes && !buffer) || room < current->requestbytes) {
    return -ENOBUFS;
  }

  if (current->requestbytes) {
    memcpy(buffer, current->request, (size_t)current->requestbytes);
  }

  return (int64_t)current->requestbytes;
}

int64_t nupp_worker_set_reply (const void *reply, uint64_t bytes) {
  if (!current) {
    return -ESRCH;
  }

  uint64_t limit =
      current->isolated ? ISOLATED_MESSAGE_LIMIT : NUPP_WORKER_MESSAGE_LIMIT;

  if ((bytes && !reply) || bytes > limit) {
    return -EINVAL;
  }

  unsigned char *copy = malloc(bytes ? (size_t)bytes : 1);

  if (!copy) {
    return -ENOMEM;
  }

  if (bytes) {
    memcpy(copy, reply, (size_t)bytes);
  }

  free(current->reply);
  current->reply = copy;
  current->replybytes = bytes;

  return 0;
}

int64_t nupp_worker_progress_configure (uint64_t id, uint64_t milliseconds) {
  ensure();
  uv_mutex_lock(&lock);
  Worker *worker = find(id);
  int64_t status = worker ? 0 : -ESRCH;

  if (worker) {
    atomic_store_explicit(&worker->progressinterval, milliseconds,
                          memory_order_relaxed);
  }

  uv_mutex_unlock(&lock);

  return status;
}

int64_t nupp_worker_progress_due (void) {
  if (!current) {
    return 0;
  }

  if (!current->progresssequence) {
    return 1;
  }

  uint64_t elapsed = uv_hrtime() - current->progresspublished;
  uint64_t interval =
      atomic_load_explicit(&current->progressinterval, memory_order_relaxed);

  return elapsed / NANOSECONDS_PER_MILLISECOND >= interval;
}

int64_t nupp_worker_progress_publish (const void *report, uint64_t bytes) {
  if (!current) {
    return -ESRCH;
  }

  if (!report || !bytes || bytes > NUPP_WORKER_PROGRESS_LIMIT) {
    return -EINVAL;
  }

  uv_mutex_lock(&lock);

  if (current->progresssequence == INT64_MAX) {
    uv_mutex_unlock(&lock);

    return -EOVERFLOW;
  }

  if (!current->progress) {
    current->progress = malloc(NUPP_WORKER_PROGRESS_LIMIT);

    if (!current->progress) {
      uv_mutex_unlock(&lock);

      return -ENOMEM;
    }
  }

  memcpy(current->progress, report, (size_t)bytes);
  current->progressbytes = bytes;
  current->progresspublished = uv_hrtime();
  int64_t sequence = (int64_t)++current->progresssequence;
  uv_mutex_unlock(&lock);

  return sequence;
}

int64_t nupp_worker_progress_sequence (uint64_t id) {
  ensure();
  uv_mutex_lock(&lock);
  Worker *worker = find(id);
  int64_t sequence = worker ? (int64_t)worker->progresssequence : -ESRCH;
  uv_mutex_unlock(&lock);

  return sequence;
}

int64_t nupp_worker_progress_bytes (uint64_t id, uint64_t sequence) {
  ensure();
  uv_mutex_lock(&lock);
  Worker *worker = find(id);
  int64_t bytes = -ESRCH;

  if (worker) {
    bytes = sequence && sequence == worker->progresssequence
                ? (int64_t)worker->progressbytes
                : -EAGAIN;
  }

  uv_mutex_unlock(&lock);

  return bytes;
}

int64_t nupp_worker_progress_copy (uint64_t id, uint64_t sequence, void *buffer,
                                   uint64_t room) {
  ensure();
  uv_mutex_lock(&lock);
  Worker *worker = find(id);
  int64_t bytes = -ESRCH;

  if (worker) {
    if (!sequence || sequence != worker->progresssequence) {
      bytes = -EAGAIN;
    }
    else if (!buffer || room < worker->progressbytes) {
      bytes = -ENOBUFS;
    }
    else {
      memcpy(buffer, worker->progress, (size_t)worker->progressbytes);
      bytes = (int64_t)worker->progressbytes;
    }
  }

  uv_mutex_unlock(&lock);

  return bytes;
}

int64_t nupp_worker_cancelled (void) {
  return current &&
         atomic_load_explicit(&current->cancelled, memory_order_acquire);
}

/* Cancels every worker, waits up to SHUTDOWN_WAIT_MS for the running ones,
 * and joins those that ended: 1 when some still run. Joining under the lock
 * is safe, since a worker is marked ended in its last hold of it. */
static int stopall (void) {
  ensure();
  uv_mutex_lock(&lock);

  for (Worker *worker = workers; worker; worker = worker->next) {
    atomic_store_explicit(&worker->cancelled, 1, memory_order_release);

    if (worker->state == QUEUED) {
      finish(worker);
    }
    else {
      nupp_notifier_signal(worker->own);
    }
  }

  uint64_t deadline =
      uv_hrtime() + (uint64_t)SHUTDOWN_WAIT_MS * NANOSECONDS_PER_MILLISECOND;

  while (running > 0) {
    uint64_t now = uv_hrtime();

    if (now >= deadline || uv_cond_timedwait(&changed, &lock, deadline - now)) {
      break;
    }
  }

  int stuck = running > 0;

  for (Worker *worker = workers; worker; worker = worker->next) {
    if (worker->state == ENDED && worker->started && !worker->joined) {
      worker->joined = 1;
      uv_thread_join(&worker->thread);
    }
  }

  uv_mutex_unlock(&lock);

  return stuck;
}

void nupp_worker_instance_end (void) {
  NuppNotifier *notifier = instancenotifier;
  instancenotifier = NULL;

  if (notifier) {
    atomic_store(&notifier->ended, 1);
    nupp_notifier_release(notifier);
  }

  if (!current && runner && stopall()) {
    /* A worker that never checks for cancellation still runs: end the
     * process without the exit handlers it could race. */
    fflush(NULL);
    _Exit(1);
  }
}
