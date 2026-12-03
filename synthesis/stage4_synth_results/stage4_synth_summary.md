# Stage 4 SkyWater 130nm Synthesis & Timing Summary

Timing source: **ABC stime -p (sky130nm.lib)**. Stage 2 baseline (`synthesis/full_run.log`): **461,007.14 um^2**, 9,742 FFs, min period **27.93 ns** (**35.80 MHz**), 0 latches.

## Full Core (`rv_core`)

| Build | Chip Area (um^2) | Flip-Flops | Crit Path | Est. Fmax | Latches |
|---|---|---|---|---|---|
| no_sb_pipelined  | 564913.046400 |   13198 |     4.13 ns |   242.18 MHz | 0 |
| sb_depth_2       | 576671.824000 |   13340 |     4.11 ns |   243.42 MHz | 0 |
| sb_depth_4       | 586479.980800 |   13481 |     4.57 ns |   218.87 MHz | 0 |
| sb_depth_8       | 610659.420800 |   13758 |     5.35 ns |   187.04 MHz | 0 |
| sb_depth_16      | 651288.387200 |   14307 |     6.28 ns |   159.16 MHz | 0 |

## Standalone `store_buffer` (isolated from 50-stage memory pipeline)

| Module | Chip Area (um^2) | Flip-Flops | Crit Path | Latches |
|---|---|---|---|---|
| store_buffer (D= 2) | 11674.947200 |     143 |     2.30 ns | 0 |
| store_buffer (D= 4) | 23781.558400 |     284 |     3.00 ns | 0 |
| store_buffer (D= 8) | 51837.216000 |     561 |     3.89 ns | 0 |
| store_buffer (D=16) | 97509.769600 |    1110 |     5.19 ns | 0 |
