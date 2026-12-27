/* Included ahead of every source of a C library the core ships on Linux.
 * From glibc 2.38 on, its headers send strtol, sscanf and the like to C23
 * versions that only that glibc has, which would keep the library from
 * loading on an older one. This keeps the versions every glibc has.
 *
 * features.h reads the feature macros once, so a source's own _GNU_SOURCE would
 * come too late. It is set here for all of them. */
#ifndef __ASSEMBLER__
#ifndef _GNU_SOURCE
#define _GNU_SOURCE 1
#endif

#include <features.h>

/* These are glibc's own names, which only features.h may define otherwise.
 * NOLINTBEGIN(bugprone-reserved-identifier,cert-dcl37-c) */
#undef __GLIBC_USE_C2X_STRTOL
#define __GLIBC_USE_C2X_STRTOL 0
#undef __GLIBC_USE_C23_STRTOL
#define __GLIBC_USE_C23_STRTOL 0

/* NOLINTEND(bugprone-reserved-identifier,cert-dcl37-c) */
#endif
