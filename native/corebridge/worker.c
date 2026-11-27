/**
 * @file
 * @brief Starts, watches and ends worker instances (worker.h).
 *
 * Every worker is a record in one process-wide list under one lock. The
 * worker's thread owns its instance; the record holds only bytes and flags,
 * so no Nupp value or heap pointer is ever reachable from another thread.
 */
#include "worker.h"

#include <errno.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <uv.h>

/* A worker's thread gets the stack a process's main thread has, since an
 * instance needs as much native stack wherever it runs. */
enum { WORKER_STACK_BYTES = 8 * 1024 * 1024 };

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
  /* Under the lock. */
  int joined;
} Worker;

static uv_once_t once = UV_ONCE_INIT;
static uv_mutex_t lock;
static NuppInstanceRunner runner;
static Worker *workers;
static uint64_t issued;
static int live;

/* The worker the calling thread's instance is, or NULL in the process's own. */
static _Thread_local Worker *current;

static void initialize (void) {
  if (uv_mutex_init(&lock)) {
    abort(); /* No worker can be tracked without the lock. */
  }
}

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
  uv_once(&once, initialize);
  uv_mutex_lock(&lock);
  Worker *worker = find(id);
  uv_mutex_unlock(&lock);

  return worker;
}

static void dispose (Worker *worker) {
  free(worker->request);
  free(worker->reply);
  free(worker);
}

void nupp_worker_set_runner (NuppInstanceRunner run) {
  runner = run;
}

static void body (void *argument) {
  Worker *worker = argument;
  current = worker;
  worker->result = runner() ? 1 : 0;
  current = NULL;
  atomic_store_explicit(&worker->ended, 1, memory_order_release);
}

int64_t nupp_worker_start (const void *request, uint64_t bytes) {
  if ((bytes && !request) || bytes > NUPP_WORKER_MESSAGE_LIMIT) {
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
  uv_once(&once, initialize);
  uv_mutex_lock(&lock);

  if (live >= NUPP_WORKER_LIMIT) {
    uv_mutex_unlock(&lock);
    dispose(worker);

    return -EAGAIN;
  }

  worker->id = ++issued;
  uv_thread_options_t options = {.flags = UV_THREAD_HAS_STACK_SIZE,
                                 .stack_size = WORKER_STACK_BYTES};
  int status = uv_thread_create_ex(&worker->thread, &options, body, worker);

  if (status) {
    uv_mutex_unlock(&lock);
    dispose(worker);

    return status;
  }

  worker->next = workers;
  workers = worker;
  live++;
  uv_mutex_unlock(&lock);

  return (int64_t)worker->id;
}

int64_t nupp_worker_status (uint64_t id) {
  Worker *worker = lookup(id);

  if (!worker) {
    return -ESRCH;
  }

  return atomic_load_explicit(&worker->ended, memory_order_acquire)
             ? NUPP_WORKER_ENDED
             : NUPP_WORKER_RUNNING;
}

int64_t nupp_worker_join (uint64_t id) {
  Worker *worker = lookup(id);

  if (!worker) {
    return -ESRCH;
  }

  uv_mutex_lock(&lock);
  int joined = worker->joined;
  worker->joined = 1;
  uv_mutex_unlock(&lock);

  if (!joined && uv_thread_join(&worker->thread)) {
    return -EINVAL;
  }

  return worker->result;
}

int64_t nupp_worker_cancel (uint64_t id) {
  Worker *worker = lookup(id);

  if (!worker) {
    return -ESRCH;
  }

  atomic_store_explicit(&worker->cancelled, 1, memory_order_release);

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
  uv_once(&once, initialize);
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
  live--;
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

  if ((bytes && !reply) || bytes > NUPP_WORKER_MESSAGE_LIMIT) {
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

int64_t nupp_worker_cancelled (void) {
  return current &&
         atomic_load_explicit(&current->cancelled, memory_order_acquire);
}
