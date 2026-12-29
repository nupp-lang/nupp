/**
 * @file
 * @brief The way into the code an image carries, and from it to the runtime.
 *
 * That code (nupp.core.native) is the same bytes on every operating system of
 * an architecture. It is entered with the frame, its value window and the
 * context in fixed registers, and calls C functions as System V does on x86-64
 * and as AAPCS64 does on arm64. What is here is built with the runtime, so it
 * meets that code with the platform's own convention.
 */
#ifndef NUPP_RELEASE_CALLS_H
#define NUPP_RELEASE_CALLS_H

#include <stddef.h>
#include <stdint.h>

/** Where compiled code left off for the interpreter. */
struct codeexit {
  void *pc; /**< The next instruction, or null when the code returned. */
  void *frame;
  void *regs;
  void *ints;
  void *floats;
};

/**
 * @brief Runs compiled code from one of its entries.
 *
 * @param code The entry's address, in executable pages.
 * @param frame The active frame.
 * @param regs The frame's value window, which its integers and floats follow.
 * @param ctx The context.
 * @param left Filled with where the code left for the interpreter.
 * @return The word a handler that ended the run answers, when `left->pc` is
 * null. Otherwise it has no meaning.
 */
uint64_t nuppcodeenter (const void *code, void *frame, void *regs, void *ctx,
                        struct codeexit *left);

/**
 * @brief Finds a runtime function compiled code calls.
 *
 * @param name The function's Nupp name.
 * @param bytes The name's length.
 * @return The address compiled code calls, or 0 for a function it never does.
 */
uint64_t nuppruntimecall (const char *name, size_t bytes);

/**
 * @brief Finds a handler that goes into compiled code or stops for the
 * debugger (releasesites.c).
 *
 * @param site 0 for a typed function's first instruction, 1 for a jump, 2
 * for any instruction while there are breakpoints, 3 for a typed call, 4 for a
 * store of a raw word while stores mark snapshot cards, 5 for a return, and 256
 * and more for the interpreter's own handler of each opcode.
 * @return The handler's address, for an entry's dispatch table, or 0.
 */
uint64_t nuppsitehandler (uint64_t site);

#endif
