// ownedcall.S: the crossings between C and the runtime Nupp's own backends
// built, whose convention is in src/nupp/compiler/backend/*/target.nupp. A call
// from C saves what the platform's convention preserves, since a function of
// the runtime keeps little of it.
#ifdef __APPLE__
#define SYMBOL(name) _##name
#else
#define SYMBOL(name) name
#endif

// The fields of struct runtimecall and struct handlerstate (ownedcall.h).
#define CALL_IMPORTS 0
#define CALL_SPILL 8
#define STATE_PC 0
#define STATE_INTS 16
#define STATE_CTX 32
#define STATE_HANDLER 48
#define STATE_RESULT 56
#define STATE_IMPORTS 64
#define STATE_SPILL 72
#define STATE_BYTES 80

    .text
    .p2align 4

#if defined(__aarch64__)

// x19 to x23 are pinned: x22 holds the imports and x23 the arena.

    .globl SYMBOL(nuppownedcall)
SYMBOL(nuppownedcall):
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
    ldp x22, x23, [x0, #CALL_IMPORTS]
    mov x16, x1
    mov x17, x2
    ldp x0, x1, [x17]
    ldp x2, x3, [x17, #16]
    ldp x4, x5, [x17, #32]
    ldp x6, x7, [x17, #48]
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

// A handler: notes the instruction, then goes on in the handler tracing
// replaced.
    .p2align 4
    .globl SYMBOL(nuppownedtrace)
SYMBOL(nuppownedtrace):
    stp x0, x1, [sp, #-64]!
    stp x2, x3, [sp, #16]
    stp x4, x5, [sp, #32]
    str x30, [sp, #48]
    mov x2, x0
    mov x0, x4
    mov x1, x5
    bl SYMBOL(nupp_owned_guestops_allocationSite)
    ldr x30, [sp, #48]
    ldp x4, x5, [sp, #32]
    ldp x2, x3, [sp, #16]
    ldp x0, x1, [sp], #64
#ifdef __APPLE__
    adrp x16, SYMBOL(nupp_owned_dispatch)@PAGE
    add x16, x16, SYMBOL(nupp_owned_dispatch)@PAGEOFF
#else
    adrp x16, SYMBOL(nupp_owned_dispatch)
    add x16, x16, :lo12:SYMBOL(nupp_owned_dispatch)
#endif
    ldrb w17, [x0]
    ldr x16, [x16, x17, lsl #3]
    br x16

// The handlers written in C. The arena past x23 is free, as it is for any
// handler, so what the C calls spills there.
    .macro site number
    .p2align 4
    .globl SYMBOL(nuppownedsite\number)
SYMBOL(nuppownedsite\number):
    mov x16, #\number
    b .Lsite
    .endm

    site 0
    site 1
    site 2
    site 3
    site 4
    site 5
    site 6

.Lsite:
    stp x29, x30, [sp, #-(STATE_BYTES + 16)]!
    mov x29, sp
    stp x0, x1, [sp, #16 + STATE_PC]
    stp x2, x3, [sp, #16 + STATE_INTS]
    stp x4, x5, [sp, #16 + STATE_CTX]
    stp xzr, xzr, [sp, #16 + STATE_HANDLER]
    stp x22, x23, [sp, #16 + STATE_IMPORTS]
    add x0, sp, #16
    mov x1, x16
    bl SYMBOL(nuppownedsite)
    ldp x16, x17, [sp, #16 + STATE_HANDLER]
    ldp x0, x1, [sp, #16 + STATE_PC]
    ldp x2, x3, [sp, #16 + STATE_INTS]
    ldp x4, x5, [sp, #16 + STATE_CTX]
    ldp x29, x30, [sp], #(STATE_BYTES + 16)
    cbz x16, .Lended
    br x16
.Lended:
    mov x0, x17
    ret

#elif defined(__x86_64__)

// r14 and r15 are pinned: r14 holds the imports and r15 the arena. A call is a
// jump, with where it returns in the arena's first word and the arguments the
// registers don't hold after its second.
#define ARENA_ARGUMENTS 16

#ifdef _WIN32
#define FIRST rcx
#define SECOND rdx
#define THIRD r8
// The home space a call to C leaves its callee.
#define HOME 32
#define VECTORS 160
#else
#define FIRST rdi
#define SECOND rsi
#define THIRD rdx
#define HOME 0
#define VECTORS 0
#endif

    .intel_syntax noprefix

    .globl SYMBOL(nuppownedcall)
SYMBOL(nuppownedcall):
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
#ifdef _WIN32
    push rdi
    push rsi
#endif
    sub rsp, VECTORS + 8
#ifdef _WIN32
    movaps [rsp], xmm6
    movaps [rsp + 16], xmm7
    movaps [rsp + 32], xmm8
    movaps [rsp + 48], xmm9
    movaps [rsp + 64], xmm10
    movaps [rsp + 80], xmm11
    movaps [rsp + 96], xmm12
    movaps [rsp + 112], xmm13
    movaps [rsp + 128], xmm14
    movaps [rsp + 144], xmm15
#endif
    mov r14, [FIRST + CALL_IMPORTS]
    mov r15, [FIRST + CALL_SPILL]
    mov r11, SECOND
    mov r10, THIRD
    lea rax, [rip + .Lreturned]
    mov [r15], rax
    mov rax, [r10 + 48]
    mov [r15 + ARENA_ARGUMENTS], rax
    mov rax, [r10 + 56]
    mov [r15 + ARENA_ARGUMENTS + 8], rax
    mov rdi, [r10]
    mov rsi, [r10 + 8]
    mov rdx, [r10 + 16]
    mov rcx, [r10 + 24]
    mov r8, [r10 + 32]
    mov r9, [r10 + 40]
    jmp r11
.Lreturned:
#ifdef _WIN32
    movaps xmm6, [rsp]
    movaps xmm7, [rsp + 16]
    movaps xmm8, [rsp + 32]
    movaps xmm9, [rsp + 48]
    movaps xmm10, [rsp + 64]
    movaps xmm11, [rsp + 80]
    movaps xmm12, [rsp + 96]
    movaps xmm13, [rsp + 112]
    movaps xmm14, [rsp + 128]
    movaps xmm15, [rsp + 144]
#endif
    add rsp, VECTORS + 8
#ifdef _WIN32
    pop rsi
    pop rdi
#endif
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

// A handler: notes the instruction, then goes on in the handler tracing
// replaced. Its arena frame holds the arguments past the two words a call uses.
#define TRACE_FRAME 64

    .p2align 4
    .globl SYMBOL(nuppownedtrace)
SYMBOL(nuppownedtrace):
    mov [r15 + 16], rdi
    mov [r15 + 24], rsi
    mov [r15 + 32], rdx
    mov [r15 + 40], rcx
    mov [r15 + 48], r8
    mov [r15 + 56], r9
    mov rdx, rdi
    mov rdi, r8
    mov rsi, r9
    lea rax, [rip + .Ltraced]
    mov [r15 + TRACE_FRAME], rax
    add r15, TRACE_FRAME
    jmp SYMBOL(nupp_owned_guestops_allocationSite)
.Ltraced:
    sub r15, TRACE_FRAME
    mov rdi, [r15 + 16]
    mov rsi, [r15 + 24]
    mov rdx, [r15 + 32]
    mov rcx, [r15 + 40]
    mov r8, [r15 + 48]
    mov r9, [r15 + 56]
    lea r10, [rip + SYMBOL(nupp_owned_dispatch)]
    movzx r11d, byte ptr [rdi]
    jmp qword ptr [r10 + r11 * 8]

// The handlers written in C. A handler's first two arena words are its caller's,
// so what the C calls spills past them.
    .macro site number
    .p2align 4
    .globl SYMBOL(nuppownedsite\number)
SYMBOL(nuppownedsite\number):
    mov eax, \number
    jmp .Lsite
    .endm

    site 0
    site 1
    site 2
    site 3
    site 4
    site 5
    site 6

.Lsite:
    sub rsp, STATE_BYTES + HOME
    mov [rsp + HOME + STATE_PC], rdi
    mov [rsp + HOME + STATE_PC + 8], rsi
    mov [rsp + HOME + STATE_INTS], rdx
    mov [rsp + HOME + STATE_INTS + 8], rcx
    mov [rsp + HOME + STATE_CTX], r8
    mov [rsp + HOME + STATE_CTX + 8], r9
    mov qword ptr [rsp + HOME + STATE_HANDLER], 0
    mov qword ptr [rsp + HOME + STATE_RESULT], 0
    mov [rsp + HOME + STATE_IMPORTS], r14
    lea rcx, [r15 + ARENA_ARGUMENTS]
    mov [rsp + HOME + STATE_SPILL], rcx
    lea FIRST, [rsp + HOME]
    mov SECOND, rax
    call SYMBOL(nuppownedsite)
    mov r11, [rsp + HOME + STATE_HANDLER]
    mov rax, [rsp + HOME + STATE_RESULT]
    mov rdi, [rsp + HOME + STATE_PC]
    mov rsi, [rsp + HOME + STATE_PC + 8]
    mov rdx, [rsp + HOME + STATE_INTS]
    mov rcx, [rsp + HOME + STATE_INTS + 8]
    mov r8, [rsp + HOME + STATE_CTX]
    mov r9, [rsp + HOME + STATE_CTX + 8]
    add rsp, STATE_BYTES + HOME
    test r11, r11
    je .Lended
    jmp r11
.Lended:
    jmp qword ptr [r15]

    .att_syntax prefix

#else
#error "the owned runtime is built for x86-64 and arm64"
#endif

#ifdef __ELF__
    .section .note.GNU-stack,"",@progbits
#endif
