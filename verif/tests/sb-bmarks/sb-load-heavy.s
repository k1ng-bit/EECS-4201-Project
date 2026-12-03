# sb-load-heavy: mostly loads, few stores. The array is written once and then
# summed four times, so most cycles are loads waiting for memory, which a store
# buffer (SB) cannot hide. It shows the limit of the SB (Amdahl's law).
#
#   1) a[i] = i for 32 words
#   2) sum the array four times
#   3) the total is 4 * (0 + 1 + ... + 31) = 1984
#
# Pass: x1 = 1 at ecall. Fail: x1 = 0 (top_tb checks x1).

    .section .text.init
    .globl _start
_start:
    li   x1, 0                  # result stays 0 until every check passes
    lui  x10, 0x1001            # x10 = 0x01001000: the array
    li   x12, 32                # words

    # 1) a[i] = i
    li   x13, 0
    mv   x14, x10
fill:
    sw   x13, 0(x14)
    addi x14, x14, 4
    addi x13, x13, 1
    blt  x13, x12, fill

    # 2) sum the array four times
    li   x20, 4                 # rounds left
    li   x22, 0                 # running total
round:
    li   x13, 0
    mv   x14, x10
sum:
    lw   x15, 0(x14)
    add  x22, x22, x15
    addi x14, x14, 4
    addi x13, x13, 1
    blt  x13, x12, sum
    addi x20, x20, -1
    bnez x20, round

    # 3) check the total
    li   x17, 1984
    bne  x22, x17, fail

    li   x1, 1                  # every check passed
fail:
    ecall
    nop
    nop
    nop
    nop
