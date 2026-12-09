# The no-trap memory policy must be identical before and after FENCE, with
# and without the store buffer. ECALL reports success in x1.
    .section .text.init
    .globl _start
_start:
    li x1, 0
    # Test whether a store beyond RAM can be read before or after FENCE.
    li t0, 0x01100000          # first unmapped byte in the simulation
    li t1, 0x45
    sw t1, 0(t0)
    lw t2, 0(t0)
    bnez t2, fail
    fence rw, rw
    lw t2, 0(t0)
    bnez t2, fail
    li t0, 0x00fffffc          # last word below the memory base
    sw t1, 0(t0)
    lw t2, 0(t0)
    bnez t2, fail

    # Last mapped word and byte are legal, including forwarding from a word store.
    li t0, 0x010ffffc
    li t1, 0x87654321
    sw t1, 0(t0)
    lbu t2, 3(t0)
    li t3, 0x87
    bne t2, t3, fail

    # Misaligned halfwords and words have no access, even with a matching SB tag.
    li t3, -1
    sh t3, 1(t0)
    sw t3, 2(t0)
    lh t2, 1(t0)
    bnez t2, fail
    lw t2, 2(t0)
    bnez t2, fail
    lhu t2, 3(t0)
    bnez t2, fail

    # Reserved store/load width (funct3=3) must neither write nor clobber rd.
    .insn s 0x23, 3, t3, 0(t0)
    li t2, 73
    .insn i 0x03, 3, t2, t0, 0
    li t3, 73
    bne t2, t3, fail
    fence rw, rw
    lw t2, 0(t0)
    bne t2, t1, fail
    li x1, 1
fail:
    ecall
