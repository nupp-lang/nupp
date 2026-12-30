/* osimports.h: the table of functions the bridge gives the core through the
   entry packet, and what edges.c has, which needs nothing else of the runtime.
 */
#ifndef OSIMPORTS_H
#define OSIMPORTS_H

#include <stdint.h>

/* The bridge's OS import table, borrowed for this thread's core entry. */
extern _Thread_local const uint64_t *nupp_os_imports;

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

#define NUPP_OS(slot, type) ((type)(uintptr_t)nupp_os_imports[slot])

/* The visitor a foreign walk calls back (a libffi closure), in edges.c. */
void nupp_collector (void *cif, void *ret, void **args, void *userdata);

/* The address of `symbol` in `library`. It ends the program where there is
 * none. */
void *nupp_resolve (const char *library, const char *symbol);

#endif
