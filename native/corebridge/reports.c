/**
 * @file
 * @brief The failure reports of a program run with --debug (reports.h).
 */
#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif

#include "reports.h"

#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <uv.h>

/* A file only its owner reads. */
#define PRIVATEMODE 0600

/* Room for a report's name after its folder's. */
#define NAMEROOM 64

typedef struct Reported {
  uint64_t value, digest;
} Reported;

static uv_once_t once = UV_ONCE_INIT;
static uv_mutex_t lock;
static atomic_int started; /* 1 once the folder is named, read unlocked. */
static char *folder;
static unsigned char *marks;
static uint64_t marksize;
static unsigned char *buffer;
static int64_t written;
static Reported reported[NUPP_REPORT_LIMIT];

static void initialize (void) {
  if (uv_mutex_init(&lock)) {
    abort(); /* Two workers would write one buffer without the lock. */
  }
}

static void enter (void) {
  uv_once(&once, initialize);
  uv_mutex_lock(&lock);
}

int64_t nuppreportstart (const void *path, uint64_t count, const void *given,
                         uint64_t size) {
  int64_t answer = 0;

  enter();

  if (folder) {
    answer = -EBUSY;
  }
  else {
    folder = malloc(count + 1);
    marks = malloc(size + 1);
    buffer = malloc((size_t)NUPP_REPORT_BYTES + NUPP_REPORT_WORK);

    if (!folder || !marks || !buffer) {
      free(folder);
      free(marks);
      free(buffer);
      folder = NULL;
      marks = buffer = NULL;
      answer = -ENOMEM;
    }
    else {
      memcpy(folder, path, count);
      folder[count] = 0;
      memcpy(marks, given, size);
      marksize = size;
      atomic_store(&started, 1);
    }
  }

  uv_mutex_unlock(&lock);

  return answer;
}

int64_t nuppreportcount (void) {
  if (!atomic_load(&started)) {
    return -1; /* What every error asks, so it takes no lock. */
  }

  enter();
  int64_t answer = written;

  uv_mutex_unlock(&lock);

  return answer;
}

const void *nuppreportmarks (void) {
  return marks;
}

uint64_t nuppreportmarksize (void) {
  return marksize;
}

void *nuppreportbegin (uint64_t value, uint64_t digest) {
  enter();

  if (!folder || written >= NUPP_REPORT_LIMIT) {
    uv_mutex_unlock(&lock);

    return NULL;
  }

  for (int64_t index = 0; index < written; index++) {
    if (reported[index].value == value && reported[index].digest == digest) {
      uv_mutex_unlock(&lock);

      return NULL;
    }
  }

  reported[written].value = value;
  reported[written].digest = digest;
  memset(buffer, 0, (size_t)NUPP_REPORT_BYTES + NUPP_REPORT_WORK);

  return buffer; /* Locked until nuppreportend. */
}

/* Writes `size` bytes of the buffer to the new file `path`. */
static int64_t save (const char *path, uint64_t size) {
  uv_fs_t request;
  int file = uv_fs_open(NULL, &request, path, O_WRONLY | O_CREAT | O_EXCL,
                        PRIVATEMODE, NULL);

  uv_fs_req_cleanup(&request);

  if (file < 0) {
    return file;
  }

  int64_t status = 0;
  uint64_t done = 0;

  while (done < size && status >= 0) {
    uv_buf_t part = uv_buf_init((char *)buffer + done, (unsigned)(size - done));

    status = uv_fs_write(NULL, &request, file, &part, 1, -1, NULL);
    uv_fs_req_cleanup(&request);

    if (status > 0) {
      done += (uint64_t)status;
    }
    else if (!status) {
      status = UV_EIO;
    }
  }

  int closed = uv_fs_close(NULL, &request, file, NULL);

  uv_fs_req_cleanup(&request);

  if (status < 0) {
    return status;
  }

  return closed;
}

int64_t nuppreportend (uint64_t size) {
  int64_t status = -EINVAL;

  if (size && size <= NUPP_REPORT_BYTES) {
    size_t room = strlen(folder) + NAMEROOM;
    char *partial = malloc(room), *path = malloc(room);

    status = -ENOMEM;

    if (partial && path) {
      /* A test run's processes share a folder. */
      long process = (long)uv_os_getpid(), number = (long)written + 1;

      (void)snprintf(partial, room, "%s/%ld-%ld.partial", folder, process,
                     number);
      (void)snprintf(path, room, "%s/%ld-%ld.report", folder, process, number);
      status = save(partial, size);

      if (status >= 0) {
        /* A reader finds a report whole or not at all. */
        uv_fs_t request;

        status = uv_fs_rename(NULL, &request, partial, path, NULL);
        uv_fs_req_cleanup(&request);
      }
    }

    free(partial);
    free(path);
  }

  if (status >= 0) {
    written++;
  }

  uv_mutex_unlock(&lock);

  return status;
}

const char *nuppreportvariable (uint64_t index) {
  static char *text; /* The one the last call answered. */
  uv_env_item_t *items;
  int count;

  free(text);
  text = NULL;

  if (uv_os_environ(&items, &count) < 0) {
    return NULL;
  }

  if (index < (uint64_t)count) {
    size_t room = strlen(items[index].name) + strlen(items[index].value) + 2;

    text = malloc(room);

    if (text) {
      (void)snprintf(text, room, "%s=%s", items[index].name,
                     items[index].value);
    }
  }

  uv_os_free_environ(items, count);

  return text;
}
