
# RV32I FENCE ordering benchmark.
.option norvc
.option norelax
.section .text.init
.globl _start

_start:
    li   x1, 0
    lui  x10, 0x1001

    li   x5, 0x11223344
    sw   x5, 0(x10)

    li   x5, 0x55667788
    sw   x5, 4(x10)

    li   x5, 0x0badcafe
    sw   x5, 8(x10)

    fence rw, rw

    lw   x6, 0(x10)
    li   x7, 0x11223344
    bne  x6, x7, fail

    lw   x6, 4(x10)
    li   x7, 0x55667788
    bne  x6, x7, fail

    lw   x6, 8(x10)
    li   x7, 0x0badcafe
    bne  x6, x7, fail

    fence rw, rw

    li   x1, 1
    nop
    nop
    nop
    nop
    ecall
    nop
    nop
    nop
    nop

fail:
    li   x1, 0
    nop
    nop
    nop
    nop
    ecall
    nop
    nop
    nop
    nop
