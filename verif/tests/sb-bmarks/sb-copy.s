# sb-copy: a copy loop, one lw and one sw per word. This is the memory-bound case
# where a store buffer (SB) helps least: every load still waits for memory, and the
# SB can only hide the store after it.
#
#   1) fill a 32-word source with 3i + 1
#   2) copy it word by word to a destination 256 bytes further on
#   3) check every destination word
#
# Pass: x1 = 1 at ecall. Fail: x1 = 0 (top_tb checks x1).

    .section .text.init
    .globl _start
_start:
    li   x1, 0                  # result stays 0 until every check passes
    lui  x10, 0x1001            # x10 = 0x01001000: source
    addi x11, x10, 256          # x11: destination
    li   x12, 32                # words to copy

    # 1) source[i] = 3i + 1
    li   x13, 0
    mv   x14, x10
fill:
    slli x15, x13, 1
    add  x15, x15, x13
    addi x15, x15, 1
    sw   x15, 0(x14)
    addi x14, x14, 4
    addi x13, x13, 1
    blt  x13, x12, fill

    # 2) destination[i] = source[i]
    li   x13, 0
    mv   x14, x10
    mv   x16, x11
copy:
    lw   x15, 0(x14)
    sw   x15, 0(x16)
    addi x14, x14, 4
    addi x16, x16, 4
    addi x13, x13, 1
    blt  x13, x12, copy

    # 3) every destination word is 3i + 1
    li   x13, 0
    mv   x16, x11
check:
    lw   x15, 0(x16)
    slli x17, x13, 1
    add  x17, x17, x13
    addi x17, x17, 1
    bne  x15, x17, fail
    addi x16, x16, 4
    addi x13, x13, 1
    blt  x13, x12, check

    li   x1, 1                  # every check passed
fail:
    ecall
    nop
    nop
    nop
    nop
