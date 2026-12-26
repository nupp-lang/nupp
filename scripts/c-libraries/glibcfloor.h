/* Included ahead of every source of a C library the core ships on Linux.
 * From glibc 2.38 on, its headers send strtol, sscanf and the like to C23
 * versions that only that glibc has, which would keep the library from
 * loading on an older one. This keeps the versions every glibc has. */
#ifndef __ASSEMBLER__
#include <features.h>
#undef __GLIBC_USE_C2X_STRTOL
#define __GLIBC_USE_C2X_STRTOL 0
#undef __GLIBC_USE_C23_STRTOL
#define __GLIBC_USE_C23_STRTOL 0
#endif
