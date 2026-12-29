/**
 * @file
 * @brief The code of one image that is linked into the program, for where
 * nothing may be mapped executable.
 *
 * A lowering writes it (nupp.core.lowering), and scripts/core-bridge links it
 * when NUPP_CORE_NATIVE_CODE names its directory. nativelinked.c is what is
 * linked otherwise.
 */
#ifndef NUPP_NATIVELINKED_H
#define NUPP_NATIVELINKED_H

#include <stdint.h>

/* The words it starts with: which section's code it is, 0 for none, and one
 * that keeps the code aligned. */
enum { NATIVE_LINKED_IDENTITY, NATIVE_LINKED_PAD, NATIVE_LINKED_CODE };

extern const uint64_t nuppnativelinked[];

/* The addresses it calls the runtime through, in the order of its section's
 * names, which are filled in when it is first run. */
extern uint64_t nuppnativelinkedslots[];

#endif
