#!/usr/bin/env bash
# From the repository root: bash synthesis/run_sb_sweep.sh
# Set STA_BIN or YOSYS_BIN to use a particular executable.
set -euo pipefail
cd "$(dirname "$0")/.."
yosys=${YOSYS_BIN:-yosys}
sta=${STA_BIN:-sta}
command -v "$yosys" >/dev/null || { echo "Yosys with the Slang plugin is required" >&2; exit 1; }
command -v "$sta" >/dev/null || { echo "OpenSTA with report_clock_min_period is required" >&2; exit 1; }
work=$(mktemp -d)
out=synthesis/stage4_synth_results
echo "Working directory: $work" >&2
mkdir "$work/reports"
"$yosys" -V > "$work/yosys-version.txt"

map_design() {
    local label=$1 top=$2 args=$3 sources=$4
    local dir="$work/$label"
    mkdir "$dir"
    cat > "$dir/map.ys" <<YS
plugin -i slang
read_slang -DSYNTHESIS -Icode --top $top $args $sources
hierarchy -check -top $top
script synthesis/map_sky130.ys
write_verilog -simple-lhs -noattr "$dir/netlist.v"
tee -o "$dir/stat.json" stat -json -liberty synthesis/sky130nm.lib
YS
    echo "Mapping $label" >&2
    "$yosys" -s "$dir/map.ys" > "$dir/yosys.log" 2>&1 || { tail -25 "$dir/yosys.log" >&2; return 1; }
    if [[ $top = rv_core ]]; then
        NETLIST="$dir/netlist.v" "$sta" -exit synthesis/timing.tcl > "$dir/timing.rpt" 2>&1 || { tail -25 "$dir/timing.rpt" >&2; return 1; }
    fi
}

map_design no_sb_pipelined rv_core '-DNO_STORE_BUFFER' 'code/*.sv'
for depth in 2 4 8 16; do
    map_design "sb_depth_$depth" rv_core "-DSB_DEPTH_OVERRIDE=$depth" 'code/*.sv'
    map_design "sb_only_$depth" store_buffer "-G DEPTH=$depth" 'code/store_buffer.sv'
done
python3 synthesis/summarize_sweep.py "$work"
mkdir -p "$out"
cp "$work"/reports/* "$out"/
rm -r "$work"
echo "Saved verified reports in $out" >&2
