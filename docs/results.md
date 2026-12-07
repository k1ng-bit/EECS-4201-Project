# Stage 4 measured results

Measured on the Stage 4 verification branch with Verilator 5.020, fetch latency 1, data latency 50, 1 MiB simulation RAM and RV32I word images. `Total Cycles` includes retirement and subsequent memory drain. The checker accepts a C program only when its outer return reaches the halt target with `a0 = 1`. ECALL images use their suite signature. Every row has a passing exit status and zero mismatched stored words. The raw rows record canonical little-endian image hashes, completion mode and simulator counters in [results.csv](results.csv).

## Competition images

These ten input images came from the supplied course bundle outside the repository. The runner accepts their `.x` files as external inputs.

| Program | No buffer cycles | Buffered cycles | Speedup | Forwards | Merges | Full-stall cycles |
|---|---:|---:|---:|---:|---:|---:|
| SimpleIf | 948 | 151 | 6.28x | 8 | 0 | 0 |
| SimpleAdd | 729 | 132 | 5.52x | 5 | 0 | 0 |
| SwapShift | 1954 | 516 | 3.79x | 13 | 0 | 9 |
| Fibonacci | 74416 | 21185 | 3.51x | 535 | 0 | 0 |
| Swap | 1740 | 500 | 3.48x | 11 | 0 | 7 |
| SumArray | 7858 | 2311 | 3.40x | 64 | 0 | 0 |
| fact-short | 20496 | 7023 | 2.92x | 107 | 0 | 40 |
| gcd | 12926 | 9376 | 1.38x | 33 | 0 | 0 |
| BubbleSort | 37713 | 30392 | 1.24x | 31 | 0 | 24 |
| CheckVowel | 25790 | 21648 | 1.19x | 43 | 1 | 0 |

`CheckVowel` is the live merge case. With merging disabled it took 21685 cycles and 40 physical writes. With merging enabled it took 21648 cycles and 39 writes. `sb-merge` has zero merges at the default pipelined port timing. The standalone SB bench explicitly holds the send port back to test tag matching.

## Buffered depth sweep

| Burst | No buffer | Depth 2 | Depth 4 | Depth 8 | Depth 16 |
|---|---:|---:|---:|---:|---:|
| 2 | 8202 | 7410 (0) | 7410 (0) | 7410 (0) | 7410 (0) |
| 4 | 9134 | 7926 (384) | 7550 (0) | 7550 (0) | 7550 (0) |
| 8 | 10998 | 8974 (1168) | 8174 (360) | 7830 (0) | 7830 (0) |
| 16 | 14726 | 11070 (2736) | 9438 (1096) | 8670 (312) | 8390 (0) |

Cells show total cycles with full-stall cycles in parentheses. Depth 8 still fills on BubbleSort, fact-short, Swap and SwapShift. The best depth by elapsed time depends on the mapped clock period as well as cycles.

## Program completion and FENCE evidence

The program contract suite exercises wrong-path ECALL, bad C return with x15 set to one, helper returns, younger side effects, a 1,104-word image and a store pending after program retirement. `sb-drain` takes 49 drain cycles, ending after the physical write. `fence-phases` checks held PC and pipeline registers through D/X, X/M and buffer-only waits, redirect priority, consecutive FENCEs and release after write completion. Disconnecting the FENCE input causes a deliberate test failure. The event dump uses `DEFINES=SB_TRACE` and prints FENCE_WAIT, FENCE_RELEASE, SEND_ACC, WRITE_DONE and DRAIN.

## Area and clock

The [mapped synthesis summary](../synthesis/stage4_synth_results/stage4_synth_summary.md) contains OpenSTA minimum periods, limiting paths and FF counts classified from the mapped Liberty cells. The synthesis model maps a 1 KiB unified RAM, while the functional simulation runs a 1 MiB RAM. Stage 2 mapped to 461,007.14 square micrometres with 9,748 FFs and a 27.93 ns OpenSTA minimum period. The current depth-8 core maps to 612,551.24 square micrometres, 13,768 FFs and a 39.37 ns OpenSTA minimum period. The Stage 4 no-buffer core maps to 569,831.51 square micrometres and 13,208 FFs, so the integrated depth-8 increment is 42,719.72 square micrometres and 560 FFs. Both OpenSTA periods use the same 10 ns ideal clock and zero input/output delay assumptions. ABC delay appears separately in the synthesis summary.

Run `bash verif/measure_stage4.sh /path/to/competition_images` to reproduce the full CSV, `python3 verif/test_program_contract.py TOP OFFICIAL` for directed completion and ordering tests, and `bash synthesis/run_sb_sweep.sh` for the mapped summary.
