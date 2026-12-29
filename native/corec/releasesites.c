/**
 * @file
 * @brief The handlers that go into the code an image carries, and those that
 * stop for the debugger.
 *
 * nupp.runtime.core.breakpoints puts these in an entry's dispatch table while a
 * program has such code, a breakpoint or stores that mark snapshot cards. Each
 * asks the runtime for code where it stands (nupp.runtime.core.releasecode) and
 * runs that, or does what the interpreter's own handler does.
 */
#include "nuppcore.h"
#include "releasecalls.h"

#ifdef NUPP_CORE_OWNED_RUNTIME

#include "ownedruntime.h"

#else

#include "breakpoints.h"
#include "compiledcode.h"
#include "context.h"
#include "frameaccess.h"
#include "frames.h"
#include "guestscope.h"
#include "releasecode.h"
#include "servicescope.h"

#endif

enum { DISPLACEMENT_OFFSET = 4, INSTRUCTION_BYTES = 16, OPCODES = 256 };

/* A handler of the dispatch table, by the convention of the runtime's. `GO_ON`
 * leaves a handler written here for the one of the instruction at `pc`, and
 * `RUN` calls one that returns here. The names are what the table holds for
 * each handler written here. */
#ifdef NUPP_CORE_OWNED_RUNTIME

typedef const void *handler;

/* A handler here is called from ownedcall.S, which goes on at the handler it
 * leaves in this. */
static _Thread_local struct handlerstate *going;

static uint64_t goon (handler to, void *pc, void *regs, void *ints,
                      void *floats, void *ctx, void *frame) {
  going->pc = pc;
  going->regs = regs;
  going->ints = ints;
  going->floats = floats;
  going->ctx = ctx;
  going->frame = frame;
  going->handler = to;

  return 0;
}

#define HANDLER
#define HANDLERS nupp_owned_dispatch
#define GO_ON(handlers, pc, ...)                                               \
  return goon((handlers)[*(const uint8_t *)(pc)], (pc), __VA_ARGS__)
#define RUN(handler, ...)                                                      \
  nuppownedcall(&nuppownedcurrent, (handler), OWNED_ARGUMENTS(__VA_ARGS__))

#define ENTERS_FUNCTION nuppownedsite0
#define JUMPS nuppownedsite1
#define STOPS nuppownedsite2
#define CALLS_TYPED nuppownedsite3
#define MARKS_STORE nuppownedsite4
#define RETURNS nuppownedsite5
#define STEPS_OVER nuppownedsite6

/* The site of `stepover`, which compiledcode.nupp has no number for. */
enum { STEPPED_OVER = 6 };

_Static_assert(COMPILEDCODE_FIRST_INSTRUCTION == 0, "nuppownedsite0");
_Static_assert(COMPILEDCODE_JUMP == 1, "nuppownedsite1");
_Static_assert(COMPILEDCODE_ANY == 2, "nuppownedsite2");
_Static_assert(COMPILEDCODE_CALL == 3, "nuppownedsite3");
_Static_assert(COMPILEDCODE_STORE == 4, "nuppownedsite4");
_Static_assert(COMPILEDCODE_RETURN == 5, "nuppownedsite5");

#define OFFSET(record, field) FIELD_##record##_##field

#else

typedef nupp_handler handler;

extern const nupp_handler nupp_dispatch[OPCODES];

#define HANDLER NUPP_HANDLER
#define HANDLERS nupp_dispatch
#define GO_ON(handlers, pc, ...)                                               \
  NUPP_MUSTTAIL return (handlers)[*(const uint8_t *)(pc)]((pc), __VA_ARGS__)
#define RUN(handler, ...) (handler)(__VA_ARGS__)

#define ENTERS_FUNCTION enterfunction
#define JUMPS jump
#define STOPS stopat
#define CALLS_TYPED calltyped
#define MARKS_STORE markstore
#define RETURNS returned
#define STEPS_OVER stepover

static NUPP_HANDLER uint64_t markstore (void *pc, void *regs, void *ints,
                                        void *floats, void *ctx, void *frame);

#define OFFSET(record, field) offsetof(record, field)

#endif

/* The word `field` of the `record` at `at`. */
#define WORD(at, record, field) native_load64((at), OFFSET(record, field))

/* Has `next` name the active frame, where it starts. */
static void enterframe (void *ctx, struct codeexit *next) {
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
  return scope->error ? RELEASECODE_FAILED : answer;
}

/* Where the interpreter was once it had run the one instruction `step` asked
 * for: `pc` is null until then. */
static _Thread_local struct codeexit stepped;

/* Any instruction after that one. It returns to `step`, since each handler goes
 * on to the next by a tail call. */
static HANDLER uint64_t stepover (void *pc, void *regs, void *ints,
                                  void *floats, void *ctx, void *frame) {
  (void)ctx;
  stepped = (struct codeexit){pc, frame, regs, ints, floats};

  return 0;
}

#define FOUR(handler) handler, handler, handler, handler
#define SIXTEEN(handler)                                                       \
  FOUR(handler), FOUR(handler), FOUR(handler), FOUR(handler)
#define SIXTYFOUR(handler)                                                     \
  SIXTEEN(handler), SIXTEEN(handler), SIXTEEN(handler), SIXTEEN(handler)

/* The dispatch table while one instruction runs. */
static const handler steptable[OPCODES] = {
    SIXTYFOUR(STEPS_OVER), SIXTYFOUR(STEPS_OVER), SIXTYFOUR(STEPS_OVER),
    SIXTYFOUR(STEPS_OVER)};

/* Has the interpreter run the instruction at `next` and no other, and leaves in
 * `next` where it goes on. When the instruction ended the run, or raised an
 * error nothing in this frame handles at once, `next->pc` is null and the word
 * is what the interpreter answered. */
static uint64_t step (void *ctx, struct codeexit *next) {
  void *table = native_loadPointer(ctx, CONTEXT_DISPATCH_TABLE);
  uint8_t opcode = *(const uint8_t *)next->pc;

  if (((const handler *)table)[opcode] == MARKS_STORE) {
    breakpoints_stored(next->frame, next->pc);
  }

  stepped.pc = NULL;
  native_storePointer(ctx, CONTEXT_DISPATCH_TABLE, (void *)steptable);

  uint64_t result = RUN(HANDLERS[opcode], next->pc, next->regs, next->ints,
                        next->floats, ctx, next->frame);

  native_storePointer(ctx, CONTEXT_DISPATCH_TABLE, table);
  *next = stepped;

  return result;
}

/* Whether `after` is the instruction after `before`, in the same frame where it
 * was. */
static bool follows (const struct codeexit *before,
                     const struct codeexit *after) {
  return after->frame == before->frame && after->regs == before->regs &&
         after->pc == (const uint8_t *)before->pc + INSTRUCTION_BYTES;
}

/* Runs the compiled code at `code` from the instruction at `next`, and leaves
 * in `next` where it left. */
static uint64_t enter (uint64_t code, void *ctx, struct codeexit *next) {
  return nuppcodeenter((const void *)(uintptr_t)code, next->frame, next->regs,
                       ctx, next);
}

/* Does what `answer`, from one of releasecode's functions for a site, says, and
 * leaves in `next` where the interpreter goes on: in the frame of a call it
 * made whose function has no code, or where the program is after an instruction
 * that did not go on to the one after it. `next->pc` is null when the run
 * ended, with the word answered. */
static __attribute__((noinline)) uint64_t follow (uint64_t answer, void *ctx,
                                                  struct codeexit *next) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);

  while (answer != RELEASECODE_INTERPRET) {
    if (answer == RELEASECODE_FAILED) {
      next->pc = NULL;

      return 0;
    }

    if (answer == RELEASECODE_STARTED) {
      enterframe(ctx, next);
    }
    else if (answer == RELEASECODE_STEP) {
      const struct codeexit before = *next;
      uint64_t result = step(ctx, next);

      if (!next->pc) {
        return result;
      }

      if (!follows(&before, next)) {
        return 0;
      }
    }
    else {
      const struct codeexit before = *next;
      uint64_t result = enter(answer, ctx, next);

      if (!next->pc) {
        return result;
      }

      /* It left at once, for the interpreter to run this instruction. */
      if (next->pc == before.pc && next->frame == before.frame) {
        return 0;
      }
    }

    answer =
        checked(scope, releasecode_resume(ctx, next->frame, next->pc, scope));
  }

  return 0;
}

/* Goes on in the interpreter as `follow` leaves it. */
#define GOON(next)                                                             \
  GO_ON((const handler *)native_loadPointer(ctx, CONTEXT_DISPATCH_TABLE),      \
        (next).pc, (next).regs, (next).ints, (next).floats, ctx, (next).frame)

/* Does what `answer` says from here, then goes on in the interpreter. */
#define FOLLOW(answer)                                                         \
  struct codeexit next = {pc, frame, regs, ints, floats};                      \
  uint64_t result = follow((answer), ctx, &next);                              \
                                                                               \
  if (!next.pc) {                                                              \
    return result;                                                             \
  }                                                                            \
                                                                               \
  GOON(next)

/* A typed function's first instruction. */
static HANDLER uint64_t enterfunction (void *pc, void *regs, void *ints,
                                       void *floats, void *ctx, void *frame) {
  uint64_t answer = releasecode_enter(ctx, frame, pc);

  if (answer == RELEASECODE_INTERPRET) {
    GO_ON(HANDLERS, pc, regs, ints, floats, ctx, frame);
  }

  FOLLOW(answer);
}

/* A jump, conditional or not, which closes a loop when it goes back. */
static HANDLER uint64_t jump (void *pc, void *regs, void *ints, void *floats,
                              void *ctx, void *frame) {
  int64_t displacement = native_load32(pc, DISPLACEMENT_OFFSET);
  uint64_t answer = RELEASECODE_INTERPRET;

  if (displacement < 0) {
    answer = releasecode_backEdge(ctx, frame, pc);
  }

  if (answer == RELEASECODE_INTERPRET) {
    GO_ON(HANDLERS, pc, regs, ints, floats, ctx, frame);
  }

  FOLLOW(answer);
}

/* A typed call. */
static HANDLER uint64_t calltyped (void *pc, void *regs, void *ints,
                                   void *floats, void *ctx, void *frame) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
  uint64_t answer =
      checked(scope, releasecode_typedCall(ctx, frame, pc, scope));

  FOLLOW(answer);
}

/* A return, which goes on in its caller's code when that has some. A frame that
 * is not the caller's is one a coroutine ended for, where the interpreter goes
 * on. */
static HANDLER uint64_t returned (void *pc, void *regs, void *ints,
                                  void *floats, void *ctx, void *frame) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
  uint64_t caller = WORD(frame, frames_Frame, previous);

  if (!caller || !releasecode_runs(ctx, (void *)(uintptr_t)caller)) {
    GO_ON(HANDLERS, pc, regs, ints, floats, ctx, frame);
  }

  struct codeexit next = {pc, frame, regs, ints, floats};
  uint64_t result = step(ctx, &next);

  if (!next.pc) {
    return result;
  }

  if ((uint64_t)(uintptr_t)next.frame == caller) {
    result = follow(
        checked(scope, releasecode_resume(ctx, next.frame, next.pc, scope)),
        ctx, &next);

    if (!next.pc) {
      return result;
    }
  }

  GOON(next);
}

/* A store of a raw word, while stores mark snapshot cards. */
static HANDLER uint64_t markstore (void *pc, void *regs, void *ints,
                                   void *floats, void *ctx, void *frame) {
  breakpoints_stored(frame, pc);

  GO_ON(HANDLERS, pc, regs, ints, floats, ctx, frame);
}

/* Any instruction, while there are breakpoints. */
static HANDLER uint64_t stopat (void *pc, void *regs, void *ints, void *floats,
                                void *ctx, void *frame) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
  uint64_t answer = checked(scope, breakpoints_stop(ctx, frame, pc, scope));

  if (answer == RELEASECODE_INTERPRET) {
    switch (breakpoints_site(ctx, *(const uint8_t *)pc)) {
      case COMPILEDCODE_FIRST_INSTRUCTION:
        NUPP_MUSTTAIL return enterfunction(pc, regs, ints, floats, ctx, frame);
      case COMPILEDCODE_JUMP:
        NUPP_MUSTTAIL return jump(pc, regs, ints, floats, ctx, frame);
      case COMPILEDCODE_CALL:
        NUPP_MUSTTAIL return calltyped(pc, regs, ints, floats, ctx, frame);
      case COMPILEDCODE_RETURN:
        NUPP_MUSTTAIL return returned(pc, regs, ints, floats, ctx, frame);
      case COMPILEDCODE_STORE:
        NUPP_MUSTTAIL return markstore(pc, regs, ints, floats, ctx, frame);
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
      [COMPILEDCODE_FIRST_INSTRUCTION] = enterfunction,
      [COMPILEDCODE_JUMP] = jump,
      [COMPILEDCODE_ANY] = stopat,
      [COMPILEDCODE_CALL] = calltyped,
      [COMPILEDCODE_STORE] = markstore,
      [COMPILEDCODE_RETURN] = returned,
      [STEPPED_OVER] = stepover,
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

#endif

uint64_t nuppsitehandler (uint64_t site) {
  if (site >= COMPILEDCODE_INTERPRETER) {
    return (uint64_t)(uintptr_t)HANDLERS[(uint8_t)site];
  }

  switch (site) {
    case COMPILEDCODE_FIRST_INSTRUCTION:
      return (uint64_t)(uintptr_t)ENTERS_FUNCTION;
    case COMPILEDCODE_JUMP:
      return (uint64_t)(uintptr_t)JUMPS;
    case COMPILEDCODE_CALL:
      return (uint64_t)(uintptr_t)CALLS_TYPED;
    case COMPILEDCODE_RETURN:
      return (uint64_t)(uintptr_t)RETURNS;
    case COMPILEDCODE_ANY:
      return (uint64_t)(uintptr_t)STOPS;
    case COMPILEDCODE_STORE:
      return (uint64_t)(uintptr_t)MARKS_STORE;
    default:
      return 0;
  }
}
