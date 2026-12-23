/**
 * @file
 * @brief Contracts for worker threads and channels (worker.h, channel.h),
 * with a C runner standing in for the bundle a worker enters.
 *
 * Built and run by `scripts/core-bridge --test`.
 */
#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif

#include "channel.h"
#include "worker.h"

#include <errno.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { WAIT_MS = 10000, MESSAGES = 100 };

static int failures;

static void check (int condition, const char *what) {
  if (!condition) {
    fprintf(stderr, "workercontracts: %s\n", what);
    failures++;
  }
}

/* Waits for the calling instance's wake descriptor: 1 when it woke. */
static int await (void) {
  struct pollfd wake = {.fd = (int)nupp_worker_wake_descriptor(),
                        .events = POLLIN};
  int woke = poll(&wake, 1, WAIT_MS) == 1;
  nupp_worker_wake_drain();

  return woke;
}

static int reply (const char *text) {
  return nupp_worker_set_reply(text, strlen(text)) != 0;
}

/* Sums the decimal messages the receiving endpoint the request names
 * receives until its sender closes. */
static int receive (uint64_t endpoint) {
  long sum = 0;

  for (;;) {
    char text[32] = {0};
    int64_t taken = nupp_channel_take(endpoint, text, sizeof text - 1);

    if (taken == -EPIPE) {
      break;
    }

    if (taken == -EAGAIN) {
      nupp_channel_subscribe(endpoint);

      if (nupp_channel_ready(endpoint, 0) == 1 && !await()) {
        return 1;
      }

      continue;
    }

    if (taken < 0) {
      return 1;
    }

    sum += strtol(text, NULL, 10);
  }

  nupp_channel_close(endpoint);
  char text[32];
  snprintf(text, sizeof text, "%ld", sum);

  return reply(text);
}

static int reporting (uint64_t sender) {
  if (!nupp_worker_progress_due() ||
      nupp_worker_progress_publish("first", 5) != 1 ||
      nupp_channel_send(sender, "r", 1, 1) != NUPP_CHANNEL_SENT) {
    return 1;
  }

  while (!nupp_worker_cancelled()) {
    if (!await()) {
      return 1;
    }
  }

  if (nupp_worker_progress_due() ||
      nupp_worker_progress_publish("x", NUPP_WORKER_PROGRESS_LIMIT + 1) !=
          -EINVAL ||
      nupp_worker_progress_publish("final", 5) != 2) {
    return 1;
  }

  nupp_channel_close(sender);

  return reply("progress");
}

/* The bundle a worker enters: its request's first byte says what it does. */
static int runner (void) {
  char request[64] = {0};
  int64_t bytes = nupp_worker_request_copy(request, sizeof request - 1);

  if (bytes < 1) {
    return 1;
  }

  switch (request[0]) {
    case 'e':
      return nupp_worker_set_reply(request, (uint64_t)bytes) != 0;

    case 'f':
      return 1;

    case 'c':

      while (!nupp_worker_cancelled()) {
        if (!await()) {
          return 1;
        }
      }

      return reply("stopped");

    case 'p':
      return reporting(strtoull(request + 1, NULL, 10));

    case 'r':
      return receive(strtoull(request + 1, NULL, 10));

    default:
      return 1;
  }
}

static uint64_t start (const char *request) {
  int64_t id = nupp_worker_start(request, strlen(request));
  check(id > 0, "a worker starts");

  return id > 0 ? (uint64_t)id : 0;
}

static void finished (uint64_t id, int64_t result, const char *expected) {
  check(nupp_worker_join(id) == result, "a worker ends as expected");

  if (expected) {
    char text[64] = {0};
    int64_t bytes = nupp_worker_reply_bytes(id);
    check(bytes == (int64_t)strlen(expected), "a reply has its size");
    check(nupp_worker_reply_copy(id, text, sizeof text) == bytes &&
              !strcmp(text, expected),
          "a reply has its bytes");
  }

  check(nupp_worker_release(id) == 0, "a joined worker is released");
}

static void replies (void) {
  uint64_t echo = start("echo"), fail = start("f");
  check(await(), "an ending worker wakes its parent");
  finished(echo, 0, "echo");
  finished(fail, 1, NULL);
  check(nupp_worker_status(echo) == -ESRCH, "a released worker is gone");
}

static void progress (void) {
  int64_t key = nupp_channel_create(1, 1);
  check(key > 0, "the worker readiness channel opens");
  uint64_t sender = (uint64_t)key * 2 + 1, receiver = (uint64_t)key * 2;
  char request[64];
  snprintf(request, sizeof request, "p%llu", (unsigned long long)sender);
  uint64_t id = start(request);
  char ready;
  int64_t taken;

  while ((taken = nupp_channel_take(receiver, &ready, 1)) == -EAGAIN) {
    nupp_channel_subscribe(receiver);

    if (nupp_channel_ready(receiver, 0) == 1 && !await()) {
      break;
    }
  }

  check(taken == 1 && ready == 'r', "a running worker published");
  check(nupp_worker_progress_configure(id, UINT64_MAX) == 0,
        "the owner sets the cadence");
  check(nupp_worker_progress_sequence(id) == 1, "the first sequence is read");
  check(nupp_worker_progress_bytes(id, 1) == 5, "the first size is read");
  char text[8] = {0};
  check(nupp_worker_progress_copy(id, 1, text, 2) == -ENOBUFS && !text[0],
        "a short buffer leaves the report untouched");
  check(nupp_worker_progress_copy(id, 1, text, sizeof text) == 5 &&
            !memcmp(text, "first", 5),
        "a report is observable before settlement");

  check(nupp_worker_cancel(id) == 0, "the reporting worker is cancelled");
  check(nupp_worker_join(id) == 0,
        "the last report is forced before the reply");
  check(nupp_worker_progress_sequence(id) == 2, "the last sequence is read");
  check(nupp_worker_progress_bytes(id, 1) == -EAGAIN &&
            nupp_worker_progress_copy(id, 1, text, sizeof text) == -EAGAIN,
        "both steps reject a replaced sequence");
  check(nupp_worker_progress_copy(id, 2, text, sizeof text) == 5 &&
            !memcmp(text, "final", 5),
        "the final report replaces the first");
  finished(id, 0, "progress");
  check(nupp_worker_progress_sequence(id) == -ESRCH,
        "releasing the worker removes its report");
  check(nupp_channel_close(receiver) == 0, "the readiness channel closes");
}

static void queues (void) {
  uint64_t spinning[NUPP_WORKER_THREADS];

  for (int at = 0; at < NUPP_WORKER_THREADS; ++at) {
    spinning[at] = start("c");
  }

  uint64_t queued = start("echo");
  uint64_t later = start("echo");
  check(nupp_worker_status(queued) == NUPP_WORKER_QUEUED,
        "a worker beyond the threads is queued");
  check(nupp_worker_cancel(queued) == 0, "a queued worker is cancelled");
  check(nupp_worker_status(queued) == NUPP_WORKER_ENDED,
        "a cancelled queued worker ends at once");
  finished(queued, NUPP_WORKER_NEVER_STARTED, NULL);

  for (int at = 0; at < NUPP_WORKER_THREADS; ++at) {
    check(nupp_worker_cancel(spinning[at]) == 0, "a running worker is asked");
  }

  for (int at = 0; at < NUPP_WORKER_THREADS; ++at) {
    finished(spinning[at], 0, "stopped");
  }

  finished(later, 0, "echo");
}

static void bounds (void) {
  int64_t key = nupp_channel_create(2, 10);
  check(key > 0, "a channel is made");
  uint64_t sender = (uint64_t)key * 2 + 1, receiver = (uint64_t)key * 2;
  check(nupp_channel_direction(sender) == 1, "the sender is a sender");
  check(nupp_channel_direction(receiver) == 0, "the receiver is a receiver");
  check(nupp_channel_send(receiver, "x", 1, 1) == -EBADF,
        "a receiver cannot send");
  check(nupp_channel_send(sender, "123456", 6, 6) == NUPP_CHANNEL_SENT,
        "a message within the bounds is sent");
  check(nupp_channel_send(sender, "123456", 6, 6) == NUPP_CHANNEL_FULL,
        "the byte bound refuses before the message bound");
  check(nupp_channel_ready(sender, 6) == 1, "a full channel makes a send wait");
  check(nupp_channel_send(sender, "x", 1, 11) == NUPP_CHANNEL_TOO_LARGE,
        "a cost beyond the bound is refused outright");
  check(nupp_channel_send(sender, "", 0, 0) == NUPP_CHANNEL_SENT,
        "an empty message is data");
  check(nupp_channel_send(sender, "", 0, 0) == NUPP_CHANNEL_FULL,
        "the message bound refuses");
  check(nupp_channel_peek(receiver) == 6, "the oldest message comes first");
  char text[8] = {0};
  check(nupp_channel_take(receiver, text, 2) == -ENOBUFS,
        "a short buffer is refused");
  check(nupp_channel_take(receiver, text, sizeof text) == 6 &&
            !memcmp(text, "123456", 6),
        "a message is taken whole");
  check(nupp_channel_take(receiver, text, sizeof text) == 0,
        "the empty message arrives");
  check(nupp_channel_take(receiver, text, sizeof text) == -EAGAIN,
        "an empty open channel makes a receive wait");
  check(nupp_channel_ready(receiver, 0) == 1, "a receive would wait");
  check(nupp_channel_send(sender, "z", 1, 1) == NUPP_CHANNEL_SENT,
        "a message follows");
  check(nupp_channel_close(sender) == 0, "the sender closes");
  check(nupp_channel_direction(sender) == -1, "a closed endpoint is gone");
  check(nupp_channel_take(receiver, text, sizeof text) == 1,
        "what was queued before the close arrives");
  check(nupp_channel_peek(receiver) == -EPIPE, "then the close does");
  check(nupp_channel_close(receiver) == 0, "the receiver closes");
  check(nupp_channel_direction(receiver) == -1, "the channel is gone");
  key = nupp_channel_create(1, 1);
  sender = (uint64_t)key * 2 + 1;
  check(nupp_channel_close((uint64_t)key * 2) == 0, "a receiver closes first");
  check(nupp_channel_send(sender, "x", 1, 1) == NUPP_CHANNEL_CLOSED,
        "a send to a closed receiver is refused");
  check(nupp_channel_release(sender) == 0, "a channel is released");
  check(nupp_channel_direction(sender) == -1, "a released channel is gone");
}

static void described (void) {
  int64_t key = nupp_channel_create(3, 40);
  uint64_t sender = (uint64_t)key * 2 + 1, receiver = (uint64_t)key * 2;
  check(nupp_channel_send(sender, "abc", 3, 9) == NUPP_CHANNEL_SENT,
        "a message is queued");
  check(nupp_channel_send(sender, "", 0, 0) == NUPP_CHANNEL_SENT,
        "an empty message is queued");
  check(nupp_channel_describe(receiver, NUPP_CHANNEL_MESSAGE_BOUND) == 3 &&
            nupp_channel_describe(sender, NUPP_CHANNEL_BYTE_BOUND) == 40,
        "either endpoint reads the bounds");
  check(nupp_channel_describe(sender, NUPP_CHANNEL_QUEUED) == 2,
        "the queued count is read");
  check(nupp_channel_describe(sender, 99) == -EINVAL,
        "an unknown field is refused");
  char text[8] = {0};
  check(nupp_channel_queued(sender, 0, text, 1) == 3 && !text[0],
        "a short buffer answers the size and copies nothing");
  check(nupp_channel_queued(sender, 0, text, sizeof text) == 3 &&
            !memcmp(text, "abc", 3),
        "a queued message is copied");
  check(nupp_channel_queued_cost(receiver, 0) == 9,
        "its cost is what the sender stated");
  check(nupp_channel_queued(sender, 1, text, sizeof text) == 0 &&
            nupp_channel_queued_cost(sender, 1) == 0,
        "the empty message follows");
  check(nupp_channel_queued(sender, 2, text, sizeof text) == -ENOENT &&
            nupp_channel_queued_cost(sender, 2) == -ENOENT,
        "nothing follows the last message");
  check(nupp_channel_peek(receiver) == 3, "reading left the queue whole");
  check(nupp_channel_close(sender) == 0, "the sender closes");
  check(nupp_channel_describe(receiver, NUPP_CHANNEL_SENDER_OPEN) == 0 &&
            nupp_channel_describe(sender, NUPP_CHANNEL_RECEIVER_OPEN) == 1,
        "a closed endpoint still reads its channel");
  check(nupp_channel_release(receiver) == 0, "the channel is released");
  check(nupp_channel_describe(receiver, NUPP_CHANNEL_QUEUED) == -EBADF &&
            nupp_channel_queued(receiver, 0, text, sizeof text) == -EBADF,
        "a released channel reads as gone");
}

static void exchanges (void) {
  int64_t key = nupp_channel_create(1, 64);
  uint64_t sender = (uint64_t)key * 2 + 1;
  char request[32];
  snprintf(request, sizeof request, "r%llu", (unsigned long long)key * 2);
  uint64_t worker = start(request);

  for (int value = 1; value <= MESSAGES; ++value) {
    char text[16];
    int length = snprintf(text, sizeof text, "%d", value);

    while (nupp_channel_send(sender, text, (uint64_t)length,
                             (uint64_t)length) == NUPP_CHANNEL_FULL) {
      nupp_channel_subscribe(sender);

      if (nupp_channel_ready(sender, (uint64_t)length) == 1) {
        check(await(), "a receive wakes a waiting sender");
      }
    }
  }

  nupp_channel_close(sender);
  finished(worker, 0, "5050");
}

int main (void) {
  nupp_worker_set_runner(runner);
  check(nupp_worker_request_bytes() == -1, "the process is not a worker");
  check(nupp_worker_wake_descriptor() >= 0, "the process has a wake pipe");
  replies();
  progress();
  queues();
  bounds();
  described();
  exchanges();
  nupp_worker_instance_end();

  if (failures) {
    return 1;
  }

  fputs("worker contracts: ok\n", stderr);

  return 0;
}
