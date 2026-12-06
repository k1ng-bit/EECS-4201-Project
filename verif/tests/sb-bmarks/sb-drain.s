# The store must reach RAM after the final ECALL retires.
.option norvc
.option norelax
.section .text.init
.globl _start
_start:
    lui t0, 0x1001
    li  ra, 1
    sw  ra, 0(t0)
    ecall
