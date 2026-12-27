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
#include "servicescope.h"
#include "stitching.h"
#include "stitchindex.h"
#include "heap.h"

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

extern const nupp_handler nupp_dispatch[OPCODES];

/* What this thread's program has done in stitched code: how often it had the
 * runtime do each opcode, how often it went in, how many instructions it passed
 * there, and how often the interpreter went on from there. */
static _Thread_local uint64_t counts[COUNTS];

uint64_t nuppstitchcount (uint64_t which) {
  return which < COUNTS ? counts[which] : 0;
}

/* What the stencil that marks a snapshot card takes the heap to be. */
_Static_assert(NUPP_CARD_KIND == HEAP_KIND_CELL, "kind");
_Static_assert(NUPP_CARD_CLASS == offsetof(heap_Header, sizeClass), "class");
_Static_assert(NUPP_CARD_LARGE == HEAP_CLASS_LARGE, "large");
_Static_assert(NUPP_CARD_STACKED == HEAP_CLASS_STACKED, "stacked");
_Static_assert(NUPP_CARD_LARGEBACK == HEAP_LARGE_PREFIX - HEAP_LARGE_CARD,
               "large card");
_Static_assert(NUPP_CARD_CHUNK == HEAP_CHUNK_MASK, "chunk");
_Static_assert(NUPP_CARD_TABLE == offsetof(heap_ChunkHeader, cards), "cards");
_Static_assert(NUPP_CARD_SHIFT == HEAP_SNAPSHOT_CARD_SHIFT, "shift");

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

static NUPP_HANDLER uint64_t markstore (void *pc, void *regs, void *ints,
                                        void *floats, void *ctx, void *frame);

/* Has the interpreter run the instruction at `next` and no other, and leaves in
 * `next` where it goes on. When the instruction ended the run, or raised an
 * error nothing in this frame handles at once, `next->pc` is null and the word
 * is what the interpreter answered. */
static uint64_t step (void *ctx, struct stitchedexit *next) {
  void *table = native_loadPointer(ctx, CONTEXT_DISPATCH_TABLE);
  uint8_t opcode = *(const uint8_t *)next->pc;

  if (((const nupp_handler *)table)[opcode] == markstore) {
    stitching_stored(next->frame, next->pc);
  }

  stepped.pc = NULL;
  native_storePointer(ctx, CONTEXT_DISPATCH_TABLE, (void *)steptable);

  uint64_t result = nupp_dispatch[opcode](next->pc, next->regs, next->ints,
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
  const frames_Frame *frame = after->frame;

  if (stitching_returns(*(const uint8_t *)before->pc)) {
    return (uint64_t)(uintptr_t)frame == caller;
  }

  return frame != before->frame &&
         frame->previous == (uint64_t)(uintptr_t)before->frame;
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
      uint64_t caller = ((const frames_Frame *)before.frame)->previous;

      step(ctx, next);

      if (!next->pc ||
          (!follows(&before, next) && !calls(&before, caller, next))) {
        return go(next, STITCHING_INTERPRET);
      }
    }

    answer =
        checked(scope, stitching_resume(ctx, next->frame, next->pc, scope));
  }

  if (answer == STITCHING_FAILED) {
    next->pc = NULL;
  }

  return go(next, answer);
}

/* The instruction at `pc` in `at`, with the frame's windows. */
static struct stitchedexit within (void *at, void *pc) {
  const frames_Frame *frame = at;

  return (struct stitchedexit){pc, at, (void *)(uintptr_t)frame->values,
                               (void *)(uintptr_t)frame->integers,
                               (void *)(uintptr_t)frame->floats};
}

const struct stitchedmove *nuppstitchonward (void *ctx, void *at, void *pc,
                                             const void *from) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
  struct stitchedexit next = within(at, pc);

  depart(from);

  return onward(checked(scope, stitching_resume(ctx, at, pc, scope)), ctx,
                &next);
}

const struct stitchedmove *nuppstitchstep (void *ctx, void *at, void *pc) {
  servicescope_ServiceScope *scope =
      native_loadPointer(ctx, CONTEXT_SERVICE_SCOPE);
  struct stitchedexit next = within(at, pc);

  depart(pc);

  uint64_t answer = checked(scope, stitching_within(ctx, at, pc, scope));

  if (answer != STITCHING_STEP) {
    return onward(answer, ctx, &next);
  }

  const struct stitchedexit before = next;
  uint64_t caller = ((const frames_Frame *)at)->previous;

  step(ctx, &next);

  if (next.pc && follows(&before, &next) && stitching_current(ctx, at)) {
    entered = next.pc;

    return NULL;
  }

  if (!next.pc || !calls(&before, caller, &next)) {
    return go(&next, STITCHING_INTERPRET);
  }

  answer = checked(scope, stitching_resume(ctx, next.frame, next.pc, scope));

  return onward(answer, ctx, &next);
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
    void *regs = (void *)(uintptr_t)((const frames_Frame *)at)->values;        \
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

      /* It left at once, for the interpreter to run this instruction. */
      if (next->pc == before.pc && next->frame == before.frame) {
        return 0;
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
  uint64_t caller = ((const frames_Frame *)frame)->previous;

  if (!caller || !stitching_stitched(ctx, (void *)(uintptr_t)caller)) {
    NUPP_MUSTTAIL return nupp_dispatch[*(const uint8_t *)pc](
        pc, regs, ints, floats, ctx, frame);
  }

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

/* A store of a raw word, while stores mark snapshot cards. */
static NUPP_HANDLER uint64_t markstore (void *pc, void *regs, void *ints,
                                        void *floats, void *ctx, void *frame) {
  stitching_stored(frame, pc);

  NUPP_MUSTTAIL return nupp_dispatch[*(const uint8_t *)pc](pc, regs, ints,
                                                           floats, ctx, frame);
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
      case STITCHING_STORE:
        NUPP_MUSTTAIL return markstore(pc, regs, ints, floats, ctx, frame);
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
    case STITCHING_STORE:
      return (uint64_t)(uintptr_t)markstore;
    default:
      return 0;
  }
}
