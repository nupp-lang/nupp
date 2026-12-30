/**
 * @file
 * @brief The functions of the runtime Nupp's own backends built, for C.
 */
#ifdef NUPP_CORE_OWNED_RUNTIME

#include "osimports.h"
#include "ownedruntime.h"

_Static_assert(OS_IMPORT_COUNT == RUNTIME_IMPORT_COUNT, "the bridge's imports");

_Thread_local struct runtimecall nuppownedcurrent;

OWNED_CALLS(OWNED_CALL)

#endif
