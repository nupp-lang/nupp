/* fixture.c: the functions of the objects stencilstest reads. They are built
   by hand, when this file changes, with the flags nupp.core.stencils compiles
   every stencil with:

       clang --target=x86_64-unknown-linux-gnu ... -o x64.o
       clang --target=aarch64-unknown-linux-gnu ... -o arm64.o */
#include "nuppstencil.h"

uint64_t failed (void *ctx) __asm__("nupp.runtime.core.guestops.fail");

/* NOLINTNEXTLINE(misc-unused-parameters): the convention passes them all. */
NUPP_STENCIL_COLD add_cold2 (NUPP_STENCIL_PARAMS) {
  return failed(ctx);
}

/* Two slots into a third, failing out of line. */
NUPP_STENCIL add (NUPP_STENCIL_PARAMS) {
  uint64_t left = NUPP_SLOT_WORD(NUPP_HOLE_SLOT_I_B, 0);
  uint64_t right = NUPP_SLOT_WORD(NUPP_HOLE_SLOT_I_C, 0);
  uint64_t sum = left + right;

  if (__builtin_expect((((left ^ sum) & (right ^ sum)) >> 63) != 0, 0)) {
    NUPP_MUSTTAIL return add_cold2(NUPP_STENCIL_ARGS);
  }

  NUPP_SET_SLOT_WORD(NUPP_HOLE_SLOT_I_A, 0, sum);
  NUPP_MUSTTAIL return NUPP_HOLE_NEXT(NUPP_STENCIL_ARGS);
}

/* A constant from memory on x86-64. */
NUPP_STENCIL negate (NUPP_STENCIL_PARAMS) {
  f0 = -f0;
  NUPP_MUSTTAIL return NUPP_HOLE_NEXT(NUPP_STENCIL_ARGS);
}

/* A compare and branch, laid out with the jump last. */
NUPP_STENCIL below (NUPP_STENCIL_PARAMS) {
  if (__builtin_expect((int64_t)i0 < (int64_t)i1, 1)) {
    NUPP_MUSTTAIL return NUPP_HOLE_TARGET(NUPP_STENCIL_ARGS);
  }

  NUPP_MUSTTAIL return NUPP_HOLE_NEXT(NUPP_STENCIL_ARGS);
}
