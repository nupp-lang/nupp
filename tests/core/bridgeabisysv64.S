// Test-only System V x64 callee-saved register probe for the bridge guard.
.text
.p2align 4
.globl nuppabiprobe
.type nuppabiprobe, @function
nuppabiprobe:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    // Keep the result address across the call and align the stack for it.
    subq $8, %rsp
    movq %rcx, (%rsp)
    movq %rdi, %rax
    movq %rsi, %rdi
    movq %rdx, %rsi
    movq $611, %rbx
    movq $612, %rbp
    movq $613, %r12
    movq $614, %r13
    movq $615, %r14
    movq $616, %r15
    call *%rax
    movq (%rsp), %rcx
    movq %rax, (%rcx)
    xorl %edx, %edx

    .macro check reg, value, bit
    cmpq $\value, %\reg
    setne %al
    movzbl %al, %eax
    shll $\bit, %eax
    orl %eax, %edx
    .endm

    check rbx, 611, 0
    check rbp, 612, 1
    check r12, 613, 2
    check r13, 614, 3
    check r14, 615, 4
    check r15, 616, 5
    movq %rdx, 8(%rcx)
    addq $8, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
.size nuppabiprobe, .-nuppabiprobe

// Calibration deliberately violates rbx and r12.
.p2align 4
.globl nuppabiclobber
.type nuppabiclobber, @function
nuppabiclobber:
    xorl %ebx, %ebx
    xorl %r12d, %r12d
    movl $7, %eax
    ret
.size nuppabiclobber, .-nuppabiclobber

.section .note.GNU-stack,"",@progbits
