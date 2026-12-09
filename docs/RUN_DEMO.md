# Instructions to Run the Five-Minute Demo

[Project overview](../README.md) | [Measured results](results.md)

**Rubric Target (Stage 5 Presentation = 100/100):** *"Passing demo of design with **testbench**, **toy benchmark**, and **synthesis**"* — including **waveforms or custom timing text dumps** showing the hardware in action, all inside **5 minutes**.

---

## 0. Pre-Warm Before Entering the Room (Do This 5 Min Before!)

### Open the terminal and start WSL

Open **Windows Terminal** from the Start menu. Its PowerShell tab is fine; you can also open PowerShell directly. Type this command and press Enter:

```powershell
wsl -d Ubuntu-24.04
```

You are now inside Ubuntu (WSL). Your prompt should end in `$` instead of starting with `PS C:\...`. Run all the `bash` command blocks below in this Ubuntu session. If you close the window, open Windows Terminal and run the WSL command again.

Enter the official repo and confirm where you are:

```bash
cd /mnt/c/Extra/code/courses/4201/EECS-4201-Project
pwd
git branch --show-current
```

`pwd` should print `/mnt/c/Extra/code/courses/4201/EECS-4201-Project`, and the branch should currently be `additional-comments`. In WSL, Windows drive `C:` is available under `/mnt/c`.

The demo tools (`make`, `verilator`, `python3`, and `g++`) are installed in your Ubuntu distribution. You can confirm with:

```bash
command -v make verilator python3 g++
```

### Compile before starting the five-minute timer

Run the preparation commands below once. The first compilation can take several minutes, so do this before the timed rehearsal. Wait until each command finishes and the `$` prompt returns. Stop if you see an error.

```bash
cd /mnt/c/Extra/code/courses/4201/EECS-4201-Project
make -C verif compile-tb TEST_DIR=sample-bmarks
make -C verif compile-tb TEST_DIR=sample-bmarks DEFINES=NO_STORE_BUFFER
make -C verif compile-tb TEST_DIR=sb-bmarks DEFINES=SB_TRACE
make -C verif compile-tb TEST_DIR=insn-bmarks
make -C verif tb-tb_store_buffer
```

Keep this Ubuntu terminal open at the repo root. Start your five-minute timer and run Steps 1–4 below in order. Paste one command at a time and wait for its output. A new checkout may need fresh compilation; use that run as preparation before timing the demo.

---

## 1. Minute-by-Minute Live Demo Script (5:00 Total)

### Step 1 (0:00 – 1:15) — Unit Testbench + Program Contract Check
Run the exhaustive store-buffer unit bench (8 configs: depths 2, 4, 8, 16 × `MERGE=0/1`) and the directed contract suite:
```bash
make -C verif tb-tb_store_buffer
python3 verif/test_program_contract.py \
  verif/obj_dir/top_tb/t100000-v0/Vtop_tb \
  verif/obj_dir/rv_official_tb/t100000-v0/Vrv_official_tb
```
- **What to point out:**
  - `tb_store_buffer` passes all 4 rubric groups (`T1`–`T4`, `C1`–`C9`, `I1`–`I4`, 2,000-cycle `S1`) across all 8 `(DEPTH, MERGE)` combinations.
  - `test_program_contract.py` proves wrong-path ECALLs, failing C returns (`x15=1, a0=0`), helper returns, 1,104-word images, and FENCE ordering are enforced architecturally:

```text
PASS bad-return (rejected: Program failed:)
PASS helper-framed-False
PASS helper-framed-True
PASS wrong-path-ecall-False (rejected: gp = 0x00000003)
PASS wrong-path-ecall-True
PASS younger-store
PASS younger-result
PASS long-image
PASS sb-drain
PASS fence-phases
FENCE coverage: D/X=1 X/M=1 SB=1 redirect=1 consecutive=1 releases=3
```

### Step 2 (1:15 – 2:45) — Live Custom Timing Dumps (`DEFINES=SB_TRACE`)
Show **`sb-drain`** (exact `ALLOC → SEND_ACC → DRAIN → WRITE_DONE`) and **`fence-phases`** (`FENCE_WAIT` across `D/X`, `X/M`, `SB` → `WRITE_DONE` → `FENCE_RELEASE`):
```bash
make -C verif run TEST_DIR=sb-bmarks TEST=sb-drain DEFINES=SB_TRACE
make -C verif run TEST_DIR=fence-bmarks TEST=fence-phases DEFINES=SB_TRACE
```

#### Exact Verified Output (`bce93c7` — Fallback if Needed)
**`sb-drain` (proves 49 post-program drain cycles + 0 wrong words):**
```text
  cyc |    x_m_pc | cnt/inf | E F | events
------+-----------+---------+-----+----------------------------------------------
   10 | 01000008  |   0/ 0  | 1 0 | ALLOC(a=001000,be=1111,v=00000001)
   11 | 0100000c  |   1/ 0  | 0 0 | SEND_ACC(a=001000)
   13 | 01000010  |   1/ 1  | 0 0 | DRAIN
  ... |   (47 wait cycles omitted)
   61 | 01000070  |   1/ 1  | 0 0 | WRITE_DONE DRAIN
Memory check : 1 words stored, 0 wrong
Completion          : ECALL/x1
Test Passed
Total Cycles : 61  |  Instructions : 4  |  Drain cycles : 49  |  SB stores sent : 1
```

**`fence-phases` (proves `FENCE` holds across D/X → X/M → SB until `WRITE_DONE`):**
```text
  cyc |    x_m_pc | cnt/inf | E F | events
------+-----------+---------+-----+----------------------------------------------
    9 | 00000000  |   0/ 0  | 1 0 | FENCE_WAIT(id=0100000c)
   10 | 01000008  |   0/ 0  | 1 0 | ALLOC(a=001000,be=1111,v=00000009) FENCE_WAIT(id=0100000c)
   11 | 00000000  |   1/ 0  | 0 0 | SEND_ACC(a=001000) FENCE_WAIT(id=0100000c)
   12 | 00000000  |   1/ 1  | 0 0 | FENCE_WAIT(id=0100000c)
  ... |   (48 wait cycles omitted)
   61 | 00000000  |   1/ 1  | 0 0 | WRITE_DONE FENCE_WAIT(id=0100000c)
   62 | 00000000  |   0/ 0  | 1 0 | FENCE_RELEASE(id=0100000c)
   63 | 00000000  |   0/ 0  | 1 0 | FENCE_RELEASE(id=01000010)
  121 | 0100001c  |   0/ 0  | 1 0 | ALLOC(a=001004,be=1111,v=00000009)
  122 | 00000000  |   1/ 0  | 0 0 | SEND_ACC(a=001004)
  128 | 00000000  |   1/ 1  | 0 0 | FENCE_WAIT(id=01000030)
  ... |   (43 wait cycles omitted)
  172 | 00000000  |   1/ 1  | 0 0 | WRITE_DONE FENCE_WAIT(id=01000030)
  173 | 00000000  |   0/ 0  | 1 0 | FENCE_RELEASE(id=01000030)
Memory check : 2 words stored, 0 wrong
Test Passed  |  Total Cycles : 233  |  SB forwards : 0  |  Load stalls : 100
```
- **What to point out:** `SB forwards : 0` and `Load stalls : 100` (2 loads × 50 cycles) prove the loads after `FENCE` waited for RAM instead of sneaking through the store buffer!

### Step 3 (2:45 – 4:00) — Toy Benchmark Side-by-Side Speedup (`NO_STORE_BUFFER` vs. Depth-8 SB)
Run `test2` (`SimpleIf`) on both builds back-to-back to show the **6.28× speedup** live:
```bash
make -C verif run TEST_DIR=sample-bmarks TEST=test2 DEFINES=NO_STORE_BUFFER
make -C verif run TEST_DIR=sample-bmarks TEST=test2
```
- **What to point out:**
  - `NO_STORE_BUFFER`: **948 cycles** (every store stalls 50 cycles, every subsequent load stalls 50 cycles).
  - Depth-8 SB: **151 cycles** (**6.28× faster**), **8 SB forwards**, **0 store stalls**, **0 wrong words**!

**Waveform segment (20 seconds):** Show the [saved waveform image](../visuals/05_test2_depth8_waveform.png) to explain Store Buffer forwarding before RAM write completion. To inspect a fresh `sb-drain` trace in GTKWave, run:
```bash
make -C verif run TEST_DIR=sb-bmarks TEST=sb-drain TRACE=1
gtkwave verif/Sim/sb-drain.vcd verif/wf_signals/test_signals.gtkw &
```

### Step 4 (4:00 – 5:00) — Synthesis & OpenSTA Timing Proof
Show the [synthesis comparison](../visuals/03_stage2_vs_stage4_synthesis_screenshot.png) and display the live OpenSTA summary & critical path right from the repo:
```bash
cat synthesis/stage4_synth_results/stage4_synth_summary.md
sed -n '35,72p;131,133p' synthesis/stage4_synth_results/sb_depth_8.timing.rpt
```
- **What to point out:** Stage 2 (`461,007 µm²`, `27.93 ns`) → Stage 4 no-SB (`569,832 µm²`, `43.72 ns`) → Stage 4 depth-8 (`612,551 µm²`, `39.37 ns`, `+7.50%` area, `0` latches), and show the live OpenSTA critical path launching from `_118250_` (`memory1.ram.dmem_pipe[39]`, `23.56 ns` Q-pin delay) into `_122817_` (`main_memory[123][0]` `DE` pin) — proving the 1 KiB flop-mapped RAM, not the store buffer, sets $f_{\max}$.
