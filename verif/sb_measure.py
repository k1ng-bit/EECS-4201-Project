"""Measure one configuration against repository benchmarks or supplied word images."""

import argparse
import csv
import hashlib
import os
from pathlib import Path
import re
import subprocess
import sys

VERIF = Path(__file__).resolve().parent
METRICS = ("Total Cycles", "Instructions", "Final CPI", "Drain cycles", "Store stalls",
           "Store-only stalls", "Load stalls", "Memory writes")
BUFFER_METRICS = ("SB full stalls", "SB partial stalls", "SB forwards", "SB merges",
                  "SB stores sent", "SB peak count")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("base", "sb"))
    parser.add_argument("fetch", type=int)
    parser.add_argument("data", type=int)
    parser.add_argument("depth", type=int, choices=(2, 4, 8, 16))
    parser.add_argument("images", nargs="+", help="suite/name or a path to a .x file")
    parser.add_argument("--merge", type=int, choices=(0, 1), default=1)
    args = parser.parse_args()
    if min(args.fetch, args.data) < 1:
        parser.error("latencies must be positive")
    paths = []
    for image in args.images:
        path = Path(image) if image.endswith(".x") else VERIF / "tests" / (image + ".x")
        if not path.is_file() or not path.stat().st_size:
            parser.error(f"missing or empty image: {path}")
        words = path.read_text().split()
        if len(words) > 262144 or not all(re.fullmatch(r"[0-9a-fA-F]{8}", word) for word in words):
            parser.error(f"expected up to 262144 eight-digit RV32I words: {path}")
        digest = hashlib.sha256(b"".join(int(word, 16).to_bytes(4, "little") for word in words))
        paths.append((path.resolve(), digest.hexdigest()))

    defines = [f"FETCH_LAT={args.fetch}", f"DATA_LAT={args.data}",
               f"SB_DEPTH_OVERRIDE={args.depth}", f"SB_MERGE_EN={args.merge}"]
    if args.mode == "base":
        defines.append("NO_STORE_BUFFER")
    extra = os.environ.get("EXTRA", "")
    # An old published command passed this option through EXTRA.
    if "-DSB_MERGE_EN=" in extra:
        parser.error("pass --merge 0 or --merge 1 to record the configuration")
    key = "-".join(defines) + hashlib.sha256(extra.encode()).hexdigest()[:8]
    obj = Path(os.environ.get("OBJ_ROOT", VERIF / "obj_dir")).resolve() / "measure" / key
    subprocess.run(["make", "--no-print-directory", "-C", str(VERIF), "compile-tb",
                    "TEST_DIR=sb-bmarks", f"OBJ_DIR={obj}", "TIMEOUT=20000000", "TRACE=0",
                    "DEFINES=" + " ".join(defines), f"EXTRA_FLAGS={extra}"],
                   stdout=sys.stderr, check=True)
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(["mode", "fetch", "data", "depth", "merge", "program", "word_sha256",
                     "completion", "result", *METRICS, *BUFFER_METRICS, "memory check"])
    required = METRICS + (BUFFER_METRICS if args.mode == "sb" else ())
    for path, digest in paths:
        result = subprocess.run([str(obj / "Vtop_tb"), f"+MEM_PATH={path}"],
                                capture_output=True, text=True)
        fields = dict(line.strip().split(":", 1) for line in result.stdout.splitlines() if ":" in line)
        fields = {key.strip(): value.strip() for key, value in fields.items()}
        valid = ("Test Passed" in result.stdout.splitlines()
                 and fields.get("Completion") in ("RET/a0", "ECALL/x1")
                 and re.fullmatch(r"\d+ words stored, 0 wrong", fields.get("Memory check", ""))
                 and all(re.fullmatch(r"\d+(?:\.\d+)?", fields.get(key, "")) for key in required))
        if result.returncode or not valid:
            sys.exit(f"{path.name}: benchmark or measurement failed\n{result.stdout}{result.stderr}")
        writer.writerow([args.mode, args.fetch, args.data, args.depth,
                         args.merge if args.mode == "sb" else "", path.stem,
                         digest, fields["Completion"],
                         "PASS", *(fields[key] for key in METRICS),
                         *(fields.get(key, "") for key in BUFFER_METRICS), fields["Memory check"]])


if __name__ == "__main__":
    main()
