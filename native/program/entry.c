/**
 * @file
 * @brief The entry of an executable that is one native program.
 */
#include <stdio.h>
#include <stdlib.h>

#include "entrypacket.h"
#include "nativeprogram.h"

/* Has a program say as it ends how many stores the check of cycles settled in
   each way. */
#define COUNTS "NUPP_OWNERSHIP_COUNTS"

extern const char nupp_program_nupp_runtime_core_nativemain_run[];
extern const char nupp_program_nupp_runtime_core_nativeprogram_asked[];

/* The answers of nupp.runtime.vm.ownershipcheck, in their order. */
static const char *const outcomes[] = {"nothing", "same_owner", "other_group",
                                       "new",     "ordered",    "refused"};

/* Writes the counts of the stores that `program` made. */
static void writecounts (struct nativeprogram *program) {
  size_t each;

  for (each = 0; each < sizeof(outcomes) / sizeof(outcomes[0]); each++) {
    uint64_t count = nuppownedcall(
        &program->call, nupp_program_nupp_runtime_core_nativeprogram_asked,
        OWNED_ARGUMENTS(program->context, each, program->services));

    fprintf(stderr, "ownership %s %llu\n", outcomes[each],
            (unsigned long long)count);
  }
}

/* The program has its arguments from the bridge, and the bundle has nothing for
 * it. */
uint64_t nupp_catalog_entry (const uint64_t *packet, uint64_t *output) {
  const uint64_t *imports = (const uint64_t *)(uintptr_t)packet[PACKET_IMPORTS];
  struct nativeprogram program;

  if (nuppprogramopen(&program, imports)) {
    return 1;
  }

  uint64_t status = nuppownedcall(
      &program.call, nupp_program_nupp_runtime_core_nativemain_run,
      OWNED_ARGUMENTS(program.context, program.services));

  if (getenv(COUNTS) != NULL) {
    writecounts(&program);
  }

  uint64_t problem = nuppprogramclose(&program);

  output[0] = 0;

  return status != 0 ? status : problem;
}
