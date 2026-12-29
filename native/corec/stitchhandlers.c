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

#else

#include "chunkopcodes.h"
#include "context.h"
#include "directcalls.h"
#include "frameaccess.h"
#include "frames.h"
#include "guestscope.h"
#include "heap.h"
#include "servicescope.h"
#include "stitching.h"
#include "stitchindex.h"

#endif

enum {
  DISPLACEMENT_OFFSET = 4,
  INSTRUCTION_BYTES = 16,
  OPCODES = 256,

  /* What is counted besides each opcode. */
  ENTRIES = OPCODES,
  PASSED = OPCODES + 1,
  LEFT = OPCODES + 2,
  COUNTS = OPCODES + 3
};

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

/* The site of `stepover`, which stitching.nupp has no number for. */
enum { STEPPED_OVER = 6 };

_Static_assert(STITCHING_FIRST_INSTRUCTION == 0, "nuppownedsite0");
_Static_assert(STITCHING_JUMP == 1, "nuppownedsite1");
_Static_assert(STITCHING_ANY == 2, "nuppownedsite2");
_Static_assert(STITCHING_CALL == 3, "nuppownedsite3");
_Static_assert(STITCHING_STORE == 4, "nuppownedsite4");
_Static_assert(STITCHING_RETURN == 5, "nuppownedsite5");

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

/* What this thread's program has done in stitched code: how often it had the
 * runtime do each opcode, how often it went in, how many instructions it passed
 * there, and how often the interpreter went on from there. */
static _Thread_local uint64_t counts[COUNTS];

uint64_t nuppstitchcount (uint64_t which) {
  return which < COUNTS ? counts[which] : 0;
}

/* What the stencil that marks a snapshot card takes the heap to be. */
_Static_assert(NUPP_CARD_KIND == HEAP_KIND_CELL, "kind");
_Static_assert(NUPP_CARD_CLASS == OFFSET(heap_Header, sizeClass), "class");
_Static_assert(NUPP_CARD_LARGE == HEAP_CLASS_LARGE, "large");
_Static_assert(NUPP_CARD_STACKED == HEAP_CLASS_STACKED, "stacked");
_Static_assert(NUPP_CARD_LARGEBACK == HEAP_LARGE_PREFIX - HEAP_LARGE_CARD,
               "large card");
_Static_assert(NUPP_CARD_CHUNK == HEAP_CHUNK_MASK, "chunk");
_Static_assert(NUPP_CARD_TABLE == OFFSET(heap_ChunkHeader, cards), "cards");
_Static_assert(NUPP_CARD_SHIFT == HEAP_SNAPSHOT_CARD_SHIFT, "shift");

/* The same for the stencil that reads a string's length. */
_Static_assert(NUPP_STRING_KIND == HEAP_KIND_STR, "string");
_Static_assert(NUPP_STRING_LENGTH == OFFSET(heap_Header, auxLen), "length");

/* The same for the stencils that jump back in a loop. */
_Static_assert(NUPP_BACK_REMAINING == CONTEXT_REMAINING, "remaining");
_Static_assert(NUPP_BACK_CANCELLED == CONTEXT_CANCELLED, "cancelled");
_Static_assert(NUPP_BACK_STATUS == CONTEXT_STATUS, "status");
_Static_assert(NUPP_BACK_UNLIMITED == CONTEXT_UNLIMITED, "unlimited");
_Static_assert(NUPP_BACK_SERVICES == CONTEXT_SERVICE_SCOPE, "services");
_Static_assert(NUPP_BACK_HEAP == OFFSET(guestscope_Services, heap), "heap");
_Static_assert(NUPP_BACK_FINALFRAME == OFFSET(guestscope_Services, finalframe),
               "final frame");
_Static_assert(NUPP_BACK_STITCHED == OFFSET(guestscope_Services, stitched),
               "stitched");
_Static_assert(NUPP_BACK_BREAKPOINTS ==
                   OFFSET(guestscope_Services, breakpointcount),
               "breakpoints");
_Static_assert(NUPP_BACK_PROFILING == OFFSET(guestscope_Services, profiling),
               "profiling");
_Static_assert(NUPP_BACK_PENDING == OFFSET(heap_Heap, pending), "pending");
_Static_assert(NUPP_BACK_PENDINGHEAD == OFFSET(heap_Heap, pendinghead),
               "pending head");
_Static_assert(NUPP_BACK_COUNT == OFFSET(heap_Words, count), "count");
_Static_assert(NUPP_BACK_FUNCTION == OFFSET(frames_Frame, functionId),
               "function");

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
static HANDLER uint64_t stepover (void *pc, void *regs, void *ints,
                                  void *floats, void *ctx, void *frame) {
  (void)ctx;
  stepped = (struct stitchedexit){pc, frame, regs, ints, floats, 0};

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
static uint64_t step (void *ctx, struct stitchedexit *next) {
  void *table = native_loadPointer(ctx, CONTEXT_DISPATCH_TABLE);
  uint8_t opcode = *(const uint8_t *)next->pc;

  if (((const handler *)table)[opcode] == MARKS_STORE) {
    stitching_stored(next->frame, next->pc);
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
static bool follows (const struct stitchedexit *before,
                     const struct stitchedexit *after) {
  return after->frame == before->frame && after->regs == before->regs &&
         after->pc == (const uint8_t *)before->pc + INSTRUCTION_BYTES;
}

/* Whether the instruction at `before`, which returned to `caller` if it
 * returned, went on in the frame of the function it called, or in the one it
 * returned to. A coroutine ends and yields in frames that are neither. */
static bool calls (const struct stitchedexit *before, uint64_t caller,
                   const struct stitchedexit *after) {
  if (stitching_returns(*(const uint8_t *)before->pc)) {
    return (uint64_t)(uintptr_t)after->frame == caller;
  }

  return after->frame != before->frame &&
         WORD(after->frame, frames_Frame, previous) ==
             (uint64_t)(uintptr_t)before->frame;
}

/* The instruction where this thread's program went into the stitched code it is
 * in, or went on there after the runtime did one. */
static _Thread_local const uint8_t *entered;

/* Notes going into code at `next`, a back edge as the header it goes to. */
static void arrive (const struct stitchedexit *next) {
  const uint8_t *from = next->pc;

  if (*from == CHUNKOPCODES_JMP || *from == CHUNKOPCODES_JMP_IF ||
      *from == CHUNKOPCODES_JMP_IF_NOT) {
    int64_t displacement = native_load32(from, DISPLACEMENT_OFFSET);

    if (displacement < 0) {
      from += (displacement + 1) * INSTRUCTION_BYTES;
    }
  }

  entered = from;
}

/* Counts the instructions passed up to `pc`, where the runtime takes over. */
static void depart (const uint8_t *pc) {
  counts[*pc]++;

  if (pc > entered) {
    counts[PASSED] += (uint64_t)(pc - entered) / INSTRUCTION_BYTES;
  }
}

/* What `nuppstitchstep` takes for a typed call or return. */
_Static_assert(CHUNKOPCODES_TYPED_RET_I == CHUNKOPCODES_TYPED_CALLT + 1 &&
                   CHUNKOPCODES_TYPED_RET_N == CHUNKOPCODES_TYPED_CALLT + 6,
               "typed calls and returns");

/* Where stitched code goes on that had an instruction done for it. */
static _Thread_local struct stitchedmove moved;

static const struct stitchedmove *go (const struct stitchedexit *next,
                                      uint64_t code) {
  moved.to = *next;

  if (code == STITCHING_INTERPRET || !next->pc) {
    moved.code = (uint64_t)(uintptr_t)nuppstitchedleave;
    counts[LEFT]++;
  }
  else {
    moved.code = code;
    arrive(next);
  }

  return &moved;
}

/* Does what `answer`, from one of stitching's functions, says for stitched code
 * that is at `next`, until the program is where there is code again or the
 * interpreter goes on. */
static const struct stitchedmove *onward (uint64_t answer, void *ctx,
                                          struct stitchedexit *next) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);

  while (answer == STITCHING_STARTED || answer == STITCHING_STEP) {
    if (answer == STITCHING_STARTED) {
      enterframe(ctx, next);
    }
    else {
      const struct stitchedexit before = *next;
      uint64_t caller = WORD(before.frame, frames_Frame, previous);

      step(ctx, next);

      if (!next->pc ||
          (!follows(&before, next) && !calls(&before, caller, next))) {
        return go(next, STITCHING_INTERPRET);
      }
    }

    answer =
        checked(scope, stitching_resume(ctx, next->frame, next->pc, 0, scope));
  }

  if (answer == STITCHING_FAILED) {
    next->pc = NULL;
  }

  return go(next, answer);
}

/* The instruction at `pc` in `at`, with the frame's windows. */
static struct stitchedexit within (void *at, void *pc) {
  return (struct stitchedexit){
      pc,
      at,
      native_loadPointer(at, OFFSET(frames_Frame, values)),
      native_loadPointer(at, OFFSET(frames_Frame, integers)),
      native_loadPointer(at, OFFSET(frames_Frame, floats)),
      0};
}

const struct stitchedmove *nuppstitchonward (void *ctx, void *at, void *pc,
                                             const void *from) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
  struct stitchedexit next = within(at, pc);

  depart(from);

  return onward(checked(scope, stitching_resume(ctx, at, pc, 0, scope)), ctx,
                &next);
}

/* Has the interpreter do the instruction at `pc`, or one of stitching's
 * functions, as `nuppstitchstep` says. */
static __attribute__((noinline)) const struct stitchedmove *
apart (void *ctx, void *at, void *pc) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
  struct stitchedexit next = within(at, pc);
  uint64_t answer = checked(scope, stitching_within(ctx, at, pc, scope));

  if (answer != STITCHING_STEP) {
    return onward(answer, ctx, &next);
  }

  const struct stitchedexit before = next;
  uint64_t caller = WORD(at, frames_Frame, previous);

  step(ctx, &next);

  if (next.pc && follows(&before, &next) && stitching_current(ctx, at)) {
    entered = next.pc;

    return NULL;
  }

  if (!next.pc || !calls(&before, caller, &next)) {
    return go(&next, STITCHING_INTERPRET);
  }

  answer = checked(scope, stitching_resume(ctx, next.frame, next.pc, 0, scope));

  return onward(answer, ctx, &next);
}

/* The code that the typed call or return `opcode` at `pc` in `at` goes to once
 * it is done, or 0 with nothing done where it isn't the common one. */
static uint64_t direct (uint8_t opcode, void *ctx, void *at, void *pc) {
  if (opcode == CHUNKOPCODES_TYPED_CALLT) {
    return directcalls_call(ctx, at, pc,
                            native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE));
  }

  return directcalls_leave(ctx, at, pc);
}

const struct stitchedmove *nuppstitchstep (void *ctx, void *at, void *pc) {
  uint8_t opcode = *(const uint8_t *)pc;

  depart(pc);

  if (opcode < CHUNKOPCODES_TYPED_CALLT || opcode > CHUNKOPCODES_TYPED_RET_N) {
    return apart(ctx, at, pc);
  }

  /* The function of an untyped call goes on to box its results. */
  if (opcode != CHUNKOPCODES_TYPED_CALLT && !frames_istyped(at)) {
    entered = (const uint8_t *)pc + INSTRUCTION_BYTES;

    return NULL;
  }

  uint64_t code = direct(opcode, ctx, at, pc);

  if (!code) {
    return apart(ctx, at, pc);
  }

  /* Written in place: a copy of words just written would wait for them. */
  enterframe(ctx, &moved.to);
  moved.to.failed = 0;
  moved.code = code;
  arrive(&moved.to);

  return &moved;
}

/* Goes on once `status`, from one of stitchindex's functions, says that the
 * instruction at `pc` in `at` failed or called a metamethod. */
static __attribute__((noinline)) const struct stitchedmove *
elsewhere (uint64_t status, void *ctx, void *at, void *pc) {
  struct stitchedexit next = within(at, pc);

  depart(pc);

  return onward(status == STITCHINDEX_CALLED ? STITCHING_STARTED
                                             : STITCHING_FAILED,
                ctx, &next);
}

#define SHARED(name)                                                           \
  NUPP_STITCH_SHARED(name) {                                                   \
    servicescope_ServiceScope *scope =                                         \
        native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);                        \
    void *regs = native_loadPointer(at, OFFSET(frames_Frame, values));         \
    uint64_t status = stitchindex_##name(ctx, at, pc, regs, scope);            \
                                                                               \
    if (scope->error) {                                                        \
      status = STITCHINDEX_FAILED;                                             \
    }                                                                          \
                                                                               \
    if (status == STITCHINDEX_DONE) {                                          \
      return NULL;                                                             \
    }                                                                          \
                                                                               \
    return status == STITCHINDEX_STEP ? nuppstitchstep(ctx, at, pc)            \
                                      : elsewhere(status, ctx, at, pc);        \
  }

SHARED(getkey)
SHARED(setkey)
SHARED(getidx)
SHARED(setidx)
SHARED(eq)
SHARED(constant)
SHARED(library)

/* Runs the stitched code at `code` from the instruction at `next`, and leaves
 * in `next` where it left. */
static uint64_t enter (uint64_t code, void *ctx, struct stitchedexit *next) {
  counts[ENTRIES]++;
  arrive(next);

  return nuppstitchedenter((const void *)(uintptr_t)code, next->frame,
                           next->regs, ctx, next);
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
      const struct stitchedexit before = *next;
      uint64_t result = enter(answer, ctx, next);

      if (!next->pc) {
        return result;
      }

      /* It left at once, for the interpreter to run this instruction. Where it
       * did over a wrong guess, the code below it may. */
      if (!next->failed && next->pc == before.pc &&
          next->frame == before.frame) {
        return 0;
      }
    }

    uint64_t failed = next->failed;
    next->failed = 0;
    answer = checked(
        scope, stitching_resume(ctx, next->frame, next->pc, failed, scope));
  }

  return 0;
}

/* Goes on in the interpreter as `follow` leaves it. */
#define GOON(next)                                                             \
  GO_ON((const handler *)native_loadPointer(ctx, CONTEXT_DISPATCH_TABLE),      \
        (next).pc, (next).regs, (next).ints, (next).floats, ctx, (next).frame)

/* Does what `answer` says from here, then goes on in the interpreter. */
#define FOLLOW(answer)                                                         \
  struct stitchedexit next = {pc, frame, regs, ints, floats, 0};               \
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

/* A return, which goes on in its caller's code when that has some. A frame that
 * is not the caller's is one a coroutine ended for, where the interpreter goes
 * on. */
static HANDLER uint64_t returned (void *pc, void *regs, void *ints,
                                  void *floats, void *ctx, void *frame) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
  uint64_t caller = WORD(frame, frames_Frame, previous);

  if (!caller || !stitching_stitched(ctx, (void *)(uintptr_t)caller)) {
    GO_ON(HANDLERS, pc, regs, ints, floats, ctx, frame);
  }

  struct stitchedexit next = {pc, frame, regs, ints, floats, 0};
  uint64_t result = step(ctx, &next);

  if (!next.pc) {
    return result;
  }

  if ((uint64_t)(uintptr_t)next.frame == caller) {
    result = follow(
        checked(scope, stitching_resume(ctx, next.frame, next.pc, 0, scope)),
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
  stitching_stored(frame, pc);

  GO_ON(HANDLERS, pc, regs, ints, floats, ctx, frame);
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
      case STITCHING_RETURN:
        NUPP_MUSTTAIL return returned(pc, regs, ints, floats, ctx, frame);
      case STITCHING_STORE:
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
      [STITCHING_FIRST_INSTRUCTION] = enterfunction,
      [STITCHING_JUMP] = jump,
      [STITCHING_ANY] = stopat,
      [STITCHING_CALL] = calltyped,
      [STITCHING_STORE] = markstore,
      [STITCHING_RETURN] = returned,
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
    case STITCHING_RETURN:
      return (uint64_t)(uintptr_t)RETURNS;
    case STITCHING_ANY:
      return (uint64_t)(uintptr_t)STOPS;
    case STITCHING_STORE:
      return (uint64_t)(uintptr_t)MARKS_STORE;
    default:
      return 0;
  }
}
