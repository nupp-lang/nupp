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
#include "chunkopcodes.h"
#include "context.h"
#include "frameaccess.h"
#include "frames.h"
#include "guestscope.h"
#include "servicescope.h"
#include "stitching.h"

enum { DISPLACEMENT_OFFSET = 4, INSTRUCTION_BYTES = 16, OPCODES = 256 };

extern const nupp_handler nupp_dispatch[OPCODES];

/* What this thread's program has done in stitched code: how often it left at
 * each opcode, how often it went in, and how many instructions it passed there.
 */
static _Thread_local uint64_t counts[OPCODES + 2];

uint64_t nuppstitchcount (uint64_t which) {
  return which < OPCODES + 2 ? counts[which] : 0;
}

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

/* Where the interpreter was once it had run the one instruction `step` asked
 * for: `pc` is null until then. */
static _Thread_local struct stitchedexit stepped;

/* Any instruction after that one. It returns to `step`, since each handler goes
 * on to the next by a tail call. */
static NUPP_HANDLER uint64_t stepover (void *pc, void *regs, void *ints,
                                       void *floats, void *ctx, void *frame) {
  (void)ctx;
  stepped = (struct stitchedexit){pc, frame, regs, ints, floats};

  return 0;
}

#define FOUR(handler) handler, handler, handler, handler
#define SIXTEEN(handler)                                                       \
  FOUR(handler), FOUR(handler), FOUR(handler), FOUR(handler)
#define SIXTYFOUR(handler)                                                     \
  SIXTEEN(handler), SIXTEEN(handler), SIXTEEN(handler), SIXTEEN(handler)

/* The dispatch table while one instruction runs. */
static const nupp_handler steptable[OPCODES] = {
    SIXTYFOUR(stepover), SIXTYFOUR(stepover), SIXTYFOUR(stepover),
    SIXTYFOUR(stepover)};

/* Has the interpreter run the instruction at `next` and no other, and leaves in
 * `next` where it goes on. When the instruction ended the run, or raised an
 * error nothing in this frame handles at once, `next->pc` is null and the word
 * is what the interpreter answered. */
static uint64_t step (void *ctx, struct stitchedexit *next) {
  void *table = native_loadPointer(ctx, CONTEXT_DISPATCH_TABLE);

  stepped.pc = NULL;
  native_storePointer(ctx, CONTEXT_DISPATCH_TABLE, (void *)steptable);

  uint64_t result = nupp_dispatch[*(const uint8_t *)next->pc](
      next->pc, next->regs, next->ints, next->floats, ctx, next->frame);

  native_storePointer(ctx, CONTEXT_DISPATCH_TABLE, table);
  *next = stepped;

  return result;
}

/* Whether `after` is the instruction after `before`, in the same frame where it
 * was. */
static bool follows (const struct stitchedexit *before,
                     const struct stitchedexit *after) {
  return after->frame == before->frame && after->regs == before->regs &&
         after->pc == (const uint8_t *)before->pc + INSTRUCTION_BYTES;
}

/* Runs the stitched code at `code` from the instruction at `next`, and leaves
 * in `next` where it left. */
static uint64_t enter (uint64_t code, void *ctx, struct stitchedexit *next) {
  const uint8_t *from = next->pc;
  void *frame = next->frame;

  /* Code goes on at the header of a loop its jump closes. */
  if (*from == CHUNKOPCODES_JMP || *from == CHUNKOPCODES_JMP_IF ||
      *from == CHUNKOPCODES_JMP_IF_NOT) {
    int64_t displacement = native_load32(from, DISPLACEMENT_OFFSET);

    if (displacement < 0) {
      from += (displacement + 1) * INSTRUCTION_BYTES;
    }
  }

  uint64_t result = nuppstitchedenter((const void *)(uintptr_t)code,
                                      next->frame, next->regs, ctx, next);

  counts[OPCODES]++;

  if (next->pc) {
    const uint8_t *left = next->pc;
    counts[*left]++;

    if (next->frame == frame && left > from) {
      counts[OPCODES + 1] += (uint64_t)(left - from) / INSTRUCTION_BYTES;
    }
  }

  return result;
}

/* Does what `answer`, from one of stitching's functions for a site, says, and
 * leaves in `next` where the interpreter goes on: in the frame of a call it
 * made whose function has no code, or where the program is after an instruction
 * that did not go on to the one after it. `next->pc` is null when the run
 * ended, with the word answered. */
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
    else if (answer == STITCHING_STEP) {
      const struct stitchedexit before = *next;
      uint64_t result = step(ctx, next);

      if (!next->pc) {
        return result;
      }

      if (!follows(&before, next)) {
        return 0;
      }
    }
    else {
      uint64_t result = enter(answer, ctx, next);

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
#define GOON(next)                                                             \
  const nupp_handler *table =                                                  \
      (const nupp_handler *)native_loadPointer(ctx, CONTEXT_DISPATCH_TABLE);   \
                                                                               \
  NUPP_MUSTTAIL return table[*(const uint8_t *)(next).pc](                     \
      (next).pc, (next).regs, (next).ints, (next).floats, ctx, (next).frame)

/* Does what `answer` says from here, then goes on in the interpreter. */
#define FOLLOW(answer)                                                         \
  struct stitchedexit next = {pc, frame, regs, ints, floats};                  \
  uint64_t result = follow((answer), ctx, &next);                              \
                                                                               \
  if (!next.pc) {                                                              \
    return result;                                                             \
  }                                                                            \
                                                                               \
  GOON(next)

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

/* A jump, conditional or not, which closes a loop when it goes back. */
static NUPP_HANDLER uint64_t jump (void *pc, void *regs, void *ints,
                                   void *floats, void *ctx, void *frame) {
  int64_t displacement = native_load32(pc, DISPLACEMENT_OFFSET);
  uint64_t answer = STITCHING_INTERPRET;

  if (displacement < 0) {
    servicescope_ServiceScope *scope =
        native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
    answer = checked(scope, stitching_backEdge(ctx, frame, pc, scope));
  }

  if (answer == STITCHING_INTERPRET) {
    NUPP_MUSTTAIL return nupp_dispatch[*(const uint8_t *)pc](
        pc, regs, ints, floats, ctx, frame);
  }

  FOLLOW(answer);
}

/* A typed call. */
static NUPP_HANDLER uint64_t calltyped (void *pc, void *regs, void *ints,
                                        void *floats, void *ctx, void *frame) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
  uint64_t answer = checked(scope, stitching_typedCall(ctx, frame, pc, scope));

  FOLLOW(answer);
}

/* A return, which goes on in its caller's code when that has some. A frame that
 * is not the caller's is one a coroutine ended for, where the interpreter goes
 * on. */
static NUPP_HANDLER uint64_t returned (void *pc, void *regs, void *ints,
                                       void *floats, void *ctx, void *frame) {
  const guestscope_Services *services =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);

  /* Nothing is stitched yet. */
  if (!services->stitchregion) {
    NUPP_MUSTTAIL return nupp_dispatch[*(const uint8_t *)pc](
        pc, regs, ints, floats, ctx, frame);
  }

  uint64_t caller = ((const frames_Frame *)frame)->previous;
  struct stitchedexit next = {pc, frame, regs, ints, floats};
  uint64_t result = step(ctx, &next);

  if (!next.pc) {
    return result;
  }

  if ((uint64_t)(uintptr_t)next.frame == caller) {
    servicescope_ServiceScope *scope =
        native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
    result = follow(
        checked(scope, stitching_resume(ctx, next.frame, next.pc, scope)), ctx,
        &next);

    if (!next.pc) {
      return result;
    }
  }

  GOON(next);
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
      case STITCHING_CALL:
        NUPP_MUSTTAIL return calltyped(pc, regs, ints, floats, ctx, frame);
      case STITCHING_RETURN:
        NUPP_MUSTTAIL return returned(pc, regs, ints, floats, ctx, frame);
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
    case STITCHING_CALL:
      return (uint64_t)(uintptr_t)calltyped;
    case STITCHING_RETURN:
      return (uint64_t)(uintptr_t)returned;
    case STITCHING_ANY:
      return (uint64_t)(uintptr_t)stopat;
    default:
      return 0;
  }
}
