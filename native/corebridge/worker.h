/**
 * @file
 * @brief Worker lanes: threads that each run a fresh instance of the
 * program's bundle.
 *
 * A worker is the bundle entered again on a thread of its own. It maps its
 * own code, data and scratch regions, and so has its own heap, collector,
 * interned strings, module registry and reactor: the bridge keeps the rest of
 * an instance's state thread-local. Nothing crosses between instances but
 * bytes: the request a worker starts with, its latest progress report,
 * and the reply it leaves, each copied in and out here.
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
 * At most NUPP_WORKER_THREADS pool workers run at once; a pool worker started
 * beyond them is queued, and the oldest queued one starts when a pool worker
 * ends. Isolated workers have their own limit and do not queue.
 * An instance's wake descriptor is the read end of a pipe the bridge writes
 * a byte to when something it may be waiting for happens: a worker it
 * started ends, a channel it subscribed to changes, or, in a worker, its
 * parent asks it to stop. The parent's reactor watches it, so nothing polls.
 * The process's own instance ending cancels every worker and waits a bounded
 * time for them.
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

/** The most workers known at once, running or queued; the most running at
 * once; and the most bytes a request or reply may hold. */
enum {
  NUPP_WORKER_LIMIT = 4096,
  NUPP_WORKER_THREADS = 64,
  NUPP_WORKER_MESSAGE_LIMIT = 64 * 1024 * 1024
};

/** What nupp_worker_status answers for a worker running, ended, or queued
 * behind the running ones. */
enum { NUPP_WORKER_RUNNING = 0, NUPP_WORKER_ENDED = 1, NUPP_WORKER_QUEUED = 2 };

/** What nupp_worker_join answers for a worker cancelled before it started. */
enum { NUPP_WORKER_NEVER_STARTED = 2 };

/** Starts a worker whose request is a copy of `bytes` bytes at `request`:
 * its identity, above 0, or a negated error number. */
int64_t nupp_worker_start (const void *request, uint64_t bytes);

/** Starts a fresh instance outside the asynchronous worker pool. Its caller
 * can join it even when every pool thread is busy. The request and reply
 * may carry a full framed snapshot. */
int64_t nupp_worker_start_isolated (const void *request, uint64_t bytes);

/** Whether this thread is serving an isolated request. */
int64_t nupp_worker_is_isolated (void);

/** Whether worker `id` is running or has ended, or -ESRCH. */
int64_t nupp_worker_status (uint64_t id);

/** Waits for worker `id` to end: 0 when its instance succeeded, 1 when it
 * failed, NUPP_WORKER_NEVER_STARTED, or a negated error number. */
int64_t nupp_worker_join (uint64_t id);

/** Asks worker `id` to stop, which a running one sees at its next check and
 * a queued one by never starting: 0 or -ESRCH. */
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

/** The most bytes in a worker's latest progress report. */
enum { NUPP_WORKER_PROGRESS_LIMIT = 4096 };

/** Sets the minimum interval in milliseconds between reports from worker
 * `id`. Zero admits every report. Returns 0 or -ESRCH. */
int64_t nupp_worker_progress_configure (uint64_t id, uint64_t milliseconds);

/** In a worker: whether its next report is due, or 0 outside a worker. The
 * first report is always due. */
int64_t nupp_worker_progress_due (void);

/** In a worker: replaces the latest report with a copy of `bytes` bytes.
 * This also admits a final report before completion. Returns its positive
 * sequence, or a negated error number. */
int64_t nupp_worker_progress_publish (const void *report, uint64_t bytes);

/** The positive sequence of worker `id`'s latest report, 0 if none has
 * been published, or -ESRCH. */
int64_t nupp_worker_progress_sequence (uint64_t id);

/** The size of worker `id`'s report at sequence `sequence`, or a negated
 * error number. Returns -EAGAIN if that report has been replaced. */
int64_t nupp_worker_progress_bytes (uint64_t id, uint64_t sequence);

/** Copies worker `id`'s report at sequence `sequence` into `buffer`, which
 * has `room` bytes. Returns the bytes copied, -EAGAIN if it has been
 * replaced, or another negated error number. */
int64_t nupp_worker_progress_copy (uint64_t id, uint64_t sequence, void *buffer,
                                   uint64_t room);

/** In a worker: 1 once its parent has asked it to stop, else 0. */
int64_t nupp_worker_cancelled (void);

/** The calling instance's wake descriptor, nonblocking and closed on exec,
 * which the bridge owns: the descriptor or a negated error number. */
int64_t nupp_worker_wake_descriptor (void);

/** Reads whatever the calling instance's wake descriptor holds, without
 * waiting: 0 or a negated error number. */
int64_t nupp_worker_wake_drain (void);

/** Ends the calling thread's instance's part in worker lanes, after its
 * entry has returned: in the process's own instance, every worker is
 * cancelled and waited for, up to a bound. */
void nupp_worker_instance_end (void);

/** A wake descriptor's shared state. */
typedef struct NuppNotifier NuppNotifier;

/** The calling instance's notifier, made on first use, which the caller
 * retains: NULL when it cannot be made. */
NuppNotifier *nupp_notifier_acquire (void);

/** Drops one hold on `notifier`, which closes with the last. */
void nupp_notifier_release (NuppNotifier *notifier);

/** Writes a byte to `notifier`'s descriptor unless its instance has ended. */
void nupp_notifier_signal (NuppNotifier *notifier);

#endif
