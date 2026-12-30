/**
 * @file
 * @brief Opens and closes a program of Nupp's own native code
 * (nupp.core.nativeprogram).
 */
#ifndef nativeprogram_h
#define nativeprogram_h

#include <stdint.h>

#include "nativearena.h"
#include "ownedcall.h"

/** A program that is open. The struct is the caller's, and stays where it is
 * until the program is closed. */
struct nativeprogram {
  struct nativearena arena; /**< What its functions keep their frames in. */
  struct runtimecall call;  /**< What C enters its functions with. */
  uint64_t services;        /**< The scope each function takes last. */
  uint64_t context;         /**< What each function takes first. */
};

/** Opens the program linked into this executable, whose calls of the system go
 * through `imports`. Returns 0, or 1 with nothing left open. */
int nuppprogramopen (struct nativeprogram *program, const uint64_t *imports);

/** Frees all that the program has. Returns 0, or the code of what it failed
 * with (nupp.runtime.core.guestscope). */
uint64_t nuppprogramclose (struct nativeprogram *program);

#endif
