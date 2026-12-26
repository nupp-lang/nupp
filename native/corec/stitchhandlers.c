/**
 * @file
 * @brief The interpreter's side of stitched code: the handlers that go into it.
 *
 * nupp.runtime.core.stitching puts these in an entry's dispatch table once a
 * program installs the stitcher. Each asks it for code where it stands and
 * runs that, or does what the interpreter's own handler does.
 */
#include "nuppcore.h"
#include "stencilcalls.h"
#include "context.h"
#include "frameaccess.h"
#include "servicescope.h"
#include "stitching.h"

enum { INSTRUCTION_BYTES = 16, DISPLACEMENT_OFFSET = 4 };

extern const nupp_handler nupp_dispatch[256];

/* Has `next` name the active frame, where it starts. */
static void enterframe (void *ctx, struct stitchedexit *next) {
  void *state = native_loadPointer(ctx, CONTEXT_STATE);
  void *frame = (void *)(uintptr_t)frameaccess_active(state);
  next->frame = frame;
  next->pc = (void *)(uintptr_t)frameaccess_pc(state, frame);
  next->regs = (void *)(uintptr_t)frameaccess_values(state, frame);
  next->ints = (void *)(uintptr_t)frameaccess_integers(state, frame);
  next->floats = (void *)(uintptr_t)frameaccess_floats(state, frame);
}

/* Does what `answer`, from stitching_enter or stitching_backEdge, says, and
 * leaves in `next` where the interpreter goes on: from the frame of the
 * stitcher's call, or where stitched code left for an instruction without
 * code. `next->pc` is null when the run ended, with the word answered. */
static __attribute__((noinline)) uint64_t follow (uint64_t answer, void *ctx,
                                                  struct stitchedexit *next) {
  if (answer == STITCHING_FAILED) {
    next->pc = NULL;

    return 0;
  }

  if (answer == STITCHING_STARTED) {
    enterframe(ctx, next);

    return 0;
  }

  uint64_t result = 0;

  while (answer != STITCHING_INTERPRET) {
    result = nuppstitchedenter((const void *)(uintptr_t)answer, next->frame,
                               next->regs, ctx, next);

    if (!next->pc) {
      break;
    }

    answer = stitching_resume(ctx, next->frame, next->pc);
  }

  return result;
}

/* What `answer` is once the call that made it raised nothing in the scope: a
 * failure otherwise, as in the interpreter's own handlers. */
static uint64_t checked (const servicescope_ServiceScope *scope,
                         uint64_t answer) {
  return scope->error ? STITCHING_FAILED : answer;
}

/* Goes on in the interpreter as `follow` leaves it. */
#define FOLLOW(answer)                                                         \
  struct stitchedexit next = {pc, frame, regs, ints, floats};                  \
  uint64_t result = follow((answer), ctx, &next);                              \
                                                                               \
  if (!next.pc) {                                                              \
    return result;                                                             \
  }                                                                            \
                                                                               \
  const nupp_handler *table =                                                  \
      (const nupp_handler *)native_loadPointer(ctx, CONTEXT_DISPATCH_TABLE);   \
                                                                               \
  NUPP_MUSTTAIL return table[*(const uint8_t *)next.pc](                       \
      next.pc, next.regs, next.ints, next.floats, ctx, next.frame)

/* A typed function's first instruction. */
static NUPP_HANDLER uint64_t enterfunction (void *pc, void *regs, void *ints,
                                            void *floats, void *ctx,
                                            void *frame) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
  uint64_t answer = checked(scope, stitching_enter(ctx, frame, pc, scope));

  if (answer == STITCHING_INTERPRET) {
    NUPP_MUSTTAIL return nupp_dispatch[*(const uint8_t *)pc](
        pc, regs, ints, floats, ctx, frame);
  }

  FOLLOW(answer);
}

/* A typed jump, which is a loop's back edge when it goes back. */
static NUPP_HANDLER uint64_t jump (void *pc, void *regs, void *ints,
                                   void *floats, void *ctx, void *frame) {
  int64_t displacement = native_load32(pc, DISPLACEMENT_OFFSET);
  uint64_t answer = STITCHING_INTERPRET;

  if (displacement < 0) {
    void *header = NUPP_AT(pc, (displacement + 1) * INSTRUCTION_BYTES);
    servicescope_ServiceScope *scope =
        native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
    answer = checked(scope, stitching_backEdge(ctx, frame, pc, header, scope));
  }

  if (answer == STITCHING_INTERPRET) {
    NUPP_MUSTTAIL return nupp_dispatch[*(const uint8_t *)pc](
        pc, regs, ints, floats, ctx, frame);
  }

  FOLLOW(answer);
}

/* Any instruction, while there are breakpoints. */
static NUPP_HANDLER uint64_t stopat (void *pc, void *regs, void *ints,
                                     void *floats, void *ctx, void *frame) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
  uint64_t answer = checked(scope, stitching_stop(ctx, frame, pc, scope));

  if (answer == STITCHING_INTERPRET) {
    switch (stitching_site(ctx, *(const uint8_t *)pc)) {
      case STITCHING_FIRST_INSTRUCTION:
        NUPP_MUSTTAIL return enterfunction(pc, regs, ints, floats, ctx, frame);
      case STITCHING_JUMP:
        NUPP_MUSTTAIL return jump(pc, regs, ints, floats, ctx, frame);
      default:
        NUPP_MUSTTAIL return nupp_dispatch[*(const uint8_t *)pc](
            pc, regs, ints, floats, ctx, frame);
    }
  }

  FOLLOW(answer);
}

uint64_t nuppstitchhandler (uint64_t site) {
  if (site >= STITCHING_INTERPRETER) {
    return (uint64_t)(uintptr_t)nupp_dispatch[(uint8_t)site];
  }

  switch (site) {
    case STITCHING_FIRST_INSTRUCTION:
      return (uint64_t)(uintptr_t)enterfunction;
    case STITCHING_JUMP:
      return (uint64_t)(uintptr_t)jump;
    case STITCHING_ANY:
      return (uint64_t)(uintptr_t)stopat;
    default:
      return 0;
  }
}
