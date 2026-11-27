/**
 * @file
 * @brief Worker lanes: threads that each run a fresh instance of the
 * program's bundle.
 *
 * A worker is the bundle entered again on a thread of its own. It maps its
 * own code, data and scratch regions, and so has its own heap, collector,
 * interned strings, module registry and reactor: the bridge keeps the rest of
 * an instance's state thread-local. Nothing crosses between instances but
 * bytes, the request a worker starts with and the reply it leaves, each
 * copied in and out here.
 *
 * Worker lanes on the core, in the order they are built:
 *
 * 1. These threads: start, poll, join, cancel, request and reply.
 * 2. The worker entry: an instance started here runs the sendable function
 *    its request names in place of the program's entry module.
 * 3. Channels: bounded byte queues between instances, whose waits wake each
 *    instance's reactor rather than spin.
 * 4. The core's worker and channel providers in Nupp, over these calls and a
 *    value codec, with the VM's observable semantics. A fixed-width array
 *    moves as a copy that invalidates its source owner; backing the array
 *    off the heap would let it move without the copy.
 * 5. Packaging: a program reaching the workers carries what a worker needs.
 * 6. The suites held back for worker lanes, on every platform.
 *
 * A worker's parent learns that it finished by polling for now; step 3 adds
 * a wakeup through the parent's reactor.
 */

#ifndef NUPP_CORE_WORKER_H
#define NUPP_CORE_WORKER_H

#include <stdint.h>

/** Enters the process's bundle again on the calling thread: 0 when its
 * entry succeeded. */
typedef int (*NuppInstanceRunner)(void);

/** Names what a worker's thread runs, once, before any worker starts: main.c
 * names its entry of the bundle the process was started with. */
void nupp_worker_set_runner (NuppInstanceRunner runner);

/** The most workers alive at once, and the most bytes a request or reply
 * may hold. */
enum {
  NUPP_WORKER_LIMIT = 256,
  NUPP_WORKER_MESSAGE_LIMIT = 64 * 1024 * 1024
};

/** What nupp_worker_status answers for a worker still running, and for one
 * whose instance has ended. */
enum { NUPP_WORKER_RUNNING = 0, NUPP_WORKER_ENDED = 1 };

/** Starts a worker whose request is a copy of `bytes` bytes at `request`:
 * its identity, above 0, or a negated error number. */
int64_t nupp_worker_start (const void *request, uint64_t bytes);

/** Whether worker `id` is running or has ended, or -ESRCH. */
int64_t nupp_worker_status (uint64_t id);

/** Waits for worker `id` to end: 0 when its instance succeeded, 1 when it
 * failed, or a negated error number. */
int64_t nupp_worker_join (uint64_t id);

/** Asks worker `id` to stop, which it sees at its next check: 0 or -ESRCH. */
int64_t nupp_worker_cancel (uint64_t id);

/** The bytes of the reply ended worker `id` left, or a negated error number:
 * -EAGAIN while it runs. */
int64_t nupp_worker_reply_bytes (uint64_t id);

/** Copies ended worker `id`'s reply into `buffer`, which holds `room`
 * bytes: the bytes copied, or a negated error number. */
int64_t nupp_worker_reply_copy (uint64_t id, void *buffer, uint64_t room);

/** Forgets joined worker `id`: 0, -ESRCH, or -EBUSY before it is joined. */
int64_t nupp_worker_release (uint64_t id);

/** In a worker: the bytes of its request. -1 in an instance that is not a
 * worker. */
int64_t nupp_worker_request_bytes (void);

/** In a worker: copies its request into `buffer`, which holds `room` bytes:
 * the bytes copied, or a negated error number. */
int64_t nupp_worker_request_copy (void *buffer, uint64_t room);

/** In a worker: leaves a copy of `bytes` bytes at `reply` for its parent,
 * replacing any reply left before: 0 or a negated error number. */
int64_t nupp_worker_set_reply (const void *reply, uint64_t bytes);

/** In a worker: 1 once its parent has asked it to stop, else 0. */
int64_t nupp_worker_cancelled (void);

#endif
