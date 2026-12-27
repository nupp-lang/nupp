/**
 * @file
 * @brief Where a program's failure reports are written (reports.c).
 *
 * `nupp run --debug` names a folder before the program starts. From then on an
 * error nothing in the program takes is written to a file there, by the worker
 * it was raised in and before anything unwinds
 * (nupp.runtime.core.failurereport). The buffer a report is built in is
 * allocated when the folder is named, so a failure with no memory left still
 * has one, and is shared by every worker of the process.
 */

#ifndef NUPP_CORE_REPORTS_H
#define NUPP_CORE_REPORTS_H

#include <stdint.h>

/** The most reports one process writes. */
enum { NUPP_REPORT_LIMIT = 16 };

/** The most bytes of a report, and of the writer's own tables past it. */
enum { NUPP_REPORT_BYTES = 4 * 1024 * 1024, NUPP_REPORT_WORK = 1024 * 1024 };

/**
 * Reports failures from now on, to files in the folder named by the
 * `count` bytes at `folder`. The `size` bytes at `marks` are what the writer is
 * told of the program. Answers 0, or a negated error number.
 */
int64_t nuppreportstart (const void *folder, uint64_t count, const void *marks,
                         uint64_t size);

/** How many reports the process has written, or -1 when it writes none. */
int64_t nuppreportcount (void);

/** The marks nuppreportstart was given, and how many bytes they are. */
const void *nuppreportmarks (void);
uint64_t nuppreportmarksize (void);

/**
 * Takes the buffer for the failure named by `value` and `digest`, zeroed, or
 * NULL when none is written: no folder was named, the process has written its
 * last, or that failure has a report already. nuppreportend gives it back.
 */
void *nuppreportbegin (uint64_t value, uint64_t digest);

/** Writes the buffer's first `size` bytes as a report, or none for 0. */
int64_t nuppreportend (uint64_t size);

/**
 * The environment variable at `index`, from 0, as "NAME=value", or NULL past
 * the last: what a report must not show the value of. Valid until the next
 * call, which only the thread that starts a program makes.
 */
const char *nuppreportvariable (uint64_t index);

#endif
