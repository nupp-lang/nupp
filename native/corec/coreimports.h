/**
 * @file
 * @brief Runtime imports from the bridge entry packet.
 */
#ifndef NUPP_CORE_IMPORTS_H
#define NUPP_CORE_IMPORTS_H

#include <stdint.h>

enum {
  OS_POOL_START,
  OS_POOL_SUBMIT,
  OS_POOL_TAKE,
  OS_POOL_FINISH,
  OS_POOL_CANCEL,
  OS_POOL_SETTLE,
  OS_DLOPEN,
  OS_DLSYM,
  OS_DLCLOSE,
  OS_FOREIGN_TABLE,
  OS_IMPORT_COUNT
};

/** Copies a foreign walk's item into its caller-owned record. */
void nupp_collector (void *cif, void *ret, void **args, void *userdata);

#ifdef NUPP_CORE_OWNED_RUNTIME

/** Resolves a native runtime import and retains it in the bridge's slot. */
void *nupp_owned_resolve (const uint64_t *imports, uint32_t slot,
                          const char *library, const char *symbol);
#else

/** The bridge's OS import table, borrowed for this thread's core entry. */
extern _Thread_local const uint64_t *nupp_os_imports;
#endif

#endif
