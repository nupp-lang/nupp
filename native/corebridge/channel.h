/**
 * @file
 * @brief Channels between instances: bounded queues of copied bytes.
 *
 * A channel has one sending and one receiving endpoint. Endpoint identities
 * are process-wide, so moving an endpoint to a worker is handing over its
 * identity; which instance holds it is the Nupp provider's to track. A queue
 * is bounded by a message count and by a cost in bytes, which the sender
 * states for each message and is at least what it copies. Every change a
 * waiter could be waiting for (a send, a receive, a close) signals each
 * instance subscribed to the channel through its wake descriptor (worker.h),
 * once per subscription.
 */

#ifndef NUPP_CORE_CHANNEL_H
#define NUPP_CORE_CHANNEL_H

#include <stdint.h>

/** What nupp_channel_send answers besides a negated error number. */
enum {
  NUPP_CHANNEL_SENT = 0,
  NUPP_CHANNEL_FULL = 1,
  NUPP_CHANNEL_CLOSED = 2,
  NUPP_CHANNEL_TOO_LARGE = 3
};

/** The most bytes one message may hold. */
enum { NUPP_CHANNEL_MESSAGE_LIMIT = 64 * 1024 * 1024 };

/** A channel holding at most `messages` messages whose costs add up to at
 * most `bytes`: its key, above 0, or a negated error number. Its sending
 * endpoint is the key times 2 plus 1, its receiving one the key times 2. */
int64_t nupp_channel_create (uint64_t messages, uint64_t bytes);

/** 1 for an open sending endpoint, 0 for an open receiving one, else -1. */
int64_t nupp_channel_direction (uint64_t endpoint);

/** Queues a copy of `bytes` bytes at `data` costing `cost` bytes, from
 * sending endpoint `endpoint`: one of the answers above, or -EBADF. */
int64_t nupp_channel_send (uint64_t endpoint, const void *data, uint64_t bytes,
                           uint64_t cost);

/** 1 when an operation on `endpoint` would wait: a send of `cost` bytes to
 * a full channel whose receiver is open, or a receive from an empty channel
 * whose sender is open. 0 when it would not, or -EBADF. */
int64_t nupp_channel_ready (uint64_t endpoint, uint64_t cost);

/** The bytes of the oldest message queued for receiving endpoint
 * `endpoint`; -EAGAIN when none is and the sender is open, -EPIPE when none
 * is and the sender has closed, or -EBADF. */
int64_t nupp_channel_peek (uint64_t endpoint);

/** Takes the oldest message queued for `endpoint` into `buffer`, which holds
 * `room` bytes: the bytes copied, or what nupp_channel_peek answers when
 * there is none, or -ENOBUFS when it does not fit. */
int64_t nupp_channel_take (uint64_t endpoint, void *buffer, uint64_t room);

/** Has the next change to `endpoint`'s channel signal the calling
 * instance's wake descriptor: 0 or a negated error number. */
int64_t nupp_channel_subscribe (uint64_t endpoint);

/** Closes `endpoint`. Closing the receiver discards what is queued:
 * 0 or -EBADF. */
int64_t nupp_channel_close (uint64_t endpoint);

/** Closes both endpoints of the channel `endpoint` belongs to, whichever
 * instance holds them: 0 or -EBADF. */
int64_t nupp_channel_release (uint64_t endpoint);

/** The fields nupp_channel_describe reads. */
enum {
  NUPP_CHANNEL_MESSAGE_BOUND = 0,
  NUPP_CHANNEL_BYTE_BOUND = 1,
  NUPP_CHANNEL_QUEUED = 2,
  NUPP_CHANNEL_SENDER_OPEN = 3,
  NUPP_CHANNEL_RECEIVER_OPEN = 4
};

/** Field `field` of the channel `endpoint` belongs to, open or not, as a
 * checkpoint reads it: a bound, how many messages are queued, or 1 or 0
 * for whether an end is open. -EBADF once the channel is gone, -EINVAL for
 * another field. */
int64_t nupp_channel_describe (uint64_t endpoint, uint64_t field);

/** Copies queued message `index`, 0 the oldest, of the channel `endpoint`
 * belongs to into `buffer`, which holds `room` bytes, and leaves it queued:
 * the bytes it holds, copied only when they fit; -ENOENT past the last
 * message, or -EBADF once the channel is gone. */
int64_t nupp_channel_queued (uint64_t endpoint, uint64_t index, void *buffer,
                             uint64_t room);

/** What queued message `index` costs: as nupp_channel_queued answers. */
int64_t nupp_channel_queued_cost (uint64_t endpoint, uint64_t index);

#endif
