# Stage 4: store buffer (SB) with load forwarding and tag matching

Owner: Daksh (`code/store_buffer.sv`, `verif/tb_store_buffer.sv`, `docs/store_buffer.md`, CI).
For the full Stage 4 performance measurements (pipelined memory, drain counted, merging on vs. off, depth sweep, and Amdahl analysis), see [results.md](results.md).
The milestone numbers from 2026-11-24 remain in [store_buffer_results.csv](store_buffer_results.csv) as history.

## Design (lec13 slide 65 & lec10 slides 10, 47–52)

The store buffer (SB) sits between the MEM stage and the data port of main memory. It holds stores only (`SB_DEPTH = 8` entries by default, power of two from 2 to 16) and supports **load forwarding** and **store merging (tag matching)**:

```text
 IF -> F/D -> ID -> D/X -> EX -> X/M -> MEM -> M/W -> WB
  |                                     |  ^
  | fetch port                          |  | load data: forwarded word, or read from memory
  |       store allocate / merge (st_*) v  | load search (youngest matching entry, == per slot)
  |                               +----------------------------------------+
  |                               | store buffer (circular FIFO, DEPTH=8)  |
  |                               |  sb_head  --->  sb_send  --->  sb_tail |
  |                               |  [  in-flight  ] [   unsent   ] [free] |
  |                               +----------------------------------------+
  |                                      ^               | send_* (oldest unsent)
  |                                      | write_done_i  | send_accepted_i
  v                                      |               v
 +------------------------------------------------------------------------+
 | main memory: 1-cycle fetch port | pipelined data port (DATA_LAT = 50)  |
 |                                 | loads first; SB sends when port free |
 +------------------------------------------------------------------------+
```

### Three-pointer store lifecycle

1. **Allocate or merge (`st_*`):**
   - A store in MEM searches all valid entries for the same word-aligned address (the tag).
   - If `SB_MERGE = 1` and the **youngest** matching entry is still **unsent** (`age >= sb_inflight`), the store **merges** into it: byte enables are ORed (`old.be | new.be`), and the incoming store's active byte lanes overwrite those lanes in the entry. A merging store needs no free slot, so it is accepted even when the SB is full (`full_o = 0`), and `sb_merged` pulses for the benchmark counter.
   - If a store merges into the entry currently offered at `sb_send`, `send_valid_o` is held low for that cycle so memory never accepts a half-updated entry.
   - Otherwise, the store allocates a new entry at `sb_tail` (unless the SB is full, in which case `full_o = 1` stalls MEM). A sent entry is never modified because memory already holds its value.
2. **Send (`send_*`, `send_accepted_i`):**
   - `send_valid_o` is asserted whenever an unsent entry exists (`sb_count != sb_inflight`) and is not being merged into on that cycle.
   - When the data port is free (no load read taking priority), memory accepts the entry at `sb_send` and pulses `send_accepted_i`, advancing `sb_send` and incrementing `sb_inflight`.
3. **Done (`write_done_i`):**
   - `DATA_LATENCY` cycles later, memory finishes writing the oldest in-flight store and pulses `write_done_i`.
   - The SB frees the entry at `sb_head`, advancing `sb_head` and decrementing both `sb_count` and `sb_inflight`.
   - Keeping each store until `write_done_i` allows loads to forward from in-flight writes and ensures `empty_o = 1` means every store has reached memory (fully drained).

### Load search (`ld_*`)

Every valid entry (sent or unsent) compares its word address with `ld_address_i` and checks byte-enable overlap. The youngest overlapping store determines the outcome:
- **Full coverage:** `ld_forward_o = 1`, returning `ld_value_o` directly without reading memory.
- **Partial coverage:** `ld_partial_o = 1`, interlocking MEM until that store completes (`write_done_i`) and leaves the SB.
- **No overlap:** `memory.sv` issues a data-memory read.

## Drain handshake timeline (annotated)

For a 3-store burst (`S0`, `S1`, `S2`) entering an empty SB with pipelined memory (`DATA_LATENCY = 50`):

```text
Cycle       :  t0   t1   t2   t3   t4  ... t51  t52  t53
---------------------------------------------------------
st_valid_i  :  1    1    1    0    0        0    0    0
  (store)      S0   S1   S2
send_valid_o:  0    1    1    1    0        0    0    0
send_accept :  0    1    1    1    0        0    0    0
  (sent)            S0   S1   S2
write_done_i:  0    0    0    0    0        1    1    1
  (freed)                                   S0   S1   S2
sb_count    :  0 -> 1 -> 2 -> 3 -> 3  ...   3 -> 2 -> 1 -> 0
sb_inflight :  0 -> 0 -> 1 -> 2 -> 3  ...   3 -> 2 -> 1 -> 0
empty_o     :  1    0    0    0    0        0    0    0    1 (drained)
```

- **t0–t2 (Allocate):** `S0`, `S1`, `S2` allocate at `sb_tail` one per cycle with zero store stalls.
- **t1–t3 (Send):** Memory accepts one store per cycle (`send_accepted_i`), advancing `sb_send` and moving each store into the in-flight region (`sb_inflight`: 0 → 3).
- **t4–t50 (In flight):** All 3 stores travel through the 50-stage memory pipeline. Loads to those words still forward from the SB; `empty_o` remains 0 so FENCE and end-of-program drain wait.
- **t51–t53 (Done / Drain):** `write_done_i` pulses in order for `S0`, `S1`, `S2`, advancing `sb_head` and freeing each entry. At t53, `sb_count == 0` and `empty_o == 1` — the SB is drained.

A measured post-program drain is available with `sb-drain`. The `SB_TRACE` dump records the final write completion before the check ends. The diagram above illustrates a three-store burst with pre-edge and post-edge values.

## Verification

- `verif/tb_store_buffer.sv` tests depths 2, 4, 8, and 16 with both `MERGE = 0` and `MERGE = 1` (8 configurations) across trivial, corner, invalid, and seeded random sequences (1–50 cycle in-order latency queue + golden memory comparison).
- CI runs `tb_store_buffer` both normally and with `--assert -DSB_SKIP_ILLEGAL` to verify all SVA protocol assertions (`a_count_in_range`, `a_accepted_needs_offer`, `a_done_needs_inflight`, `a_inflight_in_range`, `a_one_access`, `a_store_be`, `a_load_be`, `a_one_result`, `a_merge_or_allocate`).

## Measured demo phases

- fence-phases holds its first FENCE from cycle 9 through the write completion at cycle 61 and releases at cycle 62. The next FENCE releases at cycle 63. The second wait ends with write completion at cycle 172 and release at cycle 173.
- sb-drain records 49 drain cycles after retirement, with the final WRITE_DONE at cycle 61.
- CheckVowel has one real merge and saves 37 cycles against the same build with merging disabled. The sb-merge program has zero merges under default memory timing.

See [results.md](results.md) for hashes, corrected completion counts, full stalls and matched OpenSTA timing.
