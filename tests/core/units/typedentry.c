/**
 * @file
 * @brief Runs the unit of typed.nupp in a bridge its text is linked into.
 */
/* RTLD_DEFAULT is not in ISO C. */
#define _GNU_SOURCE

#ifndef _WIN32
#include <dlfcn.h>
#endif

#include <stddef.h>

#include "entrypacket.h"
#include "nativeprogram.h"
#include "releasecalls.h"

#define ARGUMENTS 5

extern const char nupp_program_nupp_core_typedunits_run[];

/* What ownedcall.S enters the interpreter through, which isn't here. */
const void *const nupp_owned_dispatch[1] = {NULL};
const char nupp_owned_guestops_allocationSite[1] = {0};

void nuppownedsite (struct handlerstate *state, uint64_t site) {
  (void)state;
  (void)site;
}

uint64_t nuppsitehandler (uint64_t site) {
  (void)site;

  return 0;
}

#ifdef _WIN32
/* Where the bridge's imports have its loader (native/corec/nuppedges.h). */
#define OS_DLOPEN 6
#define OS_DLSYM 7

static _Thread_local const uint64_t *loader;
#endif

/* The bridge has all the unit asks of the system. */
void *nupp_resolve (const char *library, const char *symbol) {
  (void)library;

#ifdef _WIN32
  void *(*open)(const char *, int) =
      (void *(*)(const char *, int))(uintptr_t)loader[OS_DLOPEN];
  void *(*find)(void *, const char *) =
      (void *(*)(void *, const char *))(uintptr_t)loader[OS_DLSYM];

  return find(open(NULL, 0), symbol);
#else
  return dlsym(RTLD_DEFAULT, symbol);
#endif
}

/* Bundle inputs are the number of the entry, which is 0, and its arguments. */
uint64_t nupp_catalog_entry (const uint64_t *packet, uint64_t *output) {
  const uint64_t *input = (const uint64_t *)(uintptr_t)packet[PACKET_INPUT];
  const uint64_t *imports =
      (const uint64_t *)(uintptr_t)packet[PACKET_IMPORTS];
  struct nativeprogram program;

#ifdef _WIN32
  loader = imports;
#endif

  if (packet[PACKET_INPUT_WORDS] != ARGUMENTS + 1 ||
      nuppprogramopen(&program, imports)) {
    return 1;
  }

  output[0] = nuppownedcall(
      &program.call, nupp_program_nupp_core_typedunits_run,
      OWNED_ARGUMENTS(program.context, input[1], input[2], input[3], input[4],
                      input[5], program.services));
  output[1] = nuppprogramclose(&program);

  return 0;
}
