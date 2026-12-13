// Swap reads from the exception entry (src/runtime/pack.c restore): the
// entry saves no SIMD state, and the read goes through libnx (fsFileRead,
// memcpy), which may use the SIMD registers. So q0..q31, FPCR and FPSR are
// saved around o2n_swap_read_slot (src/runtime/swap.c) and put back.
//   w0 = slot, w1 = bytes; returns o2n_swap_read_slot's w0.

    .section .text.o2n_swap, "ax", %progbits

    .global o2n_swap_read_fp
    .type o2n_swap_read_fp, %function
    .balign 16
o2n_swap_read_fp:
    stp     x29, x30, [sp, #-16]!
    mov     x29, sp
    sub     sp, sp, #0x210
    stp     q0, q1, [sp, #0x000]
    stp     q2, q3, [sp, #0x020]
    stp     q4, q5, [sp, #0x040]
    stp     q6, q7, [sp, #0x060]
    stp     q8, q9, [sp, #0x080]
    stp     q10, q11, [sp, #0x0a0]
    stp     q12, q13, [sp, #0x0c0]
    stp     q14, q15, [sp, #0x0e0]
    stp     q16, q17, [sp, #0x100]
    stp     q18, q19, [sp, #0x120]
    stp     q20, q21, [sp, #0x140]
    stp     q22, q23, [sp, #0x160]
    stp     q24, q25, [sp, #0x180]
    stp     q26, q27, [sp, #0x1a0]
    stp     q28, q29, [sp, #0x1c0]
    stp     q30, q31, [sp, #0x1e0]
    mrs     x9, fpcr
    mrs     x10, fpsr
    add     x11, sp, #0x200
    stp     x9, x10, [x11]
    bl      o2n_swap_read_slot
    add     x11, sp, #0x200
    ldp     x9, x10, [x11]
    msr     fpcr, x9
    msr     fpsr, x10
    ldp     q0, q1, [sp, #0x000]
    ldp     q2, q3, [sp, #0x020]
    ldp     q4, q5, [sp, #0x040]
    ldp     q6, q7, [sp, #0x060]
    ldp     q8, q9, [sp, #0x080]
    ldp     q10, q11, [sp, #0x0a0]
    ldp     q12, q13, [sp, #0x0c0]
    ldp     q14, q15, [sp, #0x0e0]
    ldp     q16, q17, [sp, #0x100]
    ldp     q18, q19, [sp, #0x120]
    ldp     q20, q21, [sp, #0x140]
    ldp     q22, q23, [sp, #0x160]
    ldp     q24, q25, [sp, #0x180]
    ldp     q26, q27, [sp, #0x1a0]
    ldp     q28, q29, [sp, #0x1c0]
    ldp     q30, q31, [sp, #0x1e0]
    mov     sp, x29
    ldp     x29, x30, [sp], #16
    ret
    .size o2n_swap_read_fp, . - o2n_swap_read_fp
