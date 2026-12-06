
#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

LINK=../../paradoxtests/link.ld
for NAME in fence-order fence-phases; do
    riscv64-unknown-elf-as \
        -march=rv32i \
        -mabi=ilp32 \
        -o "$NAME.o" "$NAME.s"

    riscv64-unknown-elf-ld \
        -m elf32lriscv \
        --no-relax \
        -T "$LINK" \
        -o "$NAME.elf" "$NAME.o"

    riscv64-unknown-elf-objcopy \
        -O binary "$NAME.elf" "$NAME.bin"

    od -An -v -tx4 -w4 "$NAME.bin" |
        tr -d ' ' > "$NAME.x"

    riscv64-unknown-elf-objdump \
        -d "$NAME.elf" |
        sed -n '/<_start>:/,$p' > "$NAME.d"

    rm -f "$NAME.o" "$NAME.elf" "$NAME.bin"

    echo "Built $NAME.x"
done
