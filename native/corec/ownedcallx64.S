// Adapts System V and Win64 entries to the x86-64 runtime convention.
#include "runtime-layout.h"

    .text

// The owned convention uses the first arena word for its continuation.
// Stack arguments start at byte 16 in the arena, and %r14 holds imports.
    .macro frame
    movq %rsp, %r10
    pushq %rbx
    pushq %rbp
    pushq %r14
    pushq %r15
#ifdef _WIN32
    pushq %rdi
    pushq %rsi
    subq $168, %rsp
    movdqu %xmm6, 0(%rsp)
    movdqu %xmm7, 16(%rsp)
    movdqu %xmm8, 32(%rsp)
    movdqu %xmm9, 48(%rsp)
    movdqu %xmm10, 64(%rsp)
    movdqu %xmm11, 80(%rsp)
    movdqu %xmm12, 96(%rsp)
    movdqu %xmm13, 112(%rsp)
    movdqu %xmm14, 128(%rsp)
    movdqu %xmm15, 144(%rsp)
    movq 0(%rcx), %r14
    movq 8(%rcx), %r15
#else
    subq $8, %rsp
    movq 0(%rdi), %r14
    movq 8(%rdi), %r15
#endif
    leaq .Lreturn(%rip), %rax
    movq %rax, 0(%r15)
    .endm

    .macro wrap name, argc
    .p2align 4
    .globl nupp_x64_call_\name
nupp_x64_call_\name:
    frame
#ifdef _WIN32
    movq %rdx, %rdi
    .if \argc >= 2
    movq %r8, %rsi
    .endif
    .if \argc >= 3
    movq %r9, %rdx
    .endif
    .if \argc >= 4
    movq 40(%r10), %rcx
    .endif
    .if \argc >= 5
    movq 48(%r10), %r8
    .endif
    .if \argc >= 6
    movq 56(%r10), %r9
    .endif
    .if \argc >= 7
    movq 64(%r10), %rax
    movq %rax, 16(%r15)
    .endif
    .if \argc >= 8
    movq 72(%r10), %rax
    movq %rax, 24(%r15)
    .endif
#else
    movq %rsi, %rdi
    .if \argc >= 2
    movq %rdx, %rsi
    .endif
    .if \argc >= 3
    movq %rcx, %rdx
    .endif
    .if \argc >= 4
    movq %r8, %rcx
    .endif
    .if \argc >= 5
    movq %r9, %r8
    .endif
    .if \argc >= 6
    movq 8(%r10), %r9
    .endif
    .if \argc >= 7
    movq 16(%r10), %rax
    movq %rax, 16(%r15)
    .endif
    .if \argc >= 8
    movq 24(%r10), %rax
    movq %rax, 24(%r15)
    .endif
#endif
    jmp nupp_x64_\name
    .endm

    wrap guestcatalog_validate, 2
    wrap guestentry_storageBytes, 2
    wrap guestentry_start, 2
    wrap guestentry_complete, 3
    wrap guestops_allocationSite, 3
    wrap guestscope_prepareOwned, 2
    wrap guestscope_open, 8
    wrap guestscope_close, 2
    wrap guestscope_finish, 1
    wrap guestuncaught_recover, 2

    .p2align 4
    .globl nupp_x64_run
nupp_x64_run:
    frame
#ifdef _WIN32
    movq %rdx, %r11
    movq %r8, %rdi
    movq %r9, %rsi
    movq 40(%r10), %rdx
    movq 48(%r10), %rcx
    movq 56(%r10), %r8
    movq 64(%r10), %r9
#else
    movq %rsi, %r11
    movq %rdx, %rdi
    movq %rcx, %rsi
    movq %r8, %rdx
    movq %r9, %rcx
    movq 8(%r10), %r8
    movq 16(%r10), %r9
#endif
    jmp *%r11

.Lreturn:
#ifdef _WIN32
    movdqu 0(%rsp), %xmm6
    movdqu 16(%rsp), %xmm7
    movdqu 32(%rsp), %xmm8
    movdqu 48(%rsp), %xmm9
    movdqu 64(%rsp), %xmm10
    movdqu 80(%rsp), %xmm11
    movdqu 96(%rsp), %xmm12
    movdqu 112(%rsp), %xmm13
    movdqu 128(%rsp), %xmm14
    movdqu 144(%rsp), %xmm15
    addq $168, %rsp
    popq %rsi
    popq %rdi
#else
    addq $8, %rsp
#endif
    popq %r15
    popq %r14
    popq %rbp
    popq %rbx
    retq

// Keep the dispatch arguments while recording the allocation site. The
// tracing adapter resumes its caller's handler with the original arena.
    .p2align 4
    .globl nupp_x64_trace
nupp_x64_trace:
    subq $64, %rsp
    movq %rdi, 0(%rsp)
    movq %rsi, 8(%rsp)
    movq %rdx, 16(%rsp)
    movq %rcx, 24(%rsp)
    movq %r8, 32(%rsp)
    movq %r9, 40(%rsp)
    movq 0(%r15), %rax
    movq %rax, 48(%rsp)
    leaq .Ltrace_return(%rip), %rax
    movq %rax, 0(%r15)
    movq %rdi, %rdx
    movq %r8, %rdi
    movq %r9, %rsi
    jmp nupp_x64_guestops_allocationSite

.Ltrace_return:
    movq 48(%rsp), %rax
    movq %rax, 0(%r15)
    movq 0(%rsp), %rdi
    movq 8(%rsp), %rsi
    movq 16(%rsp), %rdx
    movq 24(%rsp), %rcx
    movq 32(%rsp), %r8
    movq 40(%rsp), %r9
    addq $64, %rsp
    movq CONTEXT_SERVICE_SCOPE(%r8), %r11
    movq FIELD_guestscope_Services_allocationDispatch(%r11), %r11
    movzbq 0(%rdi), %r10
    jmp *(%r11,%r10,8)

#ifdef __ELF__
    .section .note.GNU-stack,"",@progbits
#endif
