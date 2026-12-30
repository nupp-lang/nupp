/**
 * @file
 * @brief Opens and closes a program of Nupp's own native code.
 */
#include "nativeprogram.h"

#include "osimports.h"

/* What the runtime keeps at the start of the arena: its services, and then the
   context and the instances of the modules. */
#define SERVICES_BYTES 12288
#define CONTEXT_BYTES 8192

/* The program's data, which its start reads. */
extern const char nupp_program_description[];

extern const char nupp_program_nupp_runtime_core_guestscope_prepareOwned[];
extern const char nupp_program_nupp_runtime_core_guestscope_finish[];
extern const char nupp_program_nupp_runtime_core_nativeprogram_open[];
extern const char nupp_program_nupp_runtime_core_nativeprogram_close[];

/* Ends what is open, and gives the code of what the program failed with. */
static uint64_t closed (struct nativeprogram *program) {
  uint64_t services = program->services;
  uint64_t problem = 0;

  if (services != 0) {
    nuppownedcall(&program->call,
                  nupp_program_nupp_runtime_core_nativeprogram_close,
                  OWNED_ARGUMENTS(services, services));
    problem = nuppownedcall(&program->call,
                            nupp_program_nupp_runtime_core_guestscope_finish,
                            OWNED_ARGUMENTS(services));
  }

  return nupparenaclose(&program->arena) && problem == 0 ? 1 : problem;
}

int nuppprogramopen (struct nativeprogram *program, const uint64_t *imports) {
  if (nupparenaopen(&program->arena, 0)) {
    return 1;
  }

  char *room = program->arena.base;

  if (program->arena.bytes < SERVICES_BYTES + CONTEXT_BYTES) {
    nupparenaclose(&program->arena);

    return 1;
  }

  nupp_os_imports = imports;
  program->call.imports = imports;
  program->call.spill = room + SERVICES_BYTES + CONTEXT_BYTES;
  program->services = nuppownedcall(
      &program->call, nupp_program_nupp_runtime_core_guestscope_prepareOwned,
      OWNED_ARGUMENTS(room, SERVICES_BYTES));
  program->context = 0;

  if (program->services != 0) {
    program->context = nuppownedcall(
        &program->call, nupp_program_nupp_runtime_core_nativeprogram_open,
        OWNED_ARGUMENTS(program->services, room + SERVICES_BYTES, CONTEXT_BYTES,
                        nupp_program_description, program->services));
  }

  if (program->context == 0) {
    closed(program);

    return 1;
  }

  return 0;
}

uint64_t nuppprogramclose (struct nativeprogram *program) {
  return closed(program);
}
