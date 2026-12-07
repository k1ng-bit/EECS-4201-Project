#!/usr/bin/env bash
# Build a freestanding int main(void) for the default RV32I simulation map.
set -euo pipefail
if [[ $# != 2 ]]; then echo "Usage: $0 source.c output.x" >&2; exit 2; fi
src=$(realpath "$1")
out=$2
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
prefix=${CROSS_COMPILE:-riscv64-unknown-elf-}
cc=${RISCV_CC:-${prefix}gcc}
# Some course bundles include the definitions in each .c but omit this header.
printf 'int pass(void);\nint fail(void);\n' > "$tmp/pass_fail.h"
cat > "$tmp/start.S" <<'ASM'
.section .text.init,"ax"
.globl _start
_start:
    j main
ASM
cat > "$tmp/link.ld" <<'LD'
OUTPUT_ARCH(riscv)
ENTRY(_start)
MEMORY { ram (rwx) : ORIGIN = 0x01000000, LENGTH = 1M }
SECTIONS {
    .text : { KEEP(*(.text.init)) *(.text .text.*) } > ram
    .rodata : { *(.rodata .rodata.* .srodata*) } > ram
    .data : { *(.data .data.* .sdata*) } > ram
    .bss (NOLOAD) : { *(.bss .bss.* .sbss* COMMON) } > ram
}
LD
"$cc" -march=rv32i -mabi=ilp32 -O0 -ffreestanding -fno-pic -msmall-data-limit=0 \
    -mno-relax -nostdlib -nostartfiles -I"$tmp" -Wl,-T,"$tmp/link.ld",--no-relax \
    "$tmp/start.S" "$src" -lgcc -o "$tmp/program.elf"
"${prefix}objcopy" -O binary "$tmp/program.elf" "$tmp/program.bin"
python3 - "$tmp/program.bin" "$out" <<'PY'
from pathlib import Path
import sys

data = Path(sys.argv[1]).read_bytes()
if not 0 < len(data) <= 1024 * 1024:
    sys.exit("Program does not fit simulation RAM")
data += bytes(-len(data) % 4)
Path(sys.argv[2]).write_text("".join(
    f"{int.from_bytes(data[i:i+4], 'little'):08x}\n" for i in range(0, len(data), 4)))
PY
