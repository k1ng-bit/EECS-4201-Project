# sb-merge: stores to the same word close together. Our store buffer only merges a store
# into the youngest same word entry if that entry is not sent yet. Memory takes one request
# per cycle, so each store here is sent the cycle after it is allocated, before next store arrives --> no merges.
# 
#   1. four sb , one per byte of a word, then lw -> 4 entries; no single entry
#       covers the word, so lw waits for all 4 writes and then reads memory.
#
#   2. sh to each half of a word , then lw -> 2 entries, lw waits for both writes
#
#   3. sw, then sb over one of its bytes, lw -> 2 entries, 
#       youngest sb covers only one byte, so lw waits for the writes
#
#   4. one word stored 16 times in a loop -> 16 entries, no merge, final lw forwards
#       the last value 0x10 from youngest entry
#
#   5. after a delay, every word read back from memory with final value
#
#   Pass: x1 = 1 at ecall. Fail: x1 = 0 (top_tb checks x1).

    .section .text.init
    .globl _start
_start:
    li   x1, 0                  # result stays 0 until every check passes
    lui  x10, 0x1001            # x10 = 0x01001000: data area after the program

    # 1) four byte stores to one word, back to back
    li   x5, 0x11
    li   x6, 0x22
    li   x7, 0x33
    li   x8, 0x44
    sb   x5, 0(x10)
    sb   x6, 1(x10)
    sb   x7, 2(x10)
    sb   x8, 3(x10)
    lw   x9, 0(x10)
    li   x11, 0x44332211
    bne  x9, x11, fail

    # 2) two halfword stores to one word
    li   x5, 0xbeef
    li   x6, 0xdead
    sh   x5, 4(x10)
    sh   x6, 6(x10)
    lw   x9, 4(x10)
    li   x11, 0xdeadbeef
    bne  x9, x11, fail

    # 3) a word, then a byte inside it
    li   x5, 0x12345678
    li   x6, 0xab
    sw   x5, 8(x10)
    sb   x6, 9(x10)
    lw   x9, 8(x10)
    li   x11, 0x1234ab78
    bne  x9, x11, fail

    # 4) the same word stored 16 times
    li   x12, 16
    li   x13, 0
again:
    addi x13, x13, 1
    sw   x13, 12(x10)
    addi x12, x12, -1
    bnez x12, again
    lw   x9, 12(x10)
    li   x11, 16
    bne  x9, x11, fail

    # 5) after a delay the stores are in memory: read every word back
    li   x8, 200
delay:
    addi x8, x8, -1
    bnez x8, delay
    lw   x9, 0(x10)
    li   x11, 0x44332211
    bne  x9, x11, fail
    lw   x9, 4(x10)
    li   x11, 0xdeadbeef
    bne  x9, x11, fail
    lw   x9, 8(x10)
    li   x11, 0x1234ab78
    bne  x9, x11, fail
    lw   x9, 12(x10)
    li   x11, 16
    bne  x9, x11, fail

    li   x1, 1                  # every check passed
fail:
    ecall
    nop
    nop
    nop
    nop
