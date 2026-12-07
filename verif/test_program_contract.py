"""Check architectural termination, FENCE ordering and buffered drain on full cores."""

import argparse
from pathlib import Path
import re
import subprocess
import tempfile


HERE = Path(__file__).resolve().parent


def assemble(work, name, instructions):
    """Assemble RV32I at the reset PC and emit little-endian word hex."""
    asm = work / (name + ".s")
    asm.write_text(".section .text.init\n.globl _start\n_start:\n" + instructions + "\n")
    obj, elf, binary, image = (asm.with_suffix(s) for s in (".o", ".elf", ".bin", ".x"))
    subprocess.run(["riscv64-unknown-elf-as", "-march=rv32i", "-mabi=ilp32", "-o", obj, asm],
                   check=True)
    subprocess.run(["riscv64-unknown-elf-ld", "-m", "elf32lriscv", "--no-relax",
                    "-T", HERE / "paradoxtests/link.ld", "-o", elf, obj], check=True)
    subprocess.run(["riscv64-unknown-elf-objcopy", "-O", "binary", elf, binary], check=True)
    data = binary.read_bytes()
    assert len(data) % 4 == 0
    image.write_text("".join(f"{int.from_bytes(data[i:i+4], 'little'):08x}\n"
                             for i in range(0, len(data), 4)))
    return image


def run(binary, image, *flags, failure=None):
    result = subprocess.run([binary, "+MEM_PATH=" + str(image), *flags], text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
    if failure:
        ok = result.returncode != 0 and failure in result.stdout
    else:
        ok = result.returncode == 0 and "Test Passed" in result.stdout.splitlines()
    if not ok:
        raise RuntimeError(f"{image.name}: unexpected status {result.returncode}\n{result.stdout}")
    print(f"PASS {image.stem}" + (f" (rejected: {failure})" if failure else ""))
    return result.stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("top", type=Path)
    parser.add_argument("official", type=Path)
    parser.add_argument("--mutant", type=Path, help="top compiled with c_is_fence_i tied low")
    parser.add_argument("--no-sb", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as temp:
        work = Path(temp)

        # Nonzero x15 is irrelevant to an integer ABI return.
        run(args.top, assemble(work, "bad-return", "li a5,1\nli a0,0\nret"),
            failure="Program failed:")
        for framed in (False, True):
            save = "addi sp,sp,-16\nsw ra,12(sp)" if framed else "mv s0,ra"
            restore = "lw ra,12(sp)\naddi sp,sp,16" if framed else "mv ra,s0"
            run(args.top, assemble(work, f"helper-framed-{framed}",
                f"{save}\njal ra,helper\n{restore}\naddi a0,a0,1\nret\nhelper:\nli a0,0\nret"))

        for correct in (False, True):
            wrong, final = (3, 1) if correct else (1, 3)
            image = assemble(work, f"wrong-path-ecall-{correct}",
                f"li gp,{wrong}\nbeq zero,zero,correct\necall\ncorrect:\nli gp,{final}\necall")
            run(args.official, image, failure=None if correct else "gp = 0x00000003")

        # A younger signature write would fail the program and a younger store
        # would create an extra scoreboard word. The pending older write keeps
        # both suspects in the observation window even with slow data memory.
        for name, younger in (("younger-store", "sw ra,4(t0)"), ("younger-result", "li ra,0")):
            image = assemble(work, name, f"lui t0,0x1001\nli ra,1\nsw ra,0(t0)\necall\n{younger}")
            output = run(args.top, image)
            if "1 words stored, 0 wrong" not in output:
                raise RuntimeError(f"{name}: unexpected architectural stores\n{output}")
        long_image = assemble(work, "long-image", "j last\n.rept 1100\nnop\n.endr\nlast:\nli ra,1\necall")
        run(args.top, long_image)

    drain = run(args.top, HERE / "tests/sb-bmarks/sb-drain.x")
    count = int(re.search(r"Drain cycles\s*:\s*(\d+)", drain)[1])
    if (count > 0) != (not args.no_sb):
        raise RuntimeError(f"Unexpected post-retirement drain: {count} cycles")
    fence = HERE / "tests/fence-bmarks/fence-phases.x"
    output = run(args.top, fence, "+CHECK_FENCE_COVERAGE")
    print(next(line for line in output.splitlines() if line.startswith("FENCE coverage:")))
    if args.mutant:
        run(args.mutant, fence, failure="FENCE ordering violation")


if __name__ == "__main__":
    main()
