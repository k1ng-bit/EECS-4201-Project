"""Validate the complete sweep before publishing any of its reports."""
import json
import re
import sys
from pathlib import Path


def liberty_cells():
    """Classify every cell declaration in the supplied single-bit standard-cell library."""
    rules = {}
    active = None
    for line in Path("synthesis/sky130nm.lib").read_text().splitlines():
        cell = re.match(r'^\s*cell\s*\(\s*"([^"]+)"\s*\)', line)
        if cell:
            active = cell[1]
            rules[active] = "combinational"
        kind = re.match(r"^\s*(ff|latch|ff_bank|latch_bank|statetable)\s*\(", line)
        if kind:
            rules[active] = kind[1]
    return rules


def count_storage(counts, rules):
    total = {"ff": 0, "latch": 0}
    for cell, count in counts.items():
        if cell == "$scopeinfo":  # hierarchy metadata has no physical implementation
            continue
        kind = rules[cell]
        if kind in total:
            total[kind] += count
        elif kind != "combinational":
            raise ValueError(f"Unclassified sequential primitive {cell} ({kind})")
    if not total["ff"]:
        raise ValueError("No mapped flip-flops")
    return total["ff"], total["latch"]


def abc_delay(log):
    delays = re.findall(r"^ABC: .*?Delay\s*=\s*([\d.]+)\s*ps", log, re.M)
    if not delays or float(delays[-1]) <= 0:
        raise ValueError("No final ABC mapping delay")
    return float(delays[-1]) / 1000


def timing_numbers(report):
    if re.search(r"^(?:Error\b|Timing analysis failed:)", report, re.M | re.I):
        raise ValueError("OpenSTA reported an error")
    period = re.search(r"^clk period_min = ([\d.]+) fmax = ([\d.]+)$", report, re.M)
    wns = re.search(r"^wns max (-?[\d.]+)$", report, re.M)
    tns = re.search(r"^tns max (-?[\d.]+)$", report, re.M)
    if not (period and wns and tns) or min(map(float, period.groups())) <= 0:
        raise ValueError("Missing clock, TNS or WNS result")
    paths = [p for p in report.split("Startpoint: ")[1:] if "Path Group: clk\n" in p]
    if not any("Path Type: min\n" in p for p in paths):
        raise ValueError("Missing minimum path")
    setup = next(p for p in paths if "Path Type: max\n" in p)
    launch = setup.split()[0]
    capture = re.search(r"^Endpoint: (\S+)", setup, re.M)[1]
    slack = float(re.search(r"(-?[\d.]+)\s+slack \(", setup)[1])
    return float(period[1]), float(period[2]), slack, launch, capture


def state_signal(netlist, instance):
    # Both the launching and capturing FF expose their architectural state at Q.
    # Use the actual instance from STA so a new mapping cannot silently reuse old endpoints.
    mapped = re.search(r"^\s*sky130_fd_sc_hd__\S+ " + re.escape(instance)
                       + r" \(\n(.*?)^\s*\);", netlist, re.M | re.S)
    if not mapped:
        raise ValueError(f"No mapped instance for clock endpoint {instance}")
    signal = re.search(r"^\s*\.Q\((.+)\),?$", mapped[1], re.M)
    if not signal:
        raise ValueError(f"Missing state connection on {instance}")
    return signal[1].replace("\\", "").replace(" ", "")


def table(rows):
    header = ("| Build | Area (µm²) | FFs | Latches | ABC delay (ns) | "
              "STA minimum period (ns) | STA Fmax (MHz) | Setup slack at 10 ns (ns) |")
    lines = [header, "|" + "---|" * 8]
    for label, area, ffs, latches, abc, sta in rows:
        fields = [f"{n:.2f}" for n in sta[:3]] if sta else ["—"] * 3
        lines.append(f"| {label} | {area:,.2f} | {ffs:,} | {latches} | {abc:.3f} | "
                     + " | ".join(fields) + " |")
    return "\n".join(lines)


def main(work):
    rules = liberty_cells()
    out = work / "reports"
    stage2 = Path("synthesis/full_run.log").read_text()
    section = stage2.split("19. Printing statistics.", 1)[1].split("20. Executing", 1)[0]
    stage2_counts = {cell: int(count) for count, cell in
                     re.findall(r"^\s*(\d+)\s+\S+\s+(sky130_fd_sc_hd__\S+)\s*$", section, re.M)}
    area2 = float(re.search(r"Chip area for module .*?: ([\d.]+)", section)[1])
    rows = [("Stage 2", area2, *count_storage(stage2_counts, rules), abc_delay(stage2),
             timing_numbers(stage2))]
    standalone = []
    stats = {}
    endpoints = []
    for label in ["no_sb_pipelined", *(f"sb_depth_{d}" for d in [2, 4, 8, 16]),
                  *(f"sb_only_{d}" for d in [2, 4, 8, 16])]:
        directory = work / label
        top = "store_buffer" if label.startswith("sb_only") else "rv_core"
        stat = json.loads((directory / "stat.json").read_text())
        module = stat["modules"]["\\" + top]
        stats[label] = module
        counts = count_storage(module["num_cells_by_type"], rules)
        area = module["area"]
        if area <= 0:
            raise ValueError(f"No mapped cell area for {label}")
        abc = abc_delay((directory / "yosys.log").read_text())
        if top == "rv_core":
            report = (directory / "timing.rpt").read_text()
            sta = timing_numbers(report)
            netlist = (directory / "netlist.v").read_text()
            cells = [(pin, state_signal(netlist, pin)) for pin in sta[3:]]
            endpoints.append((label, cells))
            (out / f"{label}.timing.rpt").write_text(report)
            rows.append((label, area, *counts, abc, sta))
        else:
            standalone.append((label, area, *counts, abc, None))
    (out / "mapped_stats.json").write_text(json.dumps(stats, sort_keys=True, indent=2) + "\n")
    yosys = (work / "yosys-version.txt").read_text().strip()
    opensta = re.search(r"^OpenSTA (\S+)", report, re.M)[1]
    d8 = rows[4]
    baseline = rows[1]
    extra_area = d8[1] - baseline[1]
    text = [
        "# Stage 4 SkyWater 130 nm synthesis and timing",
        "Run `bash synthesis/run_sb_sweep.sh` from the repository root with Yosys, Slang, "
        "OpenSTA and Python 3 on the search path. `STA_BIN` and `YOSYS_BIN` select executables.",
        f"Stage 4 used {yosys} and OpenSTA {opensta}. The archived Stage 2 run used "
        "Yosys 0.62 and OpenSTA 2.7.0. Both used the supplied SKY130 HD slow Liberty corner "
        "(−40 °C, 1.76 V), the same ABC mapping commands, an ideal 10 ns clock and zero "
        "input/output delays. These pre-layout estimates omit extracted interconnect. "
        "The mapped unified memory holds 1 KiB. The functional simulation uses 1 MiB.",
        "## Full core", table(rows),
        f"At depth 8 the integrated increase over the Stage 4 no-buffer core is "
        f"{extra_area:,.2f} µm² ({extra_area / baseline[1]:.2%}) and {d8[2] - baseline[2]:,} FFs. "
        f"The depth-8 buffer mapped on its own uses {standalone[2][1]:,.2f} µm² and "
        f"{standalone[2][2]} FFs. Optimization in the full core changes the area increment.",
        "## Limiting setup paths",
        "Each state name comes from the Q connection of the launching or capturing cell in "
        "the same mapped netlist. The linked reports include the data and clock pins, "
        "asynchronous checks, minimum paths, total negative slack and worst negative slack.",
        "| Build and timing report | Launch FF and state | Capture FF and state |\n|---|---|---|",
    ]
    text[-1] += "".join(f"\n| [{label}]({label}.timing.rpt) | `{start}` · `{q1}` | "
                        f"`{end}` · `{q2}` |"
                        for label, ((start, q1), (end, q2)) in endpoints)
    text += [
        "## Standalone store buffer", table(standalone),
        "ABC delay is the final `stime -p` value in the mapping log. Only the full cores "
        "undergo constrained static timing analysis. [Mapped cell counts and areas](mapped_stats.json) "
        "· [Stage 2 mapping and timing log](../full_run.log)",
    ]
    (out / "stage4_synth_summary.md").write_text("\n\n".join(text) + "\n")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
