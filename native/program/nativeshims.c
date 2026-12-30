/**
 * @file
 * @brief What the bridge asks of a runtime that a native program's has none of.
 */

#include <stddef.h>
#include <stdint.h>

#include "nativecode.h"
#include "osimports.h"
#include "releasecalls.h"

struct handlerstate;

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

/* No image's code runs in a native program, whose own code is all it has. */
size_t nuppnativebytes (const void *section) {
  (void)section;

  return 0;
}

void nuppnativecopy (const void *section, void *code) {
  (void)section;
  (void)code;
}

uint64_t nuppnativeidentity (const void *section) {
  (void)section;

  return 0;
}

const void *nuppnativelinkedcode (const void *section) {
  (void)section;

  return NULL;
}

int nuppnativeislinked (const void *code) {
  (void)code;

  return 0;
}

/* The table edges.c opens libraries with (nuppprogramopen). */
_Thread_local const uint64_t *nupp_os_imports;
