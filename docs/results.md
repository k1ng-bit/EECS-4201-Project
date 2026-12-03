# Stage 4 final results (pipelined memory, drain, forwarding, merging)

Measured 2026-12-03 on `main` (post-merge of PRs #8, #9, #10) in WSL Ubuntu 24.04 with Verilator 5.020. Raw CSV: [results.csv](results.csv).
All runs use the real Stage 4 defaults: `FETCH_LATENCY = 1`, `DATA_LATENCY = 50`, pipelined data memory (one request per cycle, in order), 3-pointer SB (`write_done_i` retirement), and `top_tb.sv` post-program drain + memory verification. Every run passed with `0 wrong` words in memory.

## 1. Store buffer (depth 8, merging on) vs. baseline (`NO_STORE_BUFFER`)

Speedup = $T_{\text{noSB}} / T_{\text{SB}}$. $f = \text{store-only stalls} / T_{\text{noSB}}$ (Amdahl share of the baseline stalled on stores). Amdahl limit $= 1 / (1 - f)$ (best possible speedup from hiding store stalls alone).

| Program | Insn | Cycles (No SB) | Cycles (SB) | CPI (SB) | Speedup | $f$ | Amdahl limit | Forwards | Peak |
|---|---|---|---|---|---|---|---|---|---|
| `test1` | 34 | 734 | 137 | 4.03 | **5.36×** | 0.474 | 1.90× | 5 | 7 |
| `test2` | 42 | 953 | 156 | 3.71 | **6.11×** | 0.418 | 1.72× | 8 | 8 |
| `sb-store-load` | 281 | 2079 | 1280 | 4.56 | **1.62×** | 0.216 | 1.28× | 8 | 4 |
| `sb-burst` | 267 | 2041 | 1245 | 4.66 | **1.64×** | 0.194 | 1.24× | 8 | 8 |
| `sb-burst-compute-b2` | 2456 | 8207 | 7415 | 3.02 | **1.11×** | 0.097 | 1.11× | 0 | 2 |
| `sb-burst-compute-b4` | 2476 | 9139 | 7555 | 3.05 | **1.21×** | 0.173 | 1.21× | 0 | 4 |
| `sb-burst-compute-b8` | 2516 | 11003 | 7835 | 3.11 | **1.40×** | 0.288 | 1.40× | 0 | 8 |
| `sb-burst-compute-b16` | 2596 | 14731 | 8675 | 3.34 | **1.70×** | 0.430 | 1.75× | 0 | 8 |
| `sb-merge` | 522 | 3295 | 2199 | 4.21 | **1.50×** | 0.363 | 1.57× | 1 | 5 |
| `sb-copy` | 687 | 8186 | 4986 | 7.26 | **1.64×** | 0.391 | 1.64× | 0 | 3 |
| `sb-load-heavy` | 797 | 10046 | 8477 | 10.64 | **1.19×** | 0.156 | 1.19× | 0 | 5 |

**Observations:**
- **Store-only programs match Amdahl's Law:** `sb-burst-compute-b2/b4/b8`, `sb-copy`, and `sb-load-heavy` hit the exact $1/(1-f)$ Amdahl limit (1.11×, 1.21×, 1.40×, 1.64×, 1.19×) because they have zero store stalls at depth 8 and zero forwards. `sb-burst-compute-b16` (1.70× vs 1.75×) falls slightly short at depth 8 due to 312 cycles of `SB full stalls` (16-store burst > 8 entries).
- **Forwarding beats the Amdahl limit:** `test1` (5.36× vs 1.90×), `test2` (6.11× vs 1.72×), `sb-store-load` (1.62× vs 1.28×), and `sb-burst` (1.64× vs 1.24×) significantly exceed the store-only Amdahl bound because keeping stores until `write_done_i` lets subsequent loads forward directly from in-flight entries, eliminating 50-cycle memory reads.
- **`sb-store-load` and `sb-merge`:** `sb-store-load` exercises all three load-search outcomes (8 forwards, 51 partial-match interlock cycles, and normal reads).

## 2. Store merging on (`SB_MERGE_EN=1`) vs. off (`SB_MERGE_EN=0`)

| Program | Cycles (`SB_MERGE=1`) | Cycles (`SB_MERGE=0`) | Merges | Writes (`MERGE=1`) | Writes (`MERGE=0`) |
|---|---|---|---|---|---|
| `sb-merge` | 2199 | 2199 | 0 | 24 | 24 |
| `sb-copy` | 4986 | 4986 | 0 | 64 | 64 |
| `test1` | 137 | 137 | 0 | 7 | 7 |
| `test2` | 156 | 156 | 0 | 8 | 8 |

Because the pipelined data port accepts one store per cycle (`send_accepted_i`), a store allocated in cycle $t$ is immediately sent in cycle $t+1$; any store to the same word that arrives ≥ 1 cycle later finds the older entry already in flight (and by rule D3, sent entries are never modified). `tb_store_buffer.sv` verifies merging directly across all depths when memory back-pressure holds an entry unsent.

## 3. Depth sweep: `sb-burst-compute` at `(1, 50)`

Cycles (with `SB full stalls` in parentheses).

| Burst $B$ | No SB | Depth 2 | Depth 4 | Depth 8 | Depth 16 |
|---|---|---|---|---|---|
| 2 | 8207 | 7415 (0) | 7415 (0) | 7415 (0) | 7415 (0) |
| 4 | 9139 | 7931 (384) | 7555 (0) | 7555 (0) | 7555 (0) |
| 8 | 11003 | 8979 (1168) | 8179 (360) | 7835 (0) | 7835 (0) |
| 16 | 14731 | 11075 (2736) | 9443 (1096) | 8675 (312) | **8395 (0)** |

- **Too small ($\text{depth} < B$):** Full-SB stalls appear because stores stay in the SB for ~50 cycles until `write_done_i`.
- **Right size ($\text{depth} \ge B$):** Full-SB stalls drop to 0, and further depth increases add no speedup while adding extra word comparators. Depth 8 eliminates all full-SB stalls on every sample and benchmark except the synthetic 16-store burst.

## 4. Competition C benchmarks (`FETCH_LATENCY = 1`, `DATA_LATENCY = 50`, depth 8)

All 10 provided C competition benchmarks pass on both builds with `0 wrong` words in memory after the drain:

| Program | Insn | Cycles (No SB) | Cycles (SB) | Speedup | Forwards | Merges | Writes (No SB → SB) | Peak |
|---|---|---|---|---|---|---|---|---|
| `SimpleIf` | 42 | 953 | 156 | **6.11×** | 8 | 0 | 8 → 8 | 8 |
| `SimpleAdd` | 34 | 734 | 137 | **5.36×** | 5 | 0 | 7 → 7 | 7 |
| `SwapShift` | 67 | 1959 | 521 | **3.76×** | 13 | 0 | 16 → 16 | 8 |
| `Fibonacci` | 3298 | 74421 | 21190 | **3.51×** | 535 | 0 | 535 → 535 | 7 |
| `Swap` | 61 | 1745 | 505 | **3.46×** | 11 | 0 | 14 → 14 | 8 |
| `SumArray` | 297 | 7863 | 2316 | **3.39×** | 64 | 0 | 47 → 47 | 6 |
| `fact-short` | 728 | 20501 | 7028 | **2.92×** | 107 | 0 | 164 → 164 | 8 |
| `gcd` | 376 | 12931 | 9381 | **1.38×** | 33 | 0 | 38 → 38 | 5 |
| `BubbleSort` | 1371 | 37718 | 30397 | **1.24×** | 31 | 0 | 116 → 116 | 8 |
| `CheckVowel` | 1278 | 25795 | 21653 | **1.19×** | 43 | **1** | **40 → 39** | 8 |

Notably, `CheckVowel` triggers a live tag-matching merge (`SB merges = 1`), reducing total memory writes from 40 to 39.

## 5. SkyWater 130nm synthesis: area, flip-flops, and timing (`synthesis/run_sb_sweep.sh`)

Synthesized with Yosys (`plugin -i slang`) + ABC mapped to `synthesis/sky130nm.lib` (`sky130_fd_sc_hd`). **Zero latches inferred** across every build.

### Full core (`rv_core`) vs. Stage 2 baseline

| Build | Chip Area (µm²) | Flip-Flops | Δ Area vs. No SB | ABC Crit Path | Est. Fmax | Latches |
|---|---:|---:|---:|---:|---:|---:|
| Stage 2 baseline (`full_run.log`) | 461,007.14 | 9,742 | — | 27.93 ns *(OpenSTA)* | 35.80 MHz *(OpenSTA)* | 0 |
| Stage 4 `NO_STORE_BUFFER` (pipelined mem) | 564,913.05 | 13,198 | 0 (baseline) | 4.13 ns | 242.18 MHz | 0 |
| Stage 4 `SB_DEPTH = 2` | 576,671.82 | 13,340 | +11,758.78 (+2.1%) | 4.11 ns | 243.42 MHz | 0 |
| Stage 4 `SB_DEPTH = 4` | 586,479.98 | 13,481 | +21,566.93 (+3.8%) | 4.57 ns | 218.87 MHz | 0 |
| **Stage 4 `SB_DEPTH = 8` (default)** | **610,659.42** | **13,758** | **+45,746.37 (+8.1%)** | **5.35 ns** | **187.04 MHz** | **0** |
| Stage 4 `SB_DEPTH = 16` | 651,288.39 | 14,307 | +86,375.34 (+15.3%) | 6.28 ns | 159.16 MHz | 0 |

### Standalone `store_buffer` (isolated from the 50-stage memory pipeline)

| Module | Chip Area (µm²) | Flip-Flops | ABC Crit Path | Latches |
|---|---:|---:|---:|---:|
| `store_buffer` (`DEPTH = 2`) | 11,674.95 | 143 | 2.30 ns | 0 |
| `store_buffer` (`DEPTH = 4`) | 23,781.56 | 284 | 3.00 ns | 0 |
| **`store_buffer` (`DEPTH = 8`)** | **51,837.22** | **561** | **3.89 ns** | **0** |
| `store_buffer` (`DEPTH = 16`) | 97,509.77 | 1,110 | 5.19 ns | 0 |

**Takeaways for area & clock:**
- **Pipelined memory vs. SB:** Moving from Stage 2 to the 50-stage pipelined memory (`NO_STORE_BUFFER`) adds **+3,456 FFs** (+103,906 µm²). Isolating the SB shows that `SB_DEPTH = 8` itself adds only **561 FFs** and **51,837 µm²** (+8.1% of core area).
- **Scaling with depth:** SB area scales linearly (~70 FFs and ~6,100 µm² per entry for address, data, byte enables, comparator, and mux). Critical path grows with depth (`2.30 → 3.00 → 3.89 → 5.19 ns` standalone; `4.11 → 4.57 → 5.35 → 6.28 ns` in `rv_core`) due to the associative load-search comparators, youngest-match priority encoder, and forwarding mux.
- **Why `SB_DEPTH = 8` is the sweet spot:** It eliminates all full-SB stalls on every sample and benchmark (except synthetic 16-store bursts) at +8.1% area, whereas `DEPTH = 16` nearly doubles SB area (+97.5k µm²) and adds +0.93 ns to the critical path.


