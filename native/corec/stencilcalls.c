/**
 * @file
 * @brief The way into stitched code, out of it, and from it to the runtime.
 */
#include "stencilcalls.h"

#include <stdbool.h>
#include <string.h>

/* clang-format off */

/* Every runtime function a stencil or tier 2's code calls: its result, its C
 * name, its Nupp name, its parameters and its arguments. The last is the
 * service scope for a function the runtime's C declares with one. stitchtest
 * holds the list to the stencil tables. */
#define RUNTIME_CALLS(CALL) \
        CALL(uint64_t, coreintegers_bitsOf, "nupp.runtime.core.coreintegers.bitsOf", \
             (uint64_t value), \
             (value)) \
        CALL(uint64_t, coreintegers_floatToBits, "nupp.runtime.core.coreintegers.floatToBits", \
             (uint64_t fbits), \
             (fbits)) \
        CALL(bool, coreintegers_integralFloat, "nupp.runtime.core.coreintegers.integralFloat", \
             (uint64_t fbits), \
             (fbits)) \
        CALL(bool, coreintegers_isInteger, "nupp.runtime.core.coreintegers.isInteger", \
             (uint64_t value), \
             (value)) \
        CALL(uint64_t, frameaccess_active, "nupp.runtime.core.frameaccess.active", \
             (void *state), \
             (state)) \
        CALL(uint64_t, frameaccess_floats, "nupp.runtime.core.frameaccess.floats", \
             (void *state, void *frame), \
             (state, frame)) \
        CALL(uint64_t, frameaccess_integers, "nupp.runtime.core.frameaccess.integers", \
             (void *state, void *frame), \
             (state, frame)) \
        CALL(uint64_t, frameaccess_pc, "nupp.runtime.core.frameaccess.pc", \
             (void *state, void *frame), \
             (state, frame)) \
        CALL(void, frameaccess_refresh, "nupp.runtime.core.frameaccess.refresh", \
             (void *state, void *frame, void *ctx), \
             (state, frame, ctx)) \
        CALL(uint64_t, frameaccess_values, "nupp.runtime.core.frameaccess.values", \
             (void *state, void *frame), \
             (state, frame)) \
        CALL(bool, frames_istyped, "nupp.runtime.core.frames.istyped", \
             (void *frame), \
             (frame)) \
        CALL(uint64_t, frames_publish, "nupp.runtime.core.frames.publish", \
             (void *state, void *caller, void *child, uint64_t resumed), \
             (state, caller, child, resumed)) \
        CALL(uint64_t, frames_returnTyped, "nupp.runtime.core.frames.returnTyped", \
             (void *state, void *callee, uint64_t value, uint64_t integer, uint64_t number, uint64_t vector), \
             (state, callee, value, integer, number, vector)) \
        CALL(uint64_t, frames_returnValues, "nupp.runtime.core.frames.returnValues", \
             (void *state, void *callee, void *source, uint64_t count), \
             (state, callee, source, count)) \
        CALL(uint64_t, guestfinalizers_quiet, "nupp.runtime.core.guestfinalizers.quiet", \
             (void *ctx), \
             (ctx)) \
        CALL(void, guesterrors_fault, "nupp.runtime.core.guesterrors.fault", \
             (void *ctx, uint64_t kind, uint64_t culprit, uint64_t other), \
             (ctx, kind, culprit, other)) \
        CALL(uint64_t, guestarith_equal, "nupp.runtime.core.guestarith.equal", \
             (uint64_t left, uint64_t right), \
             (left, right)) \
        CALL(uint64_t, guestindex_direct, "nupp.runtime.core.guestindex.direct", \
             (void *ctx, void *pc, uint64_t subject, uint64_t key, void *scope), \
             (ctx, pc, subject, key, scope)) \
        CALL(uint64_t, guestindex_equal, "nupp.runtime.core.guestindex.equal", \
             (void *ctx, void *frame, void *pc, uint64_t left, uint64_t right, uint64_t into, void *scope), \
             (ctx, frame, pc, left, right, into, scope)) \
        CALL(uint64_t, guestindex_read, "nupp.runtime.core.guestindex.read", \
             (void *ctx, void *frame, void *pc, uint64_t subject, uint64_t key, uint64_t into, void *scope), \
             (ctx, frame, pc, subject, key, into, scope)) \
        CALL(uint64_t, guestindex_write, "nupp.runtime.core.guestindex.write", \
             (void *ctx, void *frame, void *pc, uint64_t subject, uint64_t key, uint64_t value, void *scope), \
             (ctx, frame, pc, subject, key, value, scope)) \
        CALL(uint64_t, guestops_assume, "nupp.runtime.core.guestops.assume", \
             (void *ctx, void *frame, void *pc, uint64_t value, void *scope), \
             (ctx, frame, pc, value, scope)) \
        CALL(uint64_t, guestindex_count, "nupp.runtime.core.guestindex.count", \
             (uint64_t subject), \
             (subject)) \
        CALL(bool, guestindex_storeWord, "nupp.runtime.core.guestindex.storeWord", \
             (void *ctx, uint64_t subject, uint64_t kind, uint64_t index, uint64_t bits), \
             (ctx, subject, kind, index, bits)) \
        CALL(uint64_t, guestindex_fieldAddress, "nupp.runtime.core.guestindex.fieldAddress", \
             (uint64_t subject, uint64_t index, uint64_t place), \
             (subject, index, place)) \
        CALL(uint64_t, guestindex_fieldBits, "nupp.runtime.core.guestindex.fieldBits", \
             (uint64_t kind, uint64_t address), \
             (kind, address)) \
        CALL(bool, guestindex_storeField, "nupp.runtime.core.guestindex.storeField", \
             (void *ctx, uint64_t subject, uint64_t index, uint64_t place, uint64_t bits), \
             (ctx, subject, index, place, bits)) \
        CALL(bool, guestindex_storeElement, "nupp.runtime.core.guestindex.storeElement", \
             (void *ctx, uint64_t subject, uint64_t index, uint64_t value, void *scope), \
             (ctx, subject, index, value, scope)) \
        CALL(uint64_t, guestops_callValue, "nupp.runtime.core.guestops.callValue", \
             (void *ctx, void *frame, void *pc, uint64_t base, uint64_t nargs, uint64_t wanted, uint64_t hint, \
              void *scope), \
             (ctx, frame, pc, base, nargs, wanted, hint, scope)) \
        CALL(uint64_t, guestops_capture, "nupp.runtime.core.guestops.capture", \
             (void *frame, uint64_t index), \
             (frame, index)) \
        CALL(uint64_t, guestops_captureOf, "nupp.runtime.core.guestops.captureOf", \
             (uint64_t closure, uint64_t index), \
             (closure, index)) \
        CALL(uint64_t, guestops_cellHeader, "nupp.runtime.core.guestops.cellHeader", \
             (uint64_t value), \
             (value)) \
        CALL(uint64_t, guestops_charge, "nupp.runtime.core.guestops.charge", \
             (void *ctx, void *frame, void *pc, void *scope), \
             (ctx, frame, pc, scope)) \
        CALL(void, guestops_checkpoint, "nupp.runtime.core.guestops.checkpoint", \
             (void *ctx, void *frame, void *pc), \
             (ctx, frame, pc)) \
        CALL(void, guestops_fail, "nupp.runtime.core.guestops.fail", \
             (void *ctx, void *frame, void *pc, uint64_t status, void *scope), \
             (ctx, frame, pc, status, scope)) \
        CALL(void, guestops_failure, "nupp.runtime.core.guestops.failure", \
             (void *ctx, uint64_t status), \
             (ctx, status)) \
        CALL(uint64_t, guestops_inlines, "nupp.runtime.core.guestops.inlines", \
             (void *ctx, uint64_t callee, uint64_t target, uint64_t body, uint64_t count, uint64_t bytes), \
             (ctx, callee, target, body, count, bytes)) \
        CALL(uint64_t, guestops_pooledString, "nupp.runtime.core.guestops.pooledString", \
             (void *ctx, void *frame, uint64_t index, void *scope), \
             (ctx, frame, index, scope)) \
        CALL(uint64_t, guestops_prepareTyped, "nupp.runtime.core.guestops.prepareTyped", \
             (void *ctx, void *frame, void *pc, uint64_t callee, uint64_t target, void *scope), \
             (ctx, frame, pc, callee, target, scope)) \
        CALL(uint64_t, guestops_resume, "nupp.runtime.core.guestops.resume", \
             (void *ctx, void *frame, void *pc), \
             (ctx, frame, pc)) \
        CALL(uint64_t, guestops_state, "nupp.runtime.core.guestops.state", \
             (void *ctx), \
             (ctx)) \
        CALL(void, guestops_typedRefused, "nupp.runtime.core.guestops.typedRefused", \
             (void *ctx, void *frame, void *pc, uint64_t callee, void *scope), \
             (ctx, frame, pc, callee, scope)) \
        CALL(uint64_t, guestscope_integer, "nupp.runtime.core.guestscope.integer", \
             (void *ctx, uint64_t bits, void *scope), \
             (ctx, bits, scope)) \
        CALL(uint64_t, guestscope_packValues, "nupp.runtime.core.guestscope.packValues", \
             (void *ctx, void *source, uint64_t count, uint64_t extra, void *scope), \
             (ctx, source, count, extra, scope)) \
        CALL(void, guestscope_raise, "nupp.runtime.core.guestscope.raise", \
             (void *ctx, uint64_t value, uint64_t level), \
             (ctx, value, level)) \
        CALL(void, guestscope_store, "nupp.runtime.core.guestscope.store", \
             (void *ctx, uint64_t header, uint64_t index, uint64_t value, void *scope), \
             (ctx, header, index, value, scope)) \
        CALL(uint64_t, threads_park, "nupp.runtime.core.threads.park", \
             (void *ctx, void *frame, void *pc, uint64_t slot, void *scope), \
             (ctx, frame, pc, slot, scope)) \
        CALL(uint64_t, threads_yieldValue, "nupp.runtime.core.threads.yieldValue", \
             (void *ctx, void *frame, void *pc, uint64_t slot, uint64_t value, void *scope), \
             (ctx, frame, pc, slot, value, scope)) \
        CALL(uint64_t, typedstorage_closeRegion, "nupp.runtime.core.typedstorage.closeRegion", \
             (void *ctx, uint64_t start), \
             (ctx, start)) \
        CALL(uint64_t, typedstorage_collectedObject, "nupp.runtime.core.typedstorage.collectedObject", \
             (void *ctx, uint64_t refs, uint64_t raws, void *scope), \
             (ctx, refs, raws, scope)) \
        CALL(uint64_t, typedstorage_frameObject, "nupp.runtime.core.typedstorage.frameObject", \
             (void *ctx, uint64_t refs, uint64_t raws, void *scope), \
             (ctx, refs, raws, scope)) \
        CALL(uint64_t, framedtables_frameTable, "nupp.runtime.core.framedtables.frameTable", \
             (void *ctx, uint64_t form, uint64_t sequence, uint64_t entries, void *scope), \
             (ctx, form, sequence, entries, scope)) \
        CALL(void, typedstorage_markStored, "nupp.runtime.core.typedstorage.markStored", \
             (uint64_t object), \
             (object)) \
        CALL(uint64_t, typedstorage_objectFor, "nupp.runtime.core.typedstorage.objectFor", \
             (void *ctx, uint64_t destination, uint64_t refs, uint64_t raws, void *scope), \
             (ctx, destination, refs, raws, scope)) \
        CALL(uint64_t, typedstorage_laterObject, "nupp.runtime.core.typedstorage.laterObject", \
             (void *ctx, uint64_t refs, uint64_t raws, void *scope), \
             (ctx, refs, raws, scope)) \
        CALL(void, typedstorage_pay, "nupp.runtime.core.typedstorage.pay", \
             (void *ctx, void *scope), \
             (ctx, scope)) \
        CALL(uint64_t, typedstorage_heldObject, "nupp.runtime.core.typedstorage.heldObject", \
             (uint64_t named, uint64_t refs, uint64_t raws, void *scope), \
             (named, refs, raws, scope)) \
        CALL(uint64_t, typedstorage_framedClosure, "nupp.runtime.core.typedstorage.framedClosure", \
             (void *ctx, uint64_t base, uint64_t count, uint64_t region, uint64_t target, void *scope), \
             (ctx, base, count, region, target, scope)) \
        CALL(uint64_t, typedstorage_framedCell, "nupp.runtime.core.typedstorage.framedCell", \
             (void *ctx, uint64_t value, uint64_t region, void *scope), \
             (ctx, value, region, scope)) \
        CALL(uint64_t, typedstorage_openRegion, "nupp.runtime.core.typedstorage.openRegion", \
             (void *ctx), \
             (ctx)) \
        CALL(uint64_t, typedstorage_ownedObject, "nupp.runtime.core.typedstorage.ownedObject", \
             (void *ctx, uint64_t raws), \
             (ctx, raws)) \
        CALL(uint64_t, typedstorage_regionObject, "nupp.runtime.core.typedstorage.regionObject", \
             (void *ctx, uint64_t refs, uint64_t raws, void *scope), \
             (ctx, refs, raws, scope)) \
        CALL(uint64_t, framedtables_regionTable, "nupp.runtime.core.framedtables.regionTable", \
             (void *ctx, uint64_t form, uint64_t sequence, uint64_t entries, void *scope), \
             (ctx, form, sequence, entries, scope)) \
        CALL(void, typedstorage_releaseOwned, "nupp.runtime.core.typedstorage.releaseOwned", \
             (void *ctx, uint64_t object, void *scope), \
             (ctx, object, scope)) \
        CALL(uint64_t, typedstorage_resultObject, "nupp.runtime.core.typedstorage.resultObject", \
             (void *ctx, uint64_t refs, uint64_t raws, void *scope), \
             (ctx, refs, raws, scope)) \
        CALL(void, typedstorage_storeReference, "nupp.runtime.core.typedstorage.storeReference", \
             (void *ctx, uint64_t object, uint64_t word, uint64_t value, void *scope), \
             (ctx, object, word, value, scope)) \
        CALL(uint64_t, step_boxedType, "nupp.runtime.typed.step.boxedType", \
             (uint64_t value), \
             (value)) \
        CALL(uint64_t, guestforeign_staged, "nupp.runtime.core.guestforeign.staged", \
             (void *ctx, void *frame, void *pc, uint64_t index, uint64_t base, uint64_t count, void *scope), \
             (ctx, frame, pc, index, base, count, scope))

/* The functions written in C (stitchhandlers.c) that a stencil calls, each
 * named `nupp.stitch`. */
#define STITCH_CALLS(CALL) \
        CALL(const struct stitchedmove *, nuppstitchstep, "nupp.stitch.step", \
             (void *ctx, void *at, void *pc), \
             (ctx, at, pc)) \
        CALL(const struct stitchedmove *, nuppstitchgetkey, "nupp.stitch.getkey", \
             (void *ctx, void *at, void *pc), \
             (ctx, at, pc)) \
        CALL(const struct stitchedmove *, nuppstitchsetkey, "nupp.stitch.setkey", \
             (void *ctx, void *at, void *pc), \
             (ctx, at, pc)) \
        CALL(const struct stitchedmove *, nuppstitchgetidx, "nupp.stitch.getidx", \
             (void *ctx, void *at, void *pc), \
             (ctx, at, pc)) \
        CALL(const struct stitchedmove *, nuppstitchsetidx, "nupp.stitch.setidx", \
             (void *ctx, void *at, void *pc), \
             (ctx, at, pc)) \
        CALL(const struct stitchedmove *, nuppstitcheq, "nupp.stitch.eq", \
             (void *ctx, void *at, void *pc), \
             (ctx, at, pc)) \
        CALL(const struct stitchedmove *, nuppstitchconstant, "nupp.stitch.constant", \
             (void *ctx, void *at, void *pc), \
             (ctx, at, pc)) \
        CALL(const struct stitchedmove *, nuppstitchlibrary, "nupp.stitch.library", \
             (void *ctx, void *at, void *pc), \
             (ctx, at, pc)) \
        CALL(const struct stitchedmove *, nuppstitchonward, "nupp.stitch.onward", \
             (void *ctx, void *at, void *pc, const void *from), \
             (ctx, at, pc, from))

#define STENCIL_CALLS(CALL) \
        RUNTIME_CALLS(CALL) \
        STITCH_CALLS(CALL)

/* clang-format on */

#ifdef NUPP_CORE_OWNED_RUNTIME

#include "ownedcall.h"

#define DEFINE(result, name, symbol, parameters, arguments)                    \
  OWNED_CALL(result, name, parameters, arguments)

RUNTIME_CALLS(DEFINE)

#else

#define DECLARE(result, name, symbol, parameters, arguments)                   \
  extern result name parameters;

STENCIL_CALLS(DECLARE)

#endif

#if defined(_WIN32) && defined(__x86_64__)

/* The runtime takes its arguments as Win64 functions do, so a stencil's call
 * goes to one that takes them as System V functions do. */
#define FROM_STENCIL(name) from##name
#define PASS(result, name, symbol, parameters, arguments)                      \
  static __attribute__((sysv_abi)) result FROM_STENCIL(name) parameters {      \
    return name arguments;                                                     \
  }

STENCIL_CALLS(PASS)

#else
#define FROM_STENCIL(name) name
#endif

/* The offsets that leaving stitched code stores at, and going on loads from. */
_Static_assert(offsetof(struct stitchedexit, pc) == 0, "pc");
_Static_assert(offsetof(struct stitchedexit, frame) == 8, "frame");
_Static_assert(offsetof(struct stitchedexit, regs) == 16, "regs");
_Static_assert(offsetof(struct stitchedexit, ints) == 24, "ints");
_Static_assert(offsetof(struct stitchedexit, floats) == 32, "floats");
_Static_assert(offsetof(struct stitchedexit, failed) == 40, "failed");
_Static_assert(offsetof(struct stitchedmove, to) == 0, "to");
_Static_assert(offsetof(struct stitchedmove, code) == 48, "code");

/* Entering and leaving are written with the registers of the stencils'
 * convention (nupp.core.stencils.convention) and not in C, whose compilers do
 * not agree on what preserve_none is. They take what nuppstitchedenter is
 * declared with. A stencil that jumps leaves the stack as
 * it found it, so where the code leaves, `left` is where entering put it. */
#define TEXT(symbol) #symbol
#define PREFIXED(prefix, name) TEXT(prefix) #name
#define SYMBOL(prefix, name) PREFIXED(prefix, name)
#define LABEL(name) SYMBOL(__USER_LABEL_PREFIX__, name)
#define ENTRY(name)                                                            \
  ".text\n\t.p2align 4\n\t.globl " LABEL(name) "\n" LABEL(name) ":\n\t"

/* Goes on where a `struct stitchedmove` says, which a stencil has in its first
 * cache register. */
extern void nuppstitchedgo (void);

#if defined(__x86_64__)

#ifdef _WIN32

__asm__(ENTRY(nuppstitchedenter) "pushq %rbp\n\t"
                                 "pushq %rbx\n\t"
                                 "pushq %r12\n\t"
                                 "pushq %r13\n\t"
                                 "pushq %r14\n\t"
                                 "pushq %r15\n\t"
                                 "movq 88(%rsp), %rax\n\t"
                                 "pushq %rdi\n\t"
                                 "pushq %rsi\n\t"
                                 "subq $168, %rsp\n\t"
                                 "movaps %xmm6, 0(%rsp)\n\t"
                                 "movaps %xmm7, 16(%rsp)\n\t"
                                 "movaps %xmm8, 32(%rsp)\n\t"
                                 "movaps %xmm9, 48(%rsp)\n\t"
                                 "movaps %xmm10, 64(%rsp)\n\t"
                                 "movaps %xmm11, 80(%rsp)\n\t"
                                 "movaps %xmm12, 96(%rsp)\n\t"
                                 "movaps %xmm13, 112(%rsp)\n\t"
                                 "movaps %xmm14, 128(%rsp)\n\t"
                                 "movaps %xmm15, 144(%rsp)\n\t"
                                 "subq $8, %rsp\n\t"
                                 "pushq %rax\n\t"
                                 "movq $0, (%rax)\n\t"
                                 "movq %rdx, %r12\n\t"
                                 "movq %r8, %r13\n\t"
                                 "movq %r9, %r14\n\t"
                                 "callq *%rcx\n\t"
                                 "addq $16, %rsp\n\t"
                                 "movaps 0(%rsp), %xmm6\n\t"
                                 "movaps 16(%rsp), %xmm7\n\t"
                                 "movaps 32(%rsp), %xmm8\n\t"
                                 "movaps 48(%rsp), %xmm9\n\t"
                                 "movaps 64(%rsp), %xmm10\n\t"
                                 "movaps 80(%rsp), %xmm11\n\t"
                                 "movaps 96(%rsp), %xmm12\n\t"
                                 "movaps 112(%rsp), %xmm13\n\t"
                                 "movaps 128(%rsp), %xmm14\n\t"
                                 "movaps 144(%rsp), %xmm15\n\t"
                                 "addq $168, %rsp\n\t"
                                 "popq %rsi\n\t"
                                 "popq %rdi\n\t"
                                 "popq %r15\n\t"
                                 "popq %r14\n\t"
                                 "popq %r13\n\t"
                                 "popq %r12\n\t"
                                 "popq %rbx\n\t"
                                 "popq %rbp\n\t"
                                 "retq\n\t");

#else

__asm__(ENTRY(nuppstitchedenter) "pushq %rbp\n\t"
                                 "pushq %rbx\n\t"
                                 "pushq %r12\n\t"
                                 "pushq %r13\n\t"
                                 "pushq %r14\n\t"
                                 "pushq %r15\n\t"
                                 "pushq %r8\n\t"
                                 "movq $0, (%r8)\n\t"
                                 "movq %rsi, %r12\n\t"
                                 "movq %rdx, %r13\n\t"
                                 "movq %rcx, %r14\n\t"
                                 "callq *%rdi\n\t"
                                 "addq $8, %rsp\n\t"
                                 "popq %r15\n\t"
                                 "popq %r14\n\t"
                                 "popq %r13\n\t"
                                 "popq %r12\n\t"
                                 "popq %rbx\n\t"
                                 "popq %rbp\n\t"
                                 "retq\n\t");

#endif

__asm__(ENTRY(nuppstitchedleave) "movq 8(%rsp), %rax\n\t"
                                 "movq %r15, (%rax)\n\t"
                                 "movq %r12, 8(%rax)\n\t"
                                 "movq %r13, 16(%rax)\n\t"
                                 "movq %rdi, 24(%rax)\n\t"
                                 "movq %rsi, 32(%rax)\n\t"
                                 "retq\n\t");

__asm__(ENTRY(nuppstitchedgo) "movq 8(%r15), %r12\n\t"
                              "movq 16(%r15), %r13\n\t"
                              "movq 24(%r15), %rdi\n\t"
                              "movq 32(%r15), %rsi\n\t"
                              "movq 48(%r15), %rax\n\t"
                              "movq (%r15), %r15\n\t"
                              "jmpq *%rax\n\t");

#elif defined(__aarch64__)

__asm__(ENTRY(nuppstitchedenter) "stp x29, x30, [sp, #-176]!\n\t"
                                 "mov x29, sp\n\t"
                                 "stp x19, x20, [sp, #16]\n\t"
                                 "stp x21, x22, [sp, #32]\n\t"
                                 "stp x23, x24, [sp, #48]\n\t"
                                 "stp x25, x26, [sp, #64]\n\t"
                                 "stp x27, x28, [sp, #80]\n\t"
                                 "stp d8, d9, [sp, #96]\n\t"
                                 "stp d10, d11, [sp, #112]\n\t"
                                 "stp d12, d13, [sp, #128]\n\t"
                                 "stp d14, d15, [sp, #144]\n\t"
                                 "str x4, [sp, #160]\n\t"
                                 "str xzr, [x4]\n\t"
                                 "mov x20, x1\n\t"
                                 "mov x21, x2\n\t"
                                 "mov x22, x3\n\t"
                                 "blr x0\n\t"
                                 "ldp x19, x20, [sp, #16]\n\t"
                                 "ldp x21, x22, [sp, #32]\n\t"
                                 "ldp x23, x24, [sp, #48]\n\t"
                                 "ldp x25, x26, [sp, #64]\n\t"
                                 "ldp x27, x28, [sp, #80]\n\t"
                                 "ldp d8, d9, [sp, #96]\n\t"
                                 "ldp d10, d11, [sp, #112]\n\t"
                                 "ldp d12, d13, [sp, #128]\n\t"
                                 "ldp d14, d15, [sp, #144]\n\t"
                                 "ldp x29, x30, [sp], #176\n\t"
                                 "ret\n\t");

__asm__(ENTRY(nuppstitchedleave) "ldr x16, [sp, #160]\n\t"
                                 "str x23, [x16]\n\t"
                                 "stp x20, x21, [x16, #8]\n\t"
                                 "stp x24, x25, [x16, #24]\n\t"
                                 "ret\n\t");

__asm__(ENTRY(nuppstitchedgo) "ldp x20, x21, [x23, #8]\n\t"
                              "ldp x24, x25, [x23, #24]\n\t"
                              "ldr x16, [x23, #48]\n\t"
                              "ldr x23, [x23]\n\t"
                              "br x16\n\t");

#else
#error "stencils are built for x86-64 and arm64"
#endif

uint64_t nuppstencilcall (const char *name, size_t bytes) {
  static const struct {
    const char *name;
    void (*address)(void);
  } calls[] = {

#define ADDRESS(result, name, symbol, parameters, arguments)                   \
  {symbol, (void (*)(void))FROM_STENCIL(name)},
      STENCIL_CALLS(ADDRESS){"NUPP_HOLE_EXIT", nuppstitchedleave},
      {"nupp.stitch.go", nuppstitchedgo},
  };

  for (size_t at = 0; at < sizeof(calls) / sizeof(calls[0]); at++) {
    if (strlen(calls[at].name) == bytes &&
        !memcmp(calls[at].name, name, bytes)) {
      return (uint64_t)(uintptr_t)calls[at].address;
    }
  }

  return 0;
}
