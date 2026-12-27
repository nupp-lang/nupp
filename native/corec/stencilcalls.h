/**
 * @file
 * @brief The way into stitched code, out of it, and from it to the runtime.
 *
 * Stitched code (nupp.core.stitch) is the same bytes on every operating
 * system of an architecture. It holds the frame, its value window and the
 * context in fixed registers, and calls C functions as System V does on
 * x86-64 and as AAPCS64 does on arm64. What is here is built with the
 * runtime, so it meets that code with the platform's own convention.
 */
#ifndef NUPP_STENCIL_CALLS_H
#define NUPP_STENCIL_CALLS_H

#include <stddef.h>
#include <stdint.h>

/** Where stitched code left off for the interpreter. */
struct stitchedexit {
  void *pc; /**< The next instruction, or null when the code returned. */
  void *frame;
  void *regs;
  void *ints;
  void *floats;
};

/**
 * @brief Runs stitched code from one of its flushed entries.
 *
 * @param code The entry's address, in executable pages.
 * @param frame The active frame.
 * @param regs The frame's value window, which its integers and floats follow.
 * @param ctx The context.
 * @param left Filled with where the code left for the interpreter.
 * @return The word a handler that ended the run answers, when `left->pc` is
 * null. Otherwise it has no meaning.
 */
uint64_t nuppstitchedenter (const void *code, void *frame, void *regs,
                            void *ctx, struct stitchedexit *left);

/**
 * @brief Finds what a stencil's hole names.
 *
 * @param name A runtime function a stencil calls, by its Nupp name, or
 * `NUPP_HOLE_EXIT`, where stitched code leaves for the interpreter.
 * @param bytes The name's length.
 * @return The address stitched code jumps to or calls, or 0 for a name no
 * stencil has.
 */
uint64_t nuppstencilcall (const char *name, size_t bytes);

/**
 * @brief Finds a handler that goes into stitched code (stitchhandlers.c).
 *
 * @param site 0 for a typed function's first instruction, 1 for a jump, 2
 * for any instruction while there are breakpoints, 3 for a typed call, 5 for a
 * return, and 256 and more for the interpreter's own handler of each opcode.
 * @return The handler's address, for an entry's dispatch table, or 0.
 */
uint64_t nuppstitchhandler (uint64_t site);

/**
 * @brief Counts what this thread's program did in stitched code.
 *
 * @param which An opcode for how often the code left at it, 256 for how often
 * the program went into code, and 257 for how many instructions it passed
 * there, those a branch skipped too.
 */
uint64_t nuppstitchcount (uint64_t which);

#endif
