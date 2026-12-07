# Stage 4 SkyWater 130 nm synthesis and timing

Run `bash synthesis/run_sb_sweep.sh` from the repository root with Yosys, Slang, OpenSTA and Python 3 on the search path. `STA_BIN` and `YOSYS_BIN` select executables.

Stage 4 used Yosys 0.71+185 (git sha1 0511be530, Release, Clang /usr/bin/clang++ 21.1.8) and OpenSTA 2.7.0. The archived Stage 2 run used Yosys 0.62 and OpenSTA 2.7.0. Both used the supplied SKY130 HD slow Liberty corner (−40 °C, 1.76 V), the same ABC mapping commands, an ideal 10 ns clock and zero input/output delays. These pre-layout estimates omit extracted interconnect. The mapped unified memory holds 1 KiB. The functional simulation uses 1 MiB.

## Full core

| Build | Area (µm²) | FFs | Latches | ABC delay (ns) | STA minimum period (ns) | STA Fmax (MHz) | Setup slack at 10 ns (ns) |
|---|---|---|---|---|---|---|---|
| Stage 2 | 461,007.14 | 9,748 | 0 | 3.698 | 27.93 | 35.80 | -17.93 |
| no_sb_pipelined | 569,831.51 | 13,208 | 0 | 4.192 | 43.72 | 22.87 | -33.72 |
| sb_depth_2 | 577,408.78 | 13,350 | 0 | 4.044 | 54.21 | 18.45 | -44.21 |
| sb_depth_4 | 589,477.86 | 13,491 | 0 | 4.334 | 78.27 | 12.78 | -68.27 |
| sb_depth_8 | 612,551.24 | 13,768 | 0 | 5.204 | 39.37 | 25.40 | -29.37 |
| sb_depth_16 | 650,482.61 | 14,317 | 0 | 6.117 | 78.95 | 12.67 | -68.95 |

At depth 8 the integrated increase over the Stage 4 no-buffer core is 42,719.72 µm² (7.50%) and 560 FFs. The depth-8 buffer mapped on its own uses 50,178.12 µm² and 561 FFs. Optimization in the full core changes the area increment.

## Limiting setup paths

Each state name comes from the Q connection of the launching or capturing cell in the same mapped netlist. The linked reports include the data and clock pins, asynchronous checks, minimum paths, total negative slack and worst negative slack.

| Build and timing report | Launch FF and state | Capture FF and state |
|---|---|---|
| [no_sb_pipelined](no_sb_pipelined.timing.rpt) | `_105199_` · `memory1.ram.dmem_pipe[39]` | `_105324_` · `memory1.ram.main_memory[3][0]` |
| [sb_depth_2](sb_depth_2.timing.rpt) | `_106418_` · `memory1.ram.dmem_pipe[39]` | `_107107_` · `memory1.ram.main_memory[2][0]` |
| [sb_depth_4](sb_depth_4.timing.rpt) | `_110302_` · `memory1.ram.dmem_pipe[39]` | `_110436_` · `m_w_reg.m_w_q[45]` |
| [sb_depth_8](sb_depth_8.timing.rpt) | `_118250_` · `memory1.ram.dmem_pipe[39]` | `_122817_` · `memory1.ram.main_memory[123][0]` |
| [sb_depth_16](sb_depth_16.timing.rpt) | `_131056_` · `memory1.ram.dmem_pipe[39]` | `_131187_` · `m_w_reg.m_w_q[42]` |

In every Stage 4 full-core build, the limiting setup path launches from the final stage of the pipelined RAM request queue (`memory1.ram.dmem_pipe[39]`) into either the flip-flop-mapped `main_memory` write-enable tree or the RAM read mux feeding `m_w_reg`. High fanout from that single launch flip-flop into the 1 KiB flip-flop RAM array dominates the delay (for example, 23.56 ns on the launch `Q` pin at depth 8) rather than the store buffer itself, which also explains why pre-layout STA period varies non-monotonically across depths while standalone store-buffer ABC delay scales smoothly (2.33 ns to 5.00 ns).

## Standalone store buffer

| Build | Area (µm²) | FFs | Latches | ABC delay (ns) | STA minimum period (ns) | STA Fmax (MHz) | Setup slack at 10 ns (ns) |
|---|---|---|---|---|---|---|---|
| sb_only_2 | 11,209.50 | 143 | 0 | 2.328 | — | — | — |
| sb_only_4 | 23,937.96 | 284 | 0 | 3.050 | — | — | — |
| sb_only_8 | 50,178.12 | 561 | 0 | 4.073 | — | — | — |
| sb_only_16 | 93,159.35 | 1,110 | 0 | 4.999 | — | — | — |

ABC delay is the final `stime -p` value in the mapping log. Only the full cores undergo constrained static timing analysis. [Mapped cell counts and areas](mapped_stats.json) · [Stage 2 mapping and timing log](../full_run.log)
