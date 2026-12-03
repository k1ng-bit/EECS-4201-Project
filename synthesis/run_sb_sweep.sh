#!/usr/bin/env bash
# Runs Yosys (Slang plugin) + OpenSTA (when available, else ABC stime -p)
# on SkyWater 130nm HD standard cells for:
#   1. rv_core with NO_STORE_BUFFER (Stage 4 pipelined-memory baseline)
#   2. rv_core with SB_DEPTH = 2, 4, 8, 16
#   3. standalone store_buffer at DEPTH = 2, 4, 8, 16 (SB area isolated from memory)
#
# Usage (from repo root):
#   bash synthesis/run_sb_sweep.sh
set -euo pipefail

[ -d "$HOME/tools/oss-cad-suite/bin" ] && export PATH="$HOME/tools/oss-cad-suite/bin:$PATH"
[ -d "$HOME/tools/opensta/bin" ]       && export PATH="$HOME/tools/opensta/bin:$PATH"

REPO=$(cd "$(dirname "$0")/.." && pwd)
cd "$REPO"
OUT="synthesis/stage4_synth_results"
mkdir -p "$OUT"

HAS_STA=0
command -v sta >/dev/null 2>&1 && HAS_STA=1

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
        synthesis/synthesis.ys > "$tmp_ys"

    if [ "$HAS_STA" -eq 1 ]; then
        sed -i "s|sta -exit synthesis/timing.tcl|sta -exit ${OUT}/${label}.tcl|" "$tmp_ys"
        sed "s|read_verilog synth.v|read_verilog ${OUT}/${label}.v|" \
            synthesis/timing.tcl > "${OUT}/${label}.tcl"
    else
        sed -i "s|exec -expect-return 0 -- sta -exit synthesis/timing.tcl|# sta not installed; using ABC stime -p|" "$tmp_ys"
    fi

    # Patch SB_DEPTH in a private copy of code/ so the working tree stays clean.
    local w
    w=$(mktemp -d)
    cp -r code "$w/"
    sed -i "s/parameter int SB_DEPTH = [0-9]*;/parameter int SB_DEPTH = ${depth};/" "$w/code/constants.svh"
    sed -i "s|code/|${w}/code/|g; s|-Icode|-I${w}/code|g" "$tmp_ys"

    echo "=== Synthesizing rv_core: ${label} (SB_DEPTH=${depth} ${extra_def}) ===" >&2
    yosys -s "$tmp_ys" > "$log" 2>&1
    rm -rf "$w"

    local area ffs period fmax latches abc_ps
    area=$(awk '/Chip area for module/ {a=$NF} END {print a}' "$log")
    ffs=$(awk '/sky130_fd_sc_hd__(dfrtp|dfxtp|edfxtp)/ {s+=$1} END {print s+0}' "$log")
    abc_ps=$(grep "Delay =" "$log" | tail -n1 | sed -n 's/.*Delay =[[:space:]]*\([0-9.]*\).*/\1/p')
    latches=$(awk '/sky130_fd_sc_hd__(dlxtp|dlrtp|dlstp)/ {s+=$1} END {print s+0}' "$log")
    if [ "$HAS_STA" -eq 1 ]; then
        period=$(awk '/clk period_min/ {print $4}' "$log" | tail -n1)
        fmax=$(awk '/clk period_min/ {print $7}' "$log" | tail -n1)
    else
        period=$(python3 -c "d=float('${abc_ps:-0}'); print(f'{d/1000.0:.2f}' if d>0 else 'N/A')")
        fmax=$(python3 -c "d=float('${abc_ps:-0}'); print(f'{1e6/d:.2f}' if d>0 else 'N/A')")
    fi
    printf "| %-16s | %12s | %7s | %8s ns | %8s MHz | %s |\n" \
        "$label" "${area:-N/A}" "$ffs" "${period:-N/A}" "${fmax:-N/A}" "$latches"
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
abc -liberty synthesis/sky130nm.lib -D 10000 -script "+strash;dch;map -B 0.9;topo;stime -c;buffer -c;upsize -c;dnsize -c;stime -p"
stat -liberty synthesis/sky130nm.lib
EOF
    echo "=== Synthesizing standalone store_buffer: DEPTH=${depth} ===" >&2
    yosys -s "$tmp_ys" > "$log" 2>&1
    local area ffs abc_ps period latches
    area=$(awk '/Chip area for module/ {a=$NF} END {print a}' "$log")
    ffs=$(awk '/sky130_fd_sc_hd__(dfrtp|dfxtp|edfxtp)/ {s+=$1} END {print s+0}' "$log")
    abc_ps=$(grep "Delay =" "$log" | tail -n1 | sed -n 's/.*Delay =[[:space:]]*\([0-9.]*\).*/\1/p')
    period=$(python3 -c "d=float('${abc_ps:-0}'); print(f'{d/1000.0:.2f}' if d>0 else 'N/A')")
    latches=$(awk '/sky130_fd_sc_hd__(dlxtp|dlrtp|dlstp)/ {s+=$1} END {print s+0}' "$log")
    printf "| store_buffer (D=%2d) | %12s | %7s | %8s ns | %s |\n" \
        "$depth" "${area:-N/A}" "$ffs" "${period:-N/A}" "$latches"
}

SUMMARY="$OUT/stage4_synth_summary.md"
TIMING_SRC="OpenSTA"
[ "$HAS_STA" -eq 0 ] && TIMING_SRC="ABC stime -p (sky130nm.lib)"

{
    echo "# Stage 4 SkyWater 130nm Synthesis & Timing Summary"
    echo ""
    echo "Timing source: **${TIMING_SRC}**. Stage 2 baseline (\`synthesis/full_run.log\`): **461,007.14 um^2**, 9,742 FFs, min period **27.93 ns** (**35.80 MHz**), 0 latches."
    echo ""
    echo "## Full Core (\`rv_core\`)"
    echo ""
    echo "| Build | Chip Area (um^2) | Flip-Flops | Crit Path | Est. Fmax | Latches |"
    echo "|---|---|---|---|---|---|"
    run_core "no_sb_pipelined" 8 "-DNO_STORE_BUFFER"
    for d in 2 4 8 16; do
        run_core "sb_depth_${d}" "$d" ""
    done
    echo ""
    echo "## Standalone \`store_buffer\` (isolated from 50-stage memory pipeline)"
    echo ""
    echo "| Module | Chip Area (um^2) | Flip-Flops | Crit Path | Latches |"
    echo "|---|---|---|---|---|"
    for d in 2 4 8 16; do
        run_sb_only "$d"
    done
} | tee "$SUMMARY"

echo "Saved summary to $SUMMARY" >&2
