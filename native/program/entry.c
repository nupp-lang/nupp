/**
 * @file
 * @brief The entry of an executable that is one native program.
 */
#include "entrypacket.h"
#include "nativeprogram.h"

extern const char nupp_program_nupp_runtime_core_nativemain_run[];

/* The program has its arguments from the bridge, and the bundle has nothing for it. */
uint64_t nupp_catalog_entry (const uint64_t *packet, uint64_t *output) {
  const uint64_t *imports = (const uint64_t *)(uintptr_t)packet[PACKET_IMPORTS];
  struct nativeprogram program;

  if (nuppprogramopen(&program, imports)) {
    return 1;
  }

  uint64_t status =
      nuppownedcall(&program.call, nupp_program_nupp_runtime_core_nativemain_run,
                    OWNED_ARGUMENTS(program.context, program.services));
  uint64_t problem = nuppprogramclose(&program);

  output[0] = 0;

  return status != 0 ? status : problem;
}
