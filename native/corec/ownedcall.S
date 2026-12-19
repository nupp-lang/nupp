// Adapts the platform ABI to the owned ARM64 calling convention.
#include "runtime-layout.h"

#ifdef __APPLE__
#define SYMBOL(name) _##name
#else
#define SYMBOL(name) name
#endif

    .text
    .p2align 2

// x0 names the entry's imports and spill arena. The internal call may
// clobber the platform's saved registers. The eighth integer argument,
// when present, follows the seven that the adapter receives in registers.
    .macro wrap wrapper, target, stacked=0
    .globl \wrapper
\wrapper:
#ifdef __APPLE__
    adrp x16, \target@PAGE
    add x16, x16, \target@PAGEOFF
#else
    adrp x16, \target
    add x16, x16, :lo12:\target
#endif
    .if \stacked
    ldr x8, [sp]
    .else
    mov x8, xzr
    .endif
    b .Lcall
    .endm

    wrap SYMBOL(nupp_arm_call_guestcatalog_validate), SYMBOL(nupp_arm_guestcatalog_validate)
    wrap SYMBOL(nupp_arm_call_guestentry_storageBytes), SYMBOL(nupp_arm_guestentry_storageBytes)
    wrap SYMBOL(nupp_arm_call_guestentry_start), SYMBOL(nupp_arm_guestentry_start)
    wrap SYMBOL(nupp_arm_call_guestentry_complete), SYMBOL(nupp_arm_guestentry_complete)
    wrap SYMBOL(nupp_arm_call_guestops_allocationSite), SYMBOL(nupp_arm_guestops_allocationSite)
    wrap SYMBOL(nupp_arm_call_guestscope_prepareOwned), SYMBOL(nupp_arm_guestscope_prepareOwned)
    wrap SYMBOL(nupp_arm_call_guestscope_open), SYMBOL(nupp_arm_guestscope_open), 1
    wrap SYMBOL(nupp_arm_call_guestscope_close), SYMBOL(nupp_arm_guestscope_close)
    wrap SYMBOL(nupp_arm_call_guestscope_finish), SYMBOL(nupp_arm_guestscope_finish)
    wrap SYMBOL(nupp_arm_call_guestuncaught_recover), SYMBOL(nupp_arm_guestuncaught_recover)

    .globl SYMBOL(nupp_arm_run)
SYMBOL(nupp_arm_run):
    mov x16, x1
    mov x1, x2
    mov x2, x3
    mov x3, x4
    mov x4, x5
    mov x5, x6
    mov x6, x7
    mov x7, xzr
    mov x8, xzr

.Lcall:
    stp x29, x30, [sp, #-160]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
    stp x27, x28, [sp, #80]
    stp d8, d9, [sp, #96]
    stp d10, d11, [sp, #112]
    stp d12, d13, [sp, #128]
    stp d14, d15, [sp, #144]
    ldp x22, x23, [x0]
    mov x0, x1
    mov x1, x2
    mov x2, x3
    mov x3, x4
    mov x4, x5
    mov x5, x6
    mov x6, x7
    mov x7, x8
    blr x16
    ldp d14, d15, [sp, #144]
    ldp d12, d13, [sp, #128]
    ldp d10, d11, [sp, #112]
    ldp d8, d9, [sp, #96]
    ldp x27, x28, [sp, #80]
    ldp x25, x26, [sp, #64]
    ldp x23, x24, [sp, #48]
    ldp x21, x22, [sp, #32]
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #160
    ret

// Tracing stays in the owned convention. Keep the handler's arguments
// across the diagnostics call and tail-transfer to the original handler.
    .globl SYMBOL(nupp_arm_trace)
SYMBOL(nupp_arm_trace):
    stp x0, x1, [sp, #-64]!
    stp x2, x3, [sp, #16]
    stp x4, x5, [sp, #32]
    str x30, [sp, #48]
    mov x2, x0
    mov x0, x4
    mov x1, x5
    bl SYMBOL(nupp_arm_guestops_allocationSite)
    ldr x30, [sp, #48]
    ldp x4, x5, [sp, #32]
    ldp x2, x3, [sp, #16]
    ldp x0, x1, [sp], #64
    ldr x16, [x4, #CONTEXT_SERVICE_SCOPE]
    ldr x16, [x16, #FIELD_guestscope_Services_allocationDispatch]
    ldrb w17, [x0]
    ldr x16, [x16, x17, lsl #3]
    br x16

#ifdef __ELF__
    .section .note.GNU-stack,"",@progbits
#endif
