/**
 * @file
 * @brief Runs the unit of typed.nupp in a bridge its text is linked into.
 */
/* RTLD_DEFAULT is not in ISO C. */
#define _GNU_SOURCE

#include <dlfcn.h>
#include <stddef.h>

#include "entrypacket.h"
#include "nativearena.h"
#include "ownedcall.h"
#include "releasecalls.h"

/* The scope's region, in the packet's scratch. */
#define SCOPE_BYTES 65536
#define ARGUMENTS 6

/* The program's data, which its start reads. */
extern const char nupp_program_description[];

extern const char nupp_program_nupp_core_unitentry_prepare[];
extern const char nupp_program_nupp_core_unitentry_finish[];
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

/* The bridge has all the unit asks of the system. */
void *nupp_resolve (const char *library, const char *symbol) {
  (void)library;

  return dlsym(RTLD_DEFAULT, symbol);
}

/* Bundle inputs are the number of the entry, which is 0, and its arguments. */
uint64_t nupp_catalog_entry (const uint64_t *packet, uint64_t *output) {
  const uint64_t *input = (const uint64_t *)(uintptr_t)packet[PACKET_INPUT];
  char *scratch = (char *)(uintptr_t)packet[PACKET_SCRATCH];

  if (packet[PACKET_INPUT_WORDS] != ARGUMENTS + 1 ||
      packet[PACKET_SCRATCH_BYTES] < SCOPE_BYTES) {
    return 1;
  }

  /* What the unit's functions spill in, however deep they recurse. */
  struct nativearena arena;

  if (nupparenaopen(&arena, 0)) {
    return 1;
  }

  struct runtimecall call = {
      .imports = (const uint64_t *)(uintptr_t)packet[PACKET_IMPORTS],
      .spill = arena.base,
  };
  uint64_t scope =
      nuppownedcall(&call, nupp_program_nupp_core_unitentry_prepare,
                    OWNED_ARGUMENTS(scratch, SCOPE_BYTES));

  if (scope == 0) {
    nupparenaclose(&arena);

    return 1;
  }

  output[0] = nuppownedcall(
      &call, nupp_program_nupp_core_typedunits_run,
      OWNED_ARGUMENTS(input[1], input[2], input[3], input[4], input[5],
                      nupp_program_description, scope));
  output[1] = nuppownedcall(&call, nupp_program_nupp_core_unitentry_finish,
                            OWNED_ARGUMENTS(scope));

  return nupparenaclose(&arena) ? 1 : 0;
}
