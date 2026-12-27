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

#ifdef NUPP_CORE_OWNED_RUNTIME

#include "ownedruntime.h"

/* A handler here is called from ownedcall.S, which goes on at the handler it
 * leaves in this. */
static _Thread_local struct handlerstate *going;

static uint64_t goon (const void *handler, void *pc, void *regs, void *ints,
                      void *floats, void *ctx, void *frame) {
  going->pc = pc;
  going->regs = regs;
  going->ints = ints;
  going->floats = floats;
  going->ctx = ctx;
  going->frame = frame;
  going->handler = handler;

  return 0;
}

#define HANDLER
#define HANDLERS nupp_owned_dispatch
#define GO_ON(handlers, pc, ...)                                               \
  return goon((handlers)[*(const uint8_t *)(pc)], (pc), __VA_ARGS__)

#else

#include "context.h"
#include "frameaccess.h"
#include "servicescope.h"
#include "stitching.h"

extern const nupp_handler nupp_dispatch[256];

#define HANDLER NUPP_HANDLER
#define HANDLERS nupp_dispatch
#define GO_ON(handlers, pc, ...)                                               \
  NUPP_MUSTTAIL return (handlers)[*(const uint8_t *)(pc)]((pc), __VA_ARGS__)

#endif

enum { DISPLACEMENT_OFFSET = 4 };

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

/* What `answer` is once the call that made it raised nothing in the scope: a
 * failure otherwise, as in the interpreter's own handlers. */
static uint64_t checked (const servicescope_ServiceScope *scope,
                         uint64_t answer) {
  return scope->error ? STITCHING_FAILED : answer;
}

/* Does what `answer`, from one of stitching's functions for a site, says, and
 * leaves in `next` where the interpreter goes on: in the frame of a call it
 * made whose function has no code, or where stitched code left for an
 * instruction without any. `next->pc` is null when the run ended, with the
 * word answered. */
static __attribute__((noinline)) uint64_t follow (uint64_t answer, void *ctx,
                                                  struct stitchedexit *next) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);

  while (answer != STITCHING_INTERPRET) {
    if (answer == STITCHING_FAILED) {
      next->pc = NULL;

      return 0;
    }

    if (answer == STITCHING_STARTED) {
      enterframe(ctx, next);
    }
    else {
      uint64_t result = nuppstitchedenter((const void *)(uintptr_t)answer,
                                          next->frame, next->regs, ctx, next);

      if (!next->pc) {
        return result;
      }
    }

    answer =
        checked(scope, stitching_resume(ctx, next->frame, next->pc, scope));
  }

  return 0;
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
  GO_ON((const nupp_handler *)native_loadPointer(ctx, CONTEXT_DISPATCH_TABLE), \
        next.pc, next.regs, next.ints, next.floats, ctx, next.frame)

/* A typed function's first instruction. */
static HANDLER uint64_t enterfunction (void *pc, void *regs, void *ints,
                                       void *floats, void *ctx, void *frame) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
  uint64_t answer = checked(scope, stitching_enter(ctx, frame, pc, scope));

  if (answer == STITCHING_INTERPRET) {
    GO_ON(HANDLERS, pc, regs, ints, floats, ctx, frame);
  }

  FOLLOW(answer);
}

/* A jump, conditional or not, which closes a loop when it goes back. */
static HANDLER uint64_t jump (void *pc, void *regs, void *ints, void *floats,
                              void *ctx, void *frame) {
  int64_t displacement = native_load32(pc, DISPLACEMENT_OFFSET);
  uint64_t answer = STITCHING_INTERPRET;

  if (displacement < 0) {
    servicescope_ServiceScope *scope =
        native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
    answer = checked(scope, stitching_backEdge(ctx, frame, pc, scope));
  }

  if (answer == STITCHING_INTERPRET) {
    GO_ON(HANDLERS, pc, regs, ints, floats, ctx, frame);
  }

  FOLLOW(answer);
}

/* A typed call. */
static HANDLER uint64_t calltyped (void *pc, void *regs, void *ints,
                                   void *floats, void *ctx, void *frame) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
  uint64_t answer = checked(scope, stitching_typedCall(ctx, frame, pc, scope));

  FOLLOW(answer);
}

/* Any instruction, while there are breakpoints. */
static HANDLER uint64_t stopat (void *pc, void *regs, void *ints, void *floats,
                                void *ctx, void *frame) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
  uint64_t answer = checked(scope, stitching_stop(ctx, frame, pc, scope));

  if (answer == STITCHING_INTERPRET) {
    switch (stitching_site(ctx, *(const uint8_t *)pc)) {
      case STITCHING_FIRST_INSTRUCTION:
        NUPP_MUSTTAIL return enterfunction(pc, regs, ints, floats, ctx, frame);
      case STITCHING_JUMP:
        NUPP_MUSTTAIL return jump(pc, regs, ints, floats, ctx, frame);
      case STITCHING_CALL:
        NUPP_MUSTTAIL return calltyped(pc, regs, ints, floats, ctx, frame);
      default:
        GO_ON(HANDLERS, pc, regs, ints, floats, ctx, frame);
    }
  }

  FOLLOW(answer);
}

#ifdef NUPP_CORE_OWNED_RUNTIME

void nuppownedsite (struct handlerstate *state, uint64_t site) {
  static uint64_t (*const handlers[])(void *, void *, void *, void *, void *,
                                      void *) = {
      [STITCHING_FIRST_INSTRUCTION] = enterfunction,
      [STITCHING_JUMP] = jump,
      [STITCHING_ANY] = stopat,
      [STITCHING_CALL] = calltyped,
  };
  struct runtimecall outer = nuppownedcurrent;
  struct handlerstate *before = going;

  nuppownedcurrent = state->call;
  going = state;
  state->result = handlers[site](state->pc, state->regs, state->ints,
                                 state->floats, state->ctx, state->frame);
  going = before;
  nuppownedcurrent = outer;
}

#define ENTERS_FUNCTION nuppownedsite0
#define JUMPS nuppownedsite1
#define STOPS nuppownedsite2
#define CALLS_TYPED nuppownedsite3

_Static_assert(STITCHING_FIRST_INSTRUCTION == 0, "nuppownedsite0");
_Static_assert(STITCHING_JUMP == 1, "nuppownedsite1");
_Static_assert(STITCHING_ANY == 2, "nuppownedsite2");
_Static_assert(STITCHING_CALL == 3, "nuppownedsite3");

#else

#define ENTERS_FUNCTION enterfunction
#define JUMPS jump
#define STOPS stopat
#define CALLS_TYPED calltyped

#endif

uint64_t nuppstitchhandler (uint64_t site) {
  if (site >= STITCHING_INTERPRETER) {
    return (uint64_t)(uintptr_t)HANDLERS[(uint8_t)site];
  }

  switch (site) {
    case STITCHING_FIRST_INSTRUCTION:
      return (uint64_t)(uintptr_t)ENTERS_FUNCTION;
    case STITCHING_JUMP:
      return (uint64_t)(uintptr_t)JUMPS;
    case STITCHING_CALL:
      return (uint64_t)(uintptr_t)CALLS_TYPED;
    case STITCHING_ANY:
      return (uint64_t)(uintptr_t)STOPS;
    default:
      return 0;
  }
}
