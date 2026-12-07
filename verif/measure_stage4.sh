#!/usr/bin/env bash
# Reproduce the report matrix including the ten external competition word images.
set -euo pipefail
if [[ $# != 1 ]]; then echo "Usage: $0 competition_image_directory" >&2; exit 2; fi
competition=$(realpath "$1")
cd "$(dirname "$0")"
burst=(tests/sb-bmarks/sb-burst-compute-b*.x)
common=(tests/sample-bmarks/*.x tests/sb-bmarks/*.x tests/fence-bmarks/*.x)
for name in BubbleSort CheckVowel fact-short Fibonacci gcd SimpleAdd SimpleIf SumArray Swap SwapShift; do
    common+=("$competition/$name.x")
done
python3 sb_measure.py base 1 50 8 "${common[@]}"
python3 sb_measure.py sb 1 50 8 "${common[@]}" | tail -n +2
python3 sb_measure.py --merge 0 sb 1 50 8 tests/sb-bmarks/{sb-merge,sb-copy}.x \
    tests/sample-bmarks/*.x "$competition/CheckVowel.x" | tail -n +2
for depth in 2 4 16; do
    python3 sb_measure.py sb 1 50 "$depth" "${burst[@]}" | tail -n +2
done
