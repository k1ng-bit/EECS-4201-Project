# Stage 4 results: store buffer on a pipelined memory

Measured 2026-12-01 on branch `stage4-memory`, in WSL Ubuntu 24.04 with Verilator 5.020. The raw numbers are in `docs/results.csv`.

**What this run includes and what it doesn't.** These numbers use the new pipelined memory, with today's store buffer, which frees an entry as soon as memory accepts the store. The store-buffer branch (`stage4-store-buffer`) adds two things: it keeps a store until memory says the write is done, and it merges stores to the same word. Both change the forwarding, depth and merge numbers below, so **all of this is rerun after that PR is merged**. Synthesis is not in this file yet.

## Setup

| | |
|---|---|
| **Memory** | Fetch in 1 cycle. Data memory is pipelined: it takes one request per cycle and finishes each one 50 cycles later, in order |
| **SB build** | The store buffer, 8 entries |
| **Baseline build** | `-DNO_STORE_BUFFER`: the same core and memory, but each store waits for its own write |
| **Bench** | `top_tb.sv`. The program ends when its `ecall` reaches WB. The bench then waits until every store is in memory and checks memory. **Total cycles include this drain** |
| **Speedup** | T_baseline / T_SB, using the same program image and bench |
| **Amdahl** | f = cycles a store in MEM waits in the baseline ÷ baseline cycles. The limit 1 / (1 − f) is the best any SB can do by hiding store time alone |

Rerun with `bash verif/sb_measure.sh <sb|base> 1 50 <depth> <dir/test>...`, which prints one CSV row per program.

## Speedup, SB depth 8, fetch 1, data 50

| Program | Baseline cycles | SB cycles | Speedup | f | Amdahl limit | Load stall cycles (baseline → SB) | Forwards |
|---|---:|---:|---:|---:|---:|---|---:|
| `test1` (sample) | 734 | 336 | **2.18×** | 0.477 | 1.91 | 300 → 250 | 1 |
| `test2` (sample) | 953 | 505 | **1.89×** | 0.420 | 1.72 | 450 → 400 | 1 |
| `sb-store-load` | 2,079 | 1,430 | **1.45×** | 0.216 | 1.28 | 750 → 551 | 4 |
| `sb-burst` | 2,041 | 1,645 | **1.24×** | 0.196 | 1.24 | 800 → 800 | 0 |
| `sb-merge` | 3,295 | 2,099 | **1.57×** | 0.364 | 1.57 | 400 → 400 | 0 |
| `sb-copy` (copy loop) | 8,186 | 4,986 | **1.64×** | 0.391 | 1.64 | 3,200 → 3,200 | 0 |
| `sb-load-heavy` | 10,046 | 8,477 | **1.19×** | 0.159 | 1.19 | 6,400 → 6,400 | 0 |
| `sb-burst-compute-b2` | 8,207 | 7,415 | **1.11×** | 0.097 | 1.11 | 100 → 100 | 0 |
| `sb-burst-compute-b4` | 9,139 | 7,555 | **1.21×** | 0.175 | 1.21 | 200 → 200 | 0 |
| `sb-burst-compute-b8` | 11,003 | 7,835 | **1.40×** | 0.291 | 1.41 | 400 → 400 | 0 |
| `sb-burst-compute-b16` | 14,731 | 8,395 | **1.75×** | 0.434 | 1.77 | 800 → 800 | 0 |

Every run passes, in both builds. The memory check finds every stored word in memory.

**What the numbers say:**
- **The SB removes every store stall.** In every SB run the store-stall count is 0, against 350–6,400 cycles in the baseline. A store now costs one cycle in MEM instead of 50.
- **Without forwards, the speedup equals the Amdahl limit.** For example `sb-copy` reaches 1.64× against a limit of 1.64, and `sb-burst-compute-b8` 1.40× against 1.41. Hiding store time is all the SB does there, and it hides all of it.
- **Forwards beat the limit,** because a forwarded load also skips its 50-cycle read, which f doesn't count. `test1` gets 2.18× against a limit of 1.91 from a single forward, which saves 50 cycles. `sb-store-load` gets 1.45× against 1.28 from four forwards, which save 199 load-stall cycles.
- **Load-heavy code gains least.** In `sb-load-heavy`, 6,400 of 10,046 cycles are loads waiting for memory, which an SB can't hide, so the gain stops at 1.19×.
- **There are few forwards today.** Today's SB frees an entry as soon as memory takes the store. With a pipelined memory that happens the cycle after the store arrives, so a later load rarely finds it. Keeping a store until its write is done, in the store-buffer PR, should raise the forward count, especially in `test1`, `test2` and `sb-store-load`.
- **There are no drain cycles today,** for the same reason: by the time the program ends, every store has already left the SB and finished in memory.
- **CPI is at least 2.** Fetch takes 1 cycle, but the next fetch starts only when the PC moves, so each instruction costs at least 2 cycles. Pipelining the fetch is a TODO in `main_memory.sv`.

## Depth sweep: burst-then-compute, fetch 1, data 50

SB cycles. B stores per round, then a compute loop. "Peak" is the most entries ever in use.

| Burst B | Baseline | Depth 2 | Depth 4 | Depth 8 | Depth 16 | Peak |
|---|---:|---:|---:|---:|---:|---:|
| 2 | 8,207 | 7,415 | 7,415 | 7,415 | 7,415 | 1 |
| 4 | 9,139 | 7,555 | 7,555 | 7,555 | 7,555 | 1 |
| 8 | 11,003 | 7,835 | 7,835 | 7,835 | 7,835 | 1 |
| 16 | 14,731 | 8,395 | 8,395 | 8,395 | 8,395 | 1 |

**Depth doesn't matter yet.** With a pipelined memory that takes a store every cycle, and an SB that frees the entry on acceptance, at most one store waits at a time, so the peak is 1 at every depth. Once the SB keeps each store for the 50 cycles of its write, a burst of B stores needs up to B entries. This sweep should then show "too small" (full-SB stalls) and "too big" (no further gain).

## Still to do

- Rerun everything after the store-buffer PR (send pointer and merging), including merging on versus off and the memory writes it saves.
- Synthesis area and timing at depths 2, 4, 8 and 16, run on an EA machine. The 50-stage memory pipeline adds about 3,500 flip-flops, so it gets reported separately from the SB.
