
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
HERE = ROOT / "verif" / "paradoxtests"
TESTS = ROOT / "verif" / "tests" / "pipeline_tests"
OUT = HERE / "build"

NAMES = [
    "load_use",
    "raw_distance",
    "branch_delay",
    "jalr_flush",
    "x0_hazard",
]

LISTING_NAMES = [
    "5-stage-pipeline",
    "br-taken",
    "load-use-stall",
    "mx-bypass-rs1-alu",
    "mx-bypass-rs1-brcomp",
    "mx-bypass-rs2-alu",
    "mx-bypass-rs2-brcomp",
    "wd-stall",
    "wm-bypass-rs2-mem",
    "wx-bypass-rs1-alu",
    "wx-bypass-rs1-brcomp",
    "wx-bypass-rs2-alu",
    "wx-bypass-rs2-brcomp",
]

ALL_NAMES = NAMES + LISTING_NAMES


def command(args, log=None):
    result = subprocess.run(
        [str(arg) for arg in args],
        cwd=ROOT,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        timeout=300,
    )

    if log is not None:
        log.write_text(result.stdout)

    if result.returncode != 0:
        print(result.stdout)
        raise RuntimeError(f"Command failed: {args[0]}")

    return result.stdout


def build_images():
    """Assemble and convert the five Paradox test programs into memory images."""
    OUT.mkdir(parents=True, exist_ok=True)

    for name in NAMES:
        source = TESTS / f"{name}.s"
        obj = OUT / f"{name}.o"
        elf = OUT / f"{name}.elf"
        binary = OUT / f"{name}.bin"
        image = TESTS / f"{name}.x"

        if not source.exists():
            raise RuntimeError(f"Missing assembly source: {source}")

        command([
            "riscv64-unknown-elf-as",
            "-march=rv32i",
            "-mabi=ilp32",
            "-I",
            TESTS,
            "-o",
            obj,
            source,
        ])

        command([
            "riscv64-unknown-elf-ld",
            "-m",
            "elf32lriscv",
            "--no-relax",
            "-T",
            HERE / "link.ld",
            "-o",
            elf,
            obj,
        ])

        command([
            "riscv64-unknown-elf-objcopy",
            "-O",
            "binary",
            elf,
            binary,
        ])

        data = binary.read_bytes()

        # Pad the binary to a whole number of 32-bit words.
        data += bytes((-len(data)) % 4)

        if len(data) > 1024 * 1024:
            raise RuntimeError(f"{name}: program exceeds simulation RAM")

        words = [
            f"{int.from_bytes(data[i:i + 4], 'little'):08x}"
            for i in range(0, len(data), 4)
        ]

        image.write_text("\n".join(words) + "\n")
        print(f"Built {image}")


def run_tests():
    """Compile the testbench and run all Paradox and pipeline listing tests."""
    for name in ALL_NAMES:
        image = TESTS / f"{name}.x"

        if not image.exists():
            raise RuntimeError(
                f"Missing memory image: {image}. Run the build command first."
            )

    # The shared Makefile selects the listing checker and compiles once per suite.
    subprocess.run(["make", "-C", str(ROOT / "verif"), "run-all",
                    "TEST_DIR=pipeline_tests", *sys.argv[2:]], check=True)


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)

    try:
        if sys.argv[1:] == ["build"]:
            build_images()

        elif sys.argv[1:2] == ["run"]:
            run_tests()

        else:
            raise RuntimeError(
                "Usage: python3 verif/paradoxtests/run_tests.py build|run"
            )

    except (
        OSError,
        subprocess.SubprocessError,
        RuntimeError,
    ) as error:
        print(f"FAIL: {error}")
        sys.exit(1)
