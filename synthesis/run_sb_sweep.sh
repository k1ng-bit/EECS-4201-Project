#!/usr/bin/env bash
# Runs Yosys (Slang plugin) + OpenSTA on an EA machine (inside librelane / yosys env)
# for:
#   1. rv_core with NO_STORE_BUFFER (Stage 4 pipelined-memory baseline)
#   2. rv_core with SB_DEPTH = 2, 4, 8, 16
#   3. standalone store_buffer at DEPTH = 2, 4, 8, 16 (SB area isolated from memory)
#
# Usage (from repo root on EA machine):
#   bash synthesis/run_sb_sweep.sh
set -euo pipefail

REPO=$(cd "$(dirname "$0")/.." && pwd)
cd "$REPO"
OUT="synthesis/stage4_synth_results"
mkdir -p "$OUT"

run_core() {
    local label=$1
    local depth=$2
    local extra_def=$3
    local tmp_ys="$OUT/${label}.ys"
    local log="$OUT/${label}.log"

    sed -e "s|read_slang -DSYNTHESIS -Icode|read_slang -DSYNTHESIS ${extra_def} -Icode|" \
        -e "s|show -format dot -prefix rv_core_show rv_core|# show skipped in sweep|" \
        -e "s|write_verilog synth.v|write_verilog ${OUT}/${label}.v|" \
        -e "s|write_json synth.json|write_json ${OUT}/${label}.json|" \
        -e "s|sta -exit synthesis/timing.tcl|sta -exit ${OUT}/${label}.tcl|" \
        synthesis/synthesis.ys > "$tmp_ys"

    sed "s|read_verilog synth.v|read_verilog ${OUT}/${label}.v|" \
        synthesis/timing.tcl > "${OUT}/${label}.tcl"

    # Temporarily patch SB_DEPTH in a private copy of code/
    local w
    w=$(mktemp -d)
    cp -r code "$w/"
    sed -i "s/parameter int SB_DEPTH = [0-9]*;/parameter int SB_DEPTH = ${depth};/" "$w/code/constants.svh"
    sed -i "s|code/|${w}/code/|g; s|-Icode|-I${w}/code|g" "$tmp_ys"

    echo "=== Synthesizing rv_core: ${label} (SB_DEPTH=${depth} ${extra_def}) ==="
    yosys -s "$tmp_ys" > "$log" 2>&1
    rm -rf "$w"

    local area fmax period latches
    area=$(awk '/Chip area for module/ {a=$NF} END {print a}' "$log")
    period=$(awk '/clk period_min/ {print $4}' "$log" | tail -n1)
    fmax=$(awk '/clk period_min/ {print $7}' "$log" | tail -n1)
    latches=$(grep -ciE 'dlxtp|dlrtp|dlstp|latch' "$log" || true)
    printf "| %-18s | %12s | %8s ns | %8s MHz | %s |\n" "$label" "${area:-N/A}" "${period:-N/A}" "${fmax:-N/A}" "$latches"
}

run_sb_only() {
    local depth=$1
    local tmp_ys="$OUT/sb_only_d${depth}.ys"
    local log="$OUT/sb_only_d${depth}.log"

    cat > "$tmp_ys" <<EOF
plugin -i slang
read_slang -DSYNTHESIS -Icode -G DEPTH=${depth} code/store_buffer.sv
hierarchy -check -top store_buffer
proc; opt; memory; opt; fsm; opt; techmap; opt; flatten; opt
dfflibmap -liberty synthesis/sky130nm.lib
abc -liberty synthesis/sky130nm.lib -D 10000
stat -liberty synthesis/sky130nm.lib
EOF
    echo "=== Synthesizing standalone store_buffer: DEPTH=${depth} ==="
    yosys -s "$tmp_ys" > "$log" 2>&1
    local area ffs
    area=$(awk '/Chip area for module/ {a=$NF} END {print a}' "$log")
    ffs=$(awk '/sky130_fd_sc_hd__dfrtp|sky130_fd_sc_hd__dfxtp/ {s+=$1} END {print s+0}' "$log")
    printf "| store_buffer (D=%2d) | %12s | %6s FFs |\n" "$depth" "${area:-N/A}" "$ffs"
}

SUMMARY="$OUT/stage4_synth_summary.md"
{
    echo "# Stage 4 SkyWater 130nm Synthesis & Timing Summary"
    echo ""
    echo "Stage 2 baseline (\`synthesis/full_run.log\`): **461,007.14 um^2**, min period **27.93 ns** (**35.80 MHz**), 0 latches."
    echo ""
    echo "## Full Core (\`rv_core\`)"
    echo ""
    echo "| Build | Chip Area (um^2) | Min Period | Fmax | Latch hits |"
    echo "|---|---|---|---|---|"
    run_core "no_sb_pipelined" 8 "-DNO_STORE_BUFFER"
    for d in 2 4 8 16; do
        run_core "sb_depth_${d}" "$d" ""
    done
    echo ""
    echo "## Standalone \`store_buffer\` (isolated from 50-stage memory pipeline)"
    echo ""
    echo "| Module | Chip Area (um^2) | Flip-Flops |"
    echo "|---|---|---|"
    for d in 2 4 8 16; do
        run_sb_only "$d"
    done
} | tee "$SUMMARY"

echo "Saved summary to $SUMMARY"
