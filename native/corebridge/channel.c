/**
 * @file
 * @brief Bounded byte queues between instances (channel.h).
 *
 * Every channel is a record in one process-wide list under one lock. A
 * message is a copy of the sender's bytes, freed when it is taken or the
 * receiver closes. A subscription holds the subscribing instance's notifier
 * until the next change signals and drops it.
 */
#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif

#include "channel.h"

#include "worker.h"

#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <uv.h>

/* An endpoint is its channel's key times this, plus 1 for the sender. */
enum { ENDPOINTS = 2, SENDER = 1, RECEIVER = 0 };

typedef struct Message {
  struct Message *next;
  uint64_t bytes, cost;
  unsigned char data[];
} Message;

typedef struct Subscription {
  struct Subscription *next;
  NuppNotifier *notifier;
} Subscription;

typedef struct Channel {
  struct Channel *next;
  uint64_t key;
  uint64_t messages, bytes; /* the bounds */
  uint64_t count, cost; /* what is queued */
  Message *head, *tail;
  Subscription *subscriptions;
  int senderopen, receiveropen;
} Channel;

static uv_once_t once = UV_ONCE_INIT;
static uv_mutex_t lock;
static Channel *channels;
static uint64_t issued;

static void initialize (void) {
  if (uv_mutex_init(&lock)) {
    abort(); /* No channel can be shared without the lock. */
  }
}

/* The channel `endpoint` belongs to, locked, or NULL unlocked. */
static Channel *enter (uint64_t endpoint) {
  uv_once(&once, initialize);
  uv_mutex_lock(&lock);
  uint64_t key = endpoint / ENDPOINTS;

  for (Channel *channel = channels; channel; channel = channel->next) {
    if (channel->key == key) {
      return channel;
    }
  }

  uv_mutex_unlock(&lock);

  return NULL;
}

/* Whether `endpoint` is the open sender or receiver of `channel`. */
static int isopen (const Channel *channel, uint64_t endpoint, int direction) {
  if (endpoint % ENDPOINTS != (uint64_t)direction) {
    return 0;
  }

  return direction == SENDER ? channel->senderopen : channel->receiveropen;
}

/* Signals and drops every subscription, under the lock. */
static void notify (Channel *channel) {
  Subscription *subscription = channel->subscriptions;
  channel->subscriptions = NULL;

  while (subscription) {
    Subscription *next = subscription->next;
    nupp_notifier_signal(subscription->notifier);
    nupp_notifier_release(subscription->notifier);
    free(subscription);
    subscription = next;
  }
}

static void discard (Channel *channel) {
  while (channel->head) {
    Message *message = channel->head;
    channel->head = message->next;
    free(message);
  }

  channel->tail = NULL;
  channel->count = 0;
  channel->cost = 0;
}

/* Frees `channel` once neither endpoint is open, and unlocks. */
static void leave (Channel *channel) {
  if (!channel->senderopen && !channel->receiveropen) {
    Channel **link = &channels;

    while (*link != channel) {
      link = &(*link)->next;
    }

    *link = channel->next;
    notify(channel);
    discard(channel);
    free(channel);
  }

  uv_mutex_unlock(&lock);
}

int64_t nupp_channel_create (uint64_t messages, uint64_t bytes) {
  if (!messages || !bytes) {
    return -EINVAL;
  }

  Channel *channel = calloc(1, sizeof(*channel));

  if (!channel) {
    return -ENOMEM;
  }

  channel->messages = messages;
  channel->bytes = bytes;
  channel->senderopen = 1;
  channel->receiveropen = 1;
  uv_once(&once, initialize);
  uv_mutex_lock(&lock);
  channel->key = ++issued;
  channel->next = channels;
  channels = channel;
  uv_mutex_unlock(&lock);

  return (int64_t)channel->key;
}

int64_t nupp_channel_direction (uint64_t endpoint) {
  Channel *channel = enter(endpoint);

  if (!channel) {
    return -1;
  }

  int direction = (int)(endpoint % ENDPOINTS);
  int64_t answer = isopen(channel, endpoint, direction) ? direction : -1;
  uv_mutex_unlock(&lock);

  return answer;
}

int64_t nupp_channel_send (uint64_t endpoint, const void *data, uint64_t bytes,
                           uint64_t cost) {
  if ((bytes && !data) || bytes > NUPP_CHANNEL_MESSAGE_LIMIT) {
    return -EINVAL;
  }

  if (cost < bytes) {
    cost = bytes;
  }

  Channel *channel = enter(endpoint);

  if (!channel) {
    return -EBADF;
  }

  int64_t answer = NUPP_CHANNEL_SENT;

  if (!isopen(channel, endpoint, SENDER)) {
    answer = -EBADF;
  }
  else if (cost > channel->bytes) {
    answer = NUPP_CHANNEL_TOO_LARGE;
  }
  else if (!channel->receiveropen) {
    answer = NUPP_CHANNEL_CLOSED;
  }
  else if (channel->count >= channel->messages ||
           channel->cost + cost > channel->bytes) {
    answer = NUPP_CHANNEL_FULL;
  }
  else {
    Message *message = malloc(sizeof(*message) + (size_t)bytes);

    if (!message) {
      answer = -ENOMEM;
    }
    else {
      message->next = NULL;
      message->bytes = bytes;
      message->cost = cost;

      if (bytes) {
        memcpy(message->data, data, (size_t)bytes);
      }

      if (channel->tail) {
        channel->tail->next = message;
      }
      else {
        channel->head = message;
      }

      channel->tail = message;
      channel->count++;
      channel->cost += cost;
      notify(channel);
    }
  }

  uv_mutex_unlock(&lock);

  return answer;
}

int64_t nupp_channel_ready (uint64_t endpoint, uint64_t cost) {
  Channel *channel = enter(endpoint);

  if (!channel) {
    return -EBADF;
  }

  int64_t answer = 0;

  if (isopen(channel, endpoint, SENDER)) {
    answer = channel->receiveropen && cost <= channel->bytes &&
             (channel->count >= channel->messages ||
              channel->cost + cost > channel->bytes);
  }
  else if (isopen(channel, endpoint, RECEIVER)) {
    answer = !channel->head && channel->senderopen;
  }
  else {
    answer = -EBADF;
  }

  uv_mutex_unlock(&lock);

  return answer;
}

/* What a receive from `channel` finds, under the lock: the head's bytes or
 * why there is none. */
static int64_t head (const Channel *channel, uint64_t endpoint) {
  if (!isopen(channel, endpoint, RECEIVER)) {
    return -EBADF;
  }

  if (!channel->head) {
    return channel->senderopen ? -EAGAIN : -EPIPE;
  }

  return (int64_t)channel->head->bytes;
}

int64_t nupp_channel_peek (uint64_t endpoint) {
  Channel *channel = enter(endpoint);

  if (!channel) {
    return -EBADF;
  }

  int64_t answer = head(channel, endpoint);
  uv_mutex_unlock(&lock);

  return answer;
}

int64_t nupp_channel_take (uint64_t endpoint, void *buffer, uint64_t room) {
  Channel *channel = enter(endpoint);

  if (!channel) {
    return -EBADF;
  }

  int64_t answer = head(channel, endpoint);

  if (answer >= 0 && ((answer && !buffer) || room < (uint64_t)answer)) {
    answer = -ENOBUFS;
  }
  else if (answer >= 0) {
    Message *message = channel->head;

    if (message->bytes) {
      memcpy(buffer, message->data, (size_t)message->bytes);
    }

    channel->head = message->next;

    if (!channel->head) {
      channel->tail = NULL;
    }

    channel->count--;
    channel->cost -= message->cost;
    free(message);
    notify(channel);
  }

  uv_mutex_unlock(&lock);

  return answer;
}

int64_t nupp_channel_subscribe (uint64_t endpoint) {
  NuppNotifier *notifier = nupp_notifier_acquire();

  if (!notifier) {
    return -ENOSYS;
  }

  Subscription *subscription = malloc(sizeof(*subscription));
  Channel *channel = subscription ? enter(endpoint) : NULL;

  if (!channel) {
    free(subscription);
    nupp_notifier_release(notifier);

    return subscription ? -EBADF : -ENOMEM;
  }

  subscription->notifier = notifier;
  subscription->next = channel->subscriptions;
  channel->subscriptions = subscription;
  uv_mutex_unlock(&lock);

  return 0;
}

int64_t nupp_channel_close (uint64_t endpoint) {
  Channel *channel = enter(endpoint);

  if (!channel) {
    return -EBADF;
  }

  if (isopen(channel, endpoint, SENDER)) {
    channel->senderopen = 0;
  }
  else if (isopen(channel, endpoint, RECEIVER)) {
    channel->receiveropen = 0;
    discard(channel);
  }
  else {
    uv_mutex_unlock(&lock);

    return -EBADF;
  }

  notify(channel);
  leave(channel);

  return 0;
}

int64_t nupp_channel_release (uint64_t endpoint) {
  Channel *channel = enter(endpoint);

  if (!channel) {
    return -EBADF;
  }

  channel->senderopen = 0;
  channel->receiveropen = 0;
  leave(channel);

  return 0;
}

int64_t nupp_channel_describe (uint64_t endpoint, uint64_t field) {
  Channel *channel = enter(endpoint);

  if (!channel) {
    return -EBADF;
  }

  int64_t answer = -EINVAL;

  switch (field) {
    case NUPP_CHANNEL_MESSAGE_BOUND:
      answer = (int64_t)channel->messages;
      break;
    case NUPP_CHANNEL_BYTE_BOUND:
      answer = (int64_t)channel->bytes;
      break;
    case NUPP_CHANNEL_QUEUED:
      answer = (int64_t)channel->count;
      break;
    case NUPP_CHANNEL_SENDER_OPEN:
      answer = channel->senderopen;
      break;
    case NUPP_CHANNEL_RECEIVER_OPEN:
      answer = channel->receiveropen;
      break;
    default:
      break;
  }

  uv_mutex_unlock(&lock);

  return answer;
}

/* Queued message `index` of `channel`, under the lock, or NULL. */
static const Message *queued (const Channel *channel, uint64_t index) {
  const Message *message = channel->head;

  while (message && index) {
    message = message->next;
    index--;
  }

  return message;
}

int64_t nupp_channel_queued (uint64_t endpoint, uint64_t index, void *buffer,
                             uint64_t room) {
  Channel *channel = enter(endpoint);

  if (!channel) {
    return -EBADF;
  }

  const Message *message = queued(channel, index);
  int64_t answer = -ENOENT;

  if (message) {
    answer = (int64_t)message->bytes;

    if (message->bytes && buffer && room >= message->bytes) {
      memcpy(buffer, message->data, (size_t)message->bytes);
    }
  }

  uv_mutex_unlock(&lock);

  return answer;
}

int64_t nupp_channel_queued_cost (uint64_t endpoint, uint64_t index) {
  Channel *channel = enter(endpoint);

  if (!channel) {
    return -EBADF;
  }

  const Message *message = queued(channel, index);
  int64_t answer = message ? (int64_t)message->cost : -ENOENT;
  uv_mutex_unlock(&lock);

  return answer;
}
