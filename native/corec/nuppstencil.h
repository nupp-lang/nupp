/* nuppstencil.h: what the C of a stencil is written against
   (nupp.core.stencils). A stencil is one typed instruction's handler with its
   operands as holes: each extern symbol below stands for a value that is
   written into the code when the stencil is copied. */
#ifndef NUPPSTENCIL_H
#define NUPPSTENCIL_H

#include "nuppcore.h"

/* The arguments every stencil takes and passes to the one after it: the frame,
   its first value slot, the context, then the registers that hold slots
   between stencils. The integer and float slots follow the value slots, so one
   window pointer reaches every slot of a frame. */
#define NUPP_STENCIL_PARAMS                                                    \
  void *frame, void *regs, void *ctx, uint64_t i0, uint64_t i1, uint64_t i2,   \
      uint64_t i3, double f0, double f1
#define NUPP_STENCIL_ARGS frame, regs, ctx, i0, i1, i2, i3, f0, f1

#define NUPP_STENCIL NUPP_HANDLER __attribute__((noinline)) uint64_t

/* A failure path, compiled apart so that the code that continues ends with the
   jump to the next stencil. */
#define NUPP_STENCIL_COLD NUPP_HANDLER __attribute__((noinline, cold)) uint64_t

/* Where a stencil goes: the next instruction, its jump's target, or out of
   stitched code to the interpreter. The last takes the program counter and the
   integer and float windows in i0, i1 and i2. */
NUPP_HANDLER uint64_t NUPP_HOLE_NEXT(NUPP_STENCIL_PARAMS);
NUPP_HANDLER uint64_t NUPP_HOLE_TARGET(NUPP_STENCIL_PARAMS);
NUPP_HANDLER uint64_t NUPP_HOLE_EXIT(NUPP_STENCIL_PARAMS);

/* What the runtime does for an instruction in place of a copy of its handler
   (native/corec/stitchhandlers.c): null once the code can go on at the next
   stencil, or else where nuppstitchedgo goes on. */
#define NUPP_STENCIL_DOES(name, symbol)                                        \
  extern const void *name(void *ctx, void *frame, void *pc) __asm__(symbol)

NUPP_STENCIL_DOES(nuppstitchstep, "nupp.stitch.step");
NUPP_STENCIL_DOES(nuppstitchgetkey, "nupp.stitch.getkey");
NUPP_STENCIL_DOES(nuppstitchsetkey, "nupp.stitch.setkey");
NUPP_STENCIL_DOES(nuppstitchgetidx, "nupp.stitch.getidx");
NUPP_STENCIL_DOES(nuppstitchsetidx, "nupp.stitch.setidx");
NUPP_STENCIL_DOES(nuppstitcheq, "nupp.stitch.eq");
NUPP_STENCIL_DOES(nuppstitchconstant, "nupp.stitch.constant");
NUPP_STENCIL_DOES(nuppstitchlibrary, "nupp.stitch.library");

/* Where the code goes on once the stencil of `from` went to `pc` in another
   frame. */
extern const void *nuppstitchonward (void *ctx, void *frame, void *pc,
                                     void *from) __asm__("nupp.stitch.onward");

/* Goes on where `i0`, what one of those answered, says. */
NUPP_HANDLER
uint64_t nuppstitchedgo(NUPP_STENCIL_PARAMS) __asm__("nupp.stitch.go");

/* The body of a stencil that has the runtime do its instruction. Its slots are
   in the frame, and it leaves nothing in a register. */
#define NUPP_STENCIL_HAVE(does)                                                \
  i0 = (uint64_t)does(ctx, frame, (void *)NUPP_WORD64(NUPP_HOLE_PC));          \
  __asm__ volatile("" : "=r"(i1), "=r"(i2), "=r"(i3));                         \
  __asm__ volatile("" : NUPP_ANY_FLOAT(f0), NUPP_ANY_FLOAT(f1));               \
                                                                               \
  /* The next stencil's jump comes last, where the stitcher leaves it out. */  \
  if (__builtin_expect(i0 != 0, 1)) {                                          \
    NUPP_MUSTTAIL return nuppstitchedgo(NUPP_STENCIL_ARGS);                    \
  }                                                                            \
                                                                               \
  NUPP_MUSTTAIL return NUPP_HOLE_NEXT(NUPP_STENCIL_ARGS)

/* A hole is weak, so the compiler infers nothing from its address: not that it
   is nonzero, and not that two of them differ. */
#define NUPP_HOLE(name)                                                        \
  extern __attribute__((weak, visibility("hidden"))) char(name)[]

/* The bytes from the window to the slot a field names, by the slot's class. */
NUPP_HOLE(NUPP_HOLE_SLOT_V_A);
NUPP_HOLE(NUPP_HOLE_SLOT_V_B);
NUPP_HOLE(NUPP_HOLE_SLOT_V_C);
NUPP_HOLE(NUPP_HOLE_SLOT_I_A);
NUPP_HOLE(NUPP_HOLE_SLOT_I_B);
NUPP_HOLE(NUPP_HOLE_SLOT_I_C);
NUPP_HOLE(NUPP_HOLE_SLOT_F_A);
NUPP_HOLE(NUPP_HOLE_SLOT_F_B);
NUPP_HOLE(NUPP_HOLE_SLOT_F_C);

/* The bytes from the window to the integer and the float slots. */
NUPP_HOLE(NUPP_HOLE_INTEGERS);
NUPP_HOLE(NUPP_HOLE_FLOATS);

/* The value of a field, the 32-bit constant an operand's slot is known to
   hold, and the address of the instruction. */
NUPP_HOLE(NUPP_HOLE_OPERAND_A);
NUPP_HOLE(NUPP_HOLE_OPERAND_B);
NUPP_HOLE(NUPP_HOLE_OPERAND_C);
NUPP_HOLE(NUPP_HOLE_OPERAND_D);
NUPP_HOLE(NUPP_HOLE_OPERAND_W);
NUPP_HOLE(NUPP_HOLE_CONSTANT_A);
NUPP_HOLE(NUPP_HOLE_CONSTANT_B);
NUPP_HOLE(NUPP_HOLE_CONSTANT_C);
NUPP_HOLE(NUPP_HOLE_PC);

/* What the runtime has of the function's code, right before it: the function's
   state while this is the code it runs. */
NUPP_HOLE(NUPP_HOLE_HEADER);

/* NUPP_BYTE is a hole's low 16 bits, which hold any byte field, NUPP_WORD32
   its low 32 and NUPP_WORD64 all 64. The slot
   accesses take a hole and a constant number of bytes past it. A value is
   materialized by an instruction of its own, which the compiler cannot reason
   through. */
#if defined(__x86_64__)
#define NUPP_BYTE(hole) NUPP_WORD32(hole)
#define NUPP_WORD32(hole)                                                      \
  ({                                                                           \
    uint32_t word_;                                                            \
    __asm__("movl $" #hole ", %0" : "=r"(word_));                              \
    word_;                                                                     \
  })
#define NUPP_WORD64(hole)                                                      \
  ({                                                                           \
    uint64_t word_;                                                            \
    __asm__("movabsq $" #hole ", %0" : "=r"(word_));                           \
    word_;                                                                     \
  })
#define NUPP_ADDRESS(hole)                                                     \
  ({                                                                           \
    uint64_t address_;                                                         \
    __asm__("leaq " #hole "(%%rip), %0" : "=r"(address_));                     \
    address_;                                                                  \
  })
typedef uint64_t __attribute__((may_alias)) nupp_slotword;
typedef double __attribute__((may_alias)) nupp_slotfloat;
#define NUPP_SLOT_AT(type, hole, bytes)                                        \
  (*(type *)((uint8_t *)regs + (intptr_t)(hole) + (bytes)))
#define NUPP_SLOT_WORD(hole, bytes) NUPP_SLOT_AT(nupp_slotword, hole, bytes)
#define NUPP_SLOT_FLOAT(hole, bytes) NUPP_SLOT_AT(nupp_slotfloat, hole, bytes)
#define NUPP_SET_SLOT_WORD(hole, bytes, value)                                 \
  (NUPP_SLOT_AT(nupp_slotword, hole, bytes) = (value))
#define NUPP_SET_SLOT_FLOAT(hole, bytes, value)                                \
  (NUPP_SLOT_AT(nupp_slotfloat, hole, bytes) = (value))
#define NUPP_ANY_FLOAT(name) "=x"(name)
#define NUPP_CLOBBER_FLOAT(name) __asm__("" : NUPP_ANY_FLOAT(name))

/* The doubles from here up are whole. */
#define NUPP_WHOLE 4503599627370496.0

/* The baseline x86-64 has no instruction for floor, and a stencil calls no C
   library. */
static inline double nuppstencilfloor (double value) {
  if (__builtin_fabs(value) < NUPP_WHOLE) {
    double whole = (double)(int64_t)value;

    return __builtin_copysign(whole > value ? whole - 1.0 : whole, value);
  }

  return value + 0.0;
}

#undef native_floor
#define native_floor nuppstencilfloor
#elif defined(__aarch64__)
#define NUPP_BYTE(hole)                                                        \
  ({                                                                           \
    uint32_t word_;                                                            \
    __asm__("movz %w0, #:abs_g0_nc:" #hole : "=r"(word_));                     \
    word_;                                                                     \
  })
#define NUPP_WORD32(hole)                                                      \
  ({                                                                           \
    uint32_t word_;                                                            \
    __asm__("movz %w0, #:abs_g0_nc:" #hole "\n\t"                              \
            "movk %w0, #:abs_g1_nc:" #hole                                     \
            : "=r"(word_));                                                    \
    word_;                                                                     \
  })
#define NUPP_WORD64(hole)                                                      \
  ({                                                                           \
    uint64_t word_;                                                            \
    __asm__("movz %0, #:abs_g0_nc:" #hole "\n\t"                               \
            "movk %0, #:abs_g1_nc:" #hole "\n\t"                               \
            "movk %0, #:abs_g2_nc:" #hole "\n\t"                               \
            "movk %0, #:abs_g3:" #hole                                         \
            : "=r"(word_));                                                    \
    word_;                                                                     \
  })
#define NUPP_ADDRESS(hole)                                                     \
  ({                                                                           \
    uint64_t address_;                                                         \
    __asm__("adr %0, " #hole : "=r"(address_));                                \
    address_;                                                                  \
  })

/* What a load or a store reaches: any slot an unsigned scaled offset does. */
typedef struct nupp_window {
  uint8_t bytes[32768];
} __attribute__((may_alias)) nupp_window;

#define NUPP_SLOT_LOAD(type, constraint, modifier, hole, bytes)                \
  ({                                                                           \
    type slot_;                                                                \
    __asm__("ldr %" modifier "0, [%1, :lo12:" #hole "+" #bytes "]"             \
            : constraint(slot_)                                                \
            : "r"(regs), "m"(*(const nupp_window *)regs));                     \
    slot_;                                                                     \
  })
#define NUPP_SLOT_STORE(type, constraint, modifier, hole, bytes, value)        \
  ({                                                                           \
    type slot_ = (value);                                                      \
    __asm__("str %" modifier "1, [%2, :lo12:" #hole "+" #bytes "]"             \
            : "+m"(*(nupp_window *)regs)                                       \
            : constraint(slot_), "r"(regs));                                   \
  })
#define NUPP_SLOT_WORD(hole, bytes)                                            \
  NUPP_SLOT_LOAD(uint64_t, "=r", "x", hole, bytes)
#define NUPP_SLOT_FLOAT(hole, bytes)                                           \
  NUPP_SLOT_LOAD(double, "=w", "d", hole, bytes)
#define NUPP_SET_SLOT_WORD(hole, bytes, value)                                 \
  NUPP_SLOT_STORE(uint64_t, "r", "x", hole, bytes, value)
#define NUPP_SET_SLOT_FLOAT(hole, bytes, value)                                \
  NUPP_SLOT_STORE(double, "w", "d", hole, bytes, value)
#define NUPP_ANY_FLOAT(name) "=w"(name)
#define NUPP_CLOBBER_FLOAT(name) __asm__("" : NUPP_ANY_FLOAT(name))
#else
#error "stencils are built for x86-64 and arm64"
#endif

/* Marks the snapshot card of `object`, when it is a collected one. */
static inline void nuppmarkcard (uint64_t object) {
  uint64_t address = object & NUPP_CARD_PAYLOAD;
  const uint8_t *header = (const uint8_t *)(uintptr_t)address;
  uint8_t sizeclass = header[NUPP_CARD_CLASS];

  if (header[0] == NUPP_CARD_KIND && sizeclass != NUPP_CARD_STACKED) {
    uint64_t chunk = address & ~NUPP_CARD_CHUNK;
    uint64_t card = address - NUPP_CARD_LARGEBACK;

    if (sizeclass != NUPP_CARD_LARGE) {
      card = *(const uint64_t *)(uintptr_t)(chunk + NUPP_CARD_TABLE) +
             ((address & NUPP_CARD_CHUNK) >> NUPP_CARD_SHIFT);
    }

    *(uint8_t *)(uintptr_t)card = 1;
  }
}

/* Whether a loop jumps back without the runtime, charging the program for it:
   nothing stops the program, no finalizer waits, nothing is counted, there is
   no breakpoint, and `code` is still what the function runs. Every load is
   made, since it is nearly always so. */
static inline bool nuppstencilquiet (const void *frame, void *ctx,
                                     uint64_t code) {
  const void *services = native_loadPointer(ctx, NUPP_BACK_SERVICES);
  const void *heap = native_loadPointer(services, NUPP_BACK_HEAP);
  const void *pending = native_loadPointer(heap, NUPP_BACK_PENDING);
  const uint64_t *states = native_loadPointer(services, NUPP_BACK_STITCHED);
  uint64_t remaining = native_load64(ctx, NUPP_BACK_REMAINING);
  uint64_t busy = native_load64(ctx, NUPP_BACK_STATUS) |
                  native_load64(ctx, NUPP_BACK_CANCELLED) |
                  native_load64(services, NUPP_BACK_FINALFRAME) |
                  native_load64(services, NUPP_BACK_BREAKPOINTS) |
                  native_load64(services, NUPP_BACK_PROFILING);

  busy |= native_load64(pending, NUPP_BACK_COUNT) ^
          native_load64(heap, NUPP_BACK_PENDINGHEAD);
  busy |= states[native_load64(frame, NUPP_BACK_FUNCTION)] ^ code;

  if (__builtin_expect(busy != 0, 0)) {
    return false;
  }

  if (__builtin_expect(remaining != NUPP_BACK_UNLIMITED, 0)) {
    if (remaining == 0) {
      return false;
    }

    native_store64(ctx, NUPP_BACK_REMAINING, remaining - 1);
  }

  return true;
}

/* The body of a stencil that jumps back in a loop. `call` is its failure path,
   which has the runtime make the jump. */
#define NUPP_STENCIL_BACK(call)                                                \
  if (__builtin_expect(                                                        \
          nuppstencilquiet(frame, ctx, NUPP_ADDRESS(NUPP_HOLE_HEADER)), 1)) {  \
    NUPP_MUSTTAIL return NUPP_HOLE_TARGET(NUPP_STENCIL_ARGS);                  \
  }                                                                            \
                                                                               \
  NUPP_MUSTTAIL return call(NUPP_STENCIL_ARGS)

/* The body of the stencil that reads the length of a string. `call` is its
   failure path, which has the runtime read that of anything else. */
#define NUPP_STENCIL_LENGTH(call)                                              \
  uint64_t value = NUPP_SLOT_WORD(NUPP_HOLE_SLOT_V_B, 0);                      \
  const uint8_t *header =                                                      \
      (const uint8_t *)(uintptr_t)(value & NUPP_CARD_PAYLOAD);                 \
                                                                               \
  if (__builtin_expect((value & NUPP_STRING_TAGS) != NUPP_STRING_OBJECT, 0) || \
      __builtin_expect(header[0] != NUPP_STRING_KIND, 0)) {                    \
    NUPP_MUSTTAIL return call(NUPP_STENCIL_ARGS);                              \
  }                                                                            \
                                                                               \
  NUPP_SET_SLOT_WORD(NUPP_HOLE_SLOT_V_A, 0,                                    \
                     NUPP_STRING_INTEGER |                                     \
                         native_load64(header, NUPP_STRING_LENGTH));           \
  NUPP_MUSTTAIL return NUPP_HOLE_NEXT(NUPP_STENCIL_ARGS)

/* A register whose value does not outlive the call a stencil made. */
#define NUPP_CLOBBER_WORD(name) __asm__("" : "=r"(name))

#endif
