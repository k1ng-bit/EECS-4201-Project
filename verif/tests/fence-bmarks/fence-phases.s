# The store consuming a fresh t1 stalls in decode. The next FENCE can
# follow it without an intervening fetch bubble, exercising the D/X-only case.
.option norvc
.option norelax
.section .text.init
.globl _start
_start:
    lui   t0, 0x1001
    li    t1, 9
    sw    t1, 0(t0)
    fence rw, rw
    fence rw, rw
    lw    t2, 0(t0)
    bne   t2, t1, fail

    # A second pair exercises redirect over a younger wrong-path FENCE
    # with a store outstanding and a RAW stall on the branch condition.
    sw    t1, 4(t0)
    li    t3, 1
    bne   t3, zero, continue
    fence rw, rw
    j     fail
continue:
    fence rw, rw
    lw    t2, 4(t0)
    bne   t2, t1, fail
    li    ra, 1
    ecall
fail:
    li    ra, 0
    ecall
