# EECS 4201 — 5-Stage Pipelined RISC-V (`RV32I`) Core with Store Buffer

This repository contains the complete SystemVerilog RTL, verification suite, CI workflow, benchmark measurements, and SkyWater 130 nm synthesis/timing flow for York University's **EECS 4201 (Computer Architecture)** project.

Over Stages 1–4, the starter design was built into a **5-stage in-order pipelined 32-bit RISC-V (`RV32I`) processor** featuring a **pipelined unified memory subsystem** (`FETCH_LATENCY = 1`, `DATA_LATENCY = 50`) and an **8-entry circular FIFO Store Buffer** with **tag-matching store merging**, **youngest-match byte-level store-to-load forwarding**, **partial-overlap interlock**, and **`FENCE` memory ordering**.

---

## Architecture Overview

```text
  +------+     +-----+     +---------+     +-----+     +---------+     +-----+     +-------------------+     +-----+     +-----------+
  |  IF  | --> | F/D | --> |   ID    | --> | D/X | --> |   EX    | --> | X/M | --> |        MEM        | --> | M/W | --> |    WB     |
  |fetch |     | reg |     | decode  |     | reg |     |   alu   |     | reg |     |     memory.sv     |     | reg |     | writeback |
  +------+     +-----+     |  igen   |     +-----+     | branch  |     +-----+     +-------------------+     +-----+     +-----------+
     ^            ^        | control |        ^        | control |        ^           |             |           ^              |
     |            |        | regfile |        |        +---------+        |           v             v           |              |
     |            |        +---------+        |             |             |     +-----------+ +-----------+     |              |
     |            |             ^             |             | e_res &     |     |   Store   | |  Memory   |     |              |
     |            +-------------|-------------|-------------+ jump_branch |     |  Buffer   | |Controller |     |              |
     |                          +-------------|---------------------------|-----|  (8-deep  | +-----------+     |              |
     |                                        |  WB -> ID bypass          |     |   FIFO)   |       |           |              |
     |                                        |                           |     +-----------+       v           |              |
     |  +-------------------------------------+---------------------------+-------------------> +---------+     |              |
     +--|                       stall_flush_logic.sv (RAW, Branch, IF/MEM, FENCE)               |Main Mem |-----+--------------+
        +---------------------------------------------------------------------------------------|(1c/50c) |
                                                                                                +---------+
```

### What We Built
- **5-Stage In-Order RV32I Pipeline (`IF → F/D → ID → D/X → EX → X/M → MEM → M/W → WB`):**
  - Full RV32I integer ISA (`R`, `I`, `S`, `B`, `U`, `J` formats, signed/unsigned comparisons, arithmetic/logical shifts, `JAL`/`JALR`, `LB`/`LH`/`LW`/`LBU`/`LHU`, `SB`/`SH`/`SW`, and `FENCE`).
  - Internal **WB→ID register-file bypass** (`register_file.sv`) with `x0` hardwired to zero.
  - All sequential registers reset asynchronously (`rst`); all `always_*` RTL processes are **10 lines or fewer** with **0 inferred latches**.
- **Stage 4 Memory Subsystem & Store Buffer:**
  - **Pipelined Unified RAM (`main_memory.sv`):** 1-cycle instruction fetch (`FETCH_LATENCY = 1`) and 50-cycle pipelined data port (`DATA_LATENCY = 50`) accepting one request per cycle in order.
  - **Store Buffer (`store_buffer.sv`):** Configurable depth (`SB_DEPTH = 8` default), 3 circular pointers (`sb_head`, `sb_send`, `sb_tail`), tag-matching store merging for unsent entries (`SB_MERGE`), youngest-match store-to-load forwarding, partial-overlap load interlock, and 9 concurrent SystemVerilog Assertions (SVA).
  - **Memory Stage & Controller (`memory.sv`, `memory_controller.sv`):** Load-first arbitration on the data port, explicit `send` / `send_accepted` / `write_done` handshake, byte/halfword/word lane alignment & sign/zero extension, and `-DNO_STORE_BUFFER` baseline build mode.
- **Hazard & Ordering Control (`stall_flush_logic.sv`):**
  - 5-level priority ladder handling `mem_wait`, branch/jump control hazards in `EX`, RAW data hazards, 3-location `FENCE` ordering (`D/X`, `X/M`, and `!m_sb_empty`), and instruction fetch waits.

---

## Key Measured Results

### Performance (10 Competition C Benchmarks, `FETCH_LAT = 1`, `DATA_LAT = 50`)
Measured with Verilator 5.020 including post-program store-buffer drain and zero mismatched stored words (full tables in [docs/results.md](docs/results.md) and [docs/results.csv](docs/results.csv)):

| Benchmark | No-Buffer Cycles | Depth-8 SB Cycles | Speedup | Forwards | Merges | Full-Stall Cycles |
|---|---:|---:|---:|---:|---:|---:|
| `SimpleIf` | 948 | 151 | **6.28×** | 8 | 0 | 0 |
| `SimpleAdd` | 729 | 132 | **5.52×** | 5 | 0 | 0 |
| `SwapShift` | 1,954 | 516 | **3.79×** | 13 | 0 | 9 |
| `Fibonacci` | 74,416 | 21,185 | **3.51×** | 535 | 0 | 0 |
| `Swap` | 1,740 | 500 | **3.48×** | 11 | 0 | 7 |
| `SumArray` | 7,858 | 2,311 | **3.40×** | 64 | 0 | 0 |
| `fact-short` | 20,496 | 7,023 | **2.92×** | 107 | 0 | 40 |
| `gcd` | 12,926 | 9,376 | **1.38×** | 33 | 0 | 0 |
| `BubbleSort` | 37,713 | 30,392 | **1.24×** | 31 | 0 | 24 |
| `CheckVowel` | 25,790 | 21,648 | **1.19×** | 43 | **1** | 0 |

### SkyWater 130 nm Synthesis & OpenSTA Timing
Synthesized with Yosys + Slang + ABC against `sky130_fd_sc_hd` (slow corner: −40 °C, 1.76 V, 1 KiB mapped RAM) and analyzed with OpenSTA 2.7.0 (full reports in [synthesis/stage4_synth_results/stage4_synth_summary.md](synthesis/stage4_synth_results/stage4_synth_summary.md)):

| Build | Cell Area (µm²) | Flip-Flops | Latches | ABC Delay (ns) | OpenSTA Min Period (ns) | OpenSTA $f_{\max}$ (MHz) |
|---|---:|---:|---:|---:|---:|---:|
| Stage 2 Baseline | 461,007.14 | 9,748 | 0 | 3.698 | 27.93 | 35.80 |
| Stage 4 `no_sb_pipelined` | 569,831.51 | 13,208 | 0 | 4.192 | 43.72 | 22.87 |
| Stage 4 `sb_depth_8` (default) | 612,551.24 | 13,768 | 0 | 5.204 | 39.37 | 25.40 |
| Standalone `sb_only_8` | 50,178.12 | 561 | 0 | 4.073 | — | — |

The integrated depth-8 store buffer adds **42,719.72 µm² (+7.50%)** and **560 FFs** over the Stage 4 no-buffer core with **0 latches**.

---

## Repository Structure

- **`code/`** — 19 SystemVerilog RTL source files:
  - `rv_core.sv` — Top-level core wiring all stages, pipeline registers, memory subsystem, and hazard unit.
  - `constants.svh` — Shared opcodes, ALU/WB selectors, memory latency defaults, and store-buffer parameters.
  - `fetch.sv` — Program counter (`PC`) update logic (sequential `+4` vs. branch/jump redirect).
  - `if_id_reg.sv`, `id_ex_reg.sv`, `ex_mem_reg.sv`, `mem_wb_reg.sv` — Four pipeline registers with async reset, stall hold, and bubble flush.
  - `decode.sv` — Instruction field extraction (`opcode`, `rd`, `rs1`, `rs2`, `funct3`, `funct7`).
  - `igen.sv` — Immediate generator for `I`, `S`, `B`, `U`, and `J` formats.
  - `control.sv` — Main control decoder generating ALU, memory, writeback, jump, and `FENCE` signals.
  - `register_file.sv` — 32×32 integer register file (`x0 = 0`) with internal WB→ID forwarding bypass.
  - `execute.sv` (`module alu`) & `branch_control.sv` — ALU arithmetic/logic/shifts/comparisons and signed/unsigned branch resolution.
  - `memory.sv` — Stage 4 memory top-level arbitrating instruction fetch, loads, stores, store-buffer drain, and `NO_STORE_BUFFER` mode.
  - `store_buffer.sv` — Circular FIFO store buffer with tag-matching merge, store-to-load forwarding, partial-overlap interlock, and SVA assertions.
  - `memory_controller.sv` — Byte/halfword/word lane shifting, byte-enable mask generation, and load sign/zero extension.
  - `main_memory.sv` — Variable-latency pipelined unified RAM with `$readmemh` loader and `SYNTHESIS` sizing.
  - `writeback.sv` — 4-to-1 writeback mux (`ALU`, `MEM`, `PC+4`, `IMM`).
  - `stall_flush_logic.sv` — Central hazard unit (RAW stalls, redirects, IF/MEM waits, and 3-location `FENCE` drain).
- **`verif/`** — Verification environment:
  - `Makefile` — Verilator build/run driver supporting `sim-all`, `sim`, `run`, `tb-%`, `TRACE=0|1|2`, `TIMEOUT`, and `DEFINES`.
  - 8 standalone unit testbenches (`tb_control.sv`, `tb_decode_igen.sv`, `tb_execute.sv`, `tb_pipeline_regs.sv`, `tb_stall_flush.sv`, `tb_main_memory.sv`, `tb_memory_controller.sv`, `tb_store_buffer.sv`).
  - System testbenches (`top_tb.sv`, `rv_official_tb.sv`, `tb_main_verilator.cpp`, `program_completion.svh`, `fence_checks.svh`, `test_program_contract.py`).
  - `paradoxtests/` — Automated Paradox & 13 pipeline listing regression runner (`run_tests.py`, `tb_paradoxtests.sv`, `paradoxtests_pipeline_checks.sv`, `link.ld`).
  - `tests/` — Test suites (`insn-bmarks`, `pipeline_tests`, `sb-bmarks`, `fence-bmarks`, `sample-bmarks`).
  - `measure_stage4.sh`, `sb_measure.sh`, `sb_measure.py`, `build_competition.sh` — Reproducible benchmarking and C image build helpers.
- **`synthesis/`** — SkyWater 130 nm library (`sky130nm.lib`), Yosys scripts (`synthesis.ys`, `map_sky130.ys`), OpenSTA script (`timing.tcl`), depth sweep (`run_sb_sweep.sh`, `summarize_sweep.py`), Stage 2 reference log (`full_run.log`), and Stage 4 timing/area reports (`stage4_synth_results/`).
- **`docs/`** — [results.md](docs/results.md), [results.csv](docs/results.csv), [store_buffer.md](docs/store_buffer.md), and [store_buffer_results.csv](docs/store_buffer_results.csv).
- **`.github/workflows/ci.yml`** — Automated GitHub Actions CI (≤10-line process checker, `codespell`, all 8 unit benches, assertion-enabled `tb_store_buffer`, full buffered & baseline program suites, program-contract checks, and Verilator lint).

---

## Getting Started & Running Tests

The commands below assume Linux / WSL (or York University [EA machines](https://remotelab.eecs.yorku.ca/#/)) with Verilator, Make, g++, Python 3, and optionally GTKWave / Yosys / OpenSTA installed.

### 1. Run Standalone Unit Testbenches
```bash
# Run any individual unit testbench
make -C verif tb-tb_store_buffer
make -C verif tb-tb_main_memory
make -C verif tb-tb_memory_controller
make -C verif tb-tb_stall_flush
make -C verif tb-tb_control
make -C verif tb-tb_decode_igen
make -C verif tb-tb_execute
make -C verif tb-tb_pipeline_regs
```

### 2. Run Full-Core Benchmarks & Regression Suites
```bash
# Run every test suite (sample-bmarks, insn-bmarks, sb-bmarks, fence-bmarks, pipeline_tests)
make -C verif sim-all

# Run a single suite or single program
make -C verif sim TEST_DIR=sample-bmarks
make -C verif run TEST_DIR=sb-bmarks TEST=sb-burst

# Run with the NO_STORE_BUFFER baseline configuration
make -C verif sim TEST_DIR=sample-bmarks DEFINES="NO_STORE_BUFFER"

# Run with live store-buffer / FENCE timing trace
make -C verif run TEST_DIR=fence-bmarks TEST=fence-phases DEFINES="SB_TRACE"

# Generate VCD waveforms (TRACE=1 standard, TRACE=2 deep structs) and inspect in GTKWave
make -C verif run TEST_DIR=sample-bmarks TEST=test1 TRACE=1
gtkwave verif/Sim/test1.vcd verif/wf_signals/test_signals.gtkw
```

### 3. Run Paradox SVA Suite, Program-Contract Checks & Full Measurements
```bash
# Paradox & 13 pipeline listing tests (with SVA assertions)
python3 verif/paradoxtests/run_tests.py run

# Directed program-completion and FENCE-ordering contract checks (after compile-tb)
python3 verif/test_program_contract.py verif/obj_dir/top_tb/t100000-v0/Vtop_tb verif/obj_dir/rv_official_tb/t100000-v0/Vrv_official_tb

# Reproduce full Stage 4 benchmark CSV (optionally pass competition .x directory)
bash verif/measure_stage4.sh /path/to/competition_benchmarks
```

### 4. Run SkyWater 130 nm Synthesis & OpenSTA Timing Sweep
```bash
# Single core synthesis + OpenSTA timing (on EA machine / LibreLane / OSS CAD Suite)
yosys synthesis/synthesis.ys
sta synthesis/timing.tcl

# Full Stage 4 sweep (NO_STORE_BUFFER, SB_DEPTH = 2/4/8/16, and standalone SB)
bash synthesis/run_sb_sweep.sh
```

---

## Open-Source Tools & Repositories Used

| Tool / Project | Role in This Project | Repository / Link |
|---|---|---|
| **Verilator** | SystemVerilog simulation, C++ testbench compilation, SVA checking, and linting | [verilator/verilator](https://github.com/verilator/verilator) |
| **GTKWave** | VCD waveform inspection (`verif/wf_signals/test_signals.gtkw`) | [gtkwave/gtkwave](https://github.com/gtkwave/gtkwave) |
| **Yosys** | Open-source RTL logic synthesis and optimization | [YosysHQ/yosys](https://github.com/YosysHQ/yosys) |
| **yosys-slang** | Full SystemVerilog frontend plugin for Yosys | [povik/yosys-slang](https://github.com/povik/yosys-slang) |
| **ABC** | Combinational logic optimization and Sky130 standard-cell mapping | [berkeley-abc/abc](https://github.com/berkeley-abc/abc) |
| **OpenSTA** | Gate-level static timing analysis (setup/hold, WNS, TNS, $f_{\max}$) | [The-OpenROAD-Project/OpenSTA](https://github.com/The-OpenROAD-Project/OpenSTA) |
| **SkyWater 130 nm PDK** | `sky130_fd_sc_hd` standard cell library (`synthesis/sky130nm.lib`) | [google/skywater-pdk](https://github.com/google/skywater-pdk) |
| **OSS CAD Suite / LibreLane** | Prebuilt open-source EDA toolchains used for local and EA synthesis | [YosysHQ/oss-cad-suite-build](https://github.com/YosysHQ/oss-cad-suite-build) · [librelane/librelane](https://github.com/librelane/librelane) |
| **RISC-V GNU Toolchain** | `riscv64-unknown-elf-gcc` / `as` / `ld` / `objcopy` for building `.s`/`.c` tests into `.x` images | [riscv-collab/riscv-gnu-toolchain](https://github.com/riscv-collab/riscv-gnu-toolchain) |
| **RISC-V Official ISA Tests** | Basis for the `rv32ui-p-*` compliance benchmarks in `verif/tests/insn-bmarks/` | [riscv-software-src/riscv-tests](https://github.com/riscv-software-src/riscv-tests) |
| **codespell** | Automated comment spell-checking in GitHub Actions CI | [codespell-project/codespell](https://github.com/codespell-project/codespell) |

---

## Team & Development History

Built by **Zain**, **Daksh**, and **Prabhpreet** across four project stages with feature branches, pull requests, peer reviews, and automated CI. See [GIT_HISTORY.md](GIT_HISTORY.md) for the full stage-by-stage timeline and [docs/store_buffer.md](docs/store_buffer.md) for the store-buffer microarchitecture walkthrough.

### Acknowledgements
Many thanks to the Fall 2025 students of EECS 4201 who caught bugs and suggested improvements to the course starter project (Hussein, Salwan, Abdulbasit, Minhyeok, Areeba, Nitant, Anthony, Vikram, Steven, Cheuk, Clarence, Patrick, Dylan, Aadi, Paavan, Harman, Arnav, Salim, Salman, Manya, Artin, Yousif, Anagha, Kiet, Colin, Kaibin, Jackie, Quardin, Mavra, Kosy, Kanwarpartap, Paramkumar, Mateo, Taha, Sara, Abdullah, Ariana, and Erwin).
