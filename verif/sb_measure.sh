#!/usr/bin/env bash
# Store buffer (SB) measurements. Runs programs through top_tb with a chosen fetch
# latency, data latency and SB depth, and prints one CSV row per program with the
# cycle count (drain included) and the stall-cause counters. No waveforms.
#
# Usage: bash verif/sb_measure.sh <sb|base> <fetch lat> <data lat> <SB depth> <dir/test>...
#   sb   = the core with the SB
#   base = the same core built with -DNO_STORE_BUFFER: each store waits for its own
#          write. Same memory, programs and bench, so the two builds compare fairly.
# Extra Verilator flags can be passed in the EXTRA environment variable.
# Example: bash verif/sb_measure.sh sb 1 50 8 sb-bmarks/sb-burst sample-bmarks/test1
set -euo pipefail
MODE=$1; FLAT=$2; DLAT=$3; DEPTH=$4; shift 4
REPO=$(cd "$(dirname "$0")/.." && pwd)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT

# A private copy, so the depth can change without touching the working tree.
cp -r "$REPO/code" "$REPO/verif" "$W/"
rm -rf "$W/verif/obj_dir"
sed -i "s/parameter int SB_DEPTH = [0-9]*;/parameter int SB_DEPTH = $DEPTH;/" "$W/code/constants.svh"
grep -q "parameter int SB_DEPTH = $DEPTH;" "$W/code/constants.svh" || { echo "could not set SB_DEPTH" >&2; exit 1; }

FLAGS="-DNO_WAVES -DFETCH_LAT=$FLAT -DDATA_LAT=$DLAT -DTIMEOUT=20000000 -DHAS_STALL_SIGNAL -DHAS_FLUSH_SIGNAL ${EXTRA:-}"
[ "$MODE" = base ] && FLAGS="$FLAGS -DNO_STORE_BUFFER"

KEYS="Total Cycles,Instructions,Final CPI,Drain cycles,Store stalls,Store-only stalls,Load stalls,Memory writes,SB full stalls,SB partial stalls,SB forwards,SB stores sent,SB peak count"
echo "mode,fetch,data,depth,program,result,$KEYS,memory check"
cd "$W/verif"
for t in "$@"; do
    rm -rf obj_dir   # each program gets a fresh build (the image path is compiled in)
    out=$(make --no-print-directory run TEST_DIR="${t%/*}" TEST="${t#*/}" QUIET_BUILD=1 \
          EXTRA_FLAGS="$FLAGS" 2>&1 || true)
    grep -q "Test Passed" <<<"$out" && result=PASS || result=FAIL
    check=$(sed -n 's/.*Memory check : //p' <<<"$out" | tr ',' ';')
    awk -F' *: *' -v keys="$KEYS" -v row="$MODE,$FLAT,$DLAT,$DEPTH,${t#*/},$result" -v check="$check" \
        '{ v[$1] = $2 } END { n = split(keys, k, ","); for (i = 1; i <= n; i++) row = row "," v[k[i]]; print row "," check }' <<<"$out"
done
