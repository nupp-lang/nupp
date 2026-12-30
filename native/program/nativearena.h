/**
 * @file
 * @brief The arena native functions keep their frames in, and its end.
 *
 * Functions of Nupp's own backends keep their frames in a block that grows
 * upward from the free address in struct runtimecall (ownedcall.h), and never
 * check how much of it is left. An arena ends in pages that refuse access, so
 * a recursion that runs out of it stops the process with a message and
 * ARENA_OVERFLOW_STATUS instead of writing over something else.
 */
#ifndef NUPP_NATIVE_ARENA_H
#define NUPP_NATIVE_ARENA_H

#include <stddef.h>

/** The status a process ends with when an arena overflows. */
enum { ARENA_OVERFLOW_STATUS = 70 };

/** An open arena. Everything past `bytes` is for nativearena.c only. */
struct nativearena {
  char *base; /**< Its first byte, aligned to a page. */
  size_t bytes; /**< What can be written from there. */
  struct nativearena *outer; /**< The arena this thread had open before. */
  void *outerstack; /**< The signal stack it had, on POSIX. */
  size_t outerstackbytes;
  int outerstackflags;
};

/**
 * @brief Maps an arena for the calling thread and watches for its overflow.
 *
 * The host gives it memory only as it is written. The first arena of a process
 * installs the process's fault handler, which stays: a fault that is no
 * overflow of the thread's own arenas goes to the handler that was there
 * before.
 *
 * @param arena Filled in, and borrowed until nupparenaclose. A thread may have
 * several open, and closes the newest first.
 * @param bytes Its size, rounded up to whole pages. Zero asks for what the
 * environment variable NUPP_NATIVE_ARENA_BYTES says, or 256 MiB without it.
 * @return Zero, or the host's error code with nothing mapped.
 */
int nupparenaopen (struct nativearena *arena, size_t bytes);

/**
 * @brief Unmaps the calling thread's newest arena.
 *
 * Every thread that opened an arena closes it before it ends.
 *
 * @return Zero, or the host's error code.
 */
int nupparenaclose (struct nativearena *arena);

#endif
