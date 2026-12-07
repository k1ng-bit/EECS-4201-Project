`include "constants.svh"

`timescale 1ns/1ps

// Bounded run time in cycles. With 50-cycle data memory a program without the SB
// takes several times longer than at latency 1, so the default is generous.
`ifndef TIMEOUT
  `define TIMEOUT 32'd1000000
`endif

`ifndef RESET_CYCLES
  `define RESET_CYCLES 2
`endif


module top_tb;

   logic clk = 0;
   logic rst = 1;
   always #1 clk = ~clk;

   localparam int DWIDTH = 32;
   localparam int AWIDTH = 32;

   rv_core #(
      .AWIDTH(AWIDTH),
      .DWIDTH(DWIDTH)
   ) hut (
      .clk(clk),
      .reset(rst)
   );

   localparam bit ALLOW_MAIN_RETURN = 1;
   `include "program_completion.svh"
   `include "fence_checks.svh"

   int drain_cycles = 0;

   always @(negedge clk) begin : program_drain
      if (!rst && retired_end != NO_END) begin
         if (drained) finish_run();
         else drain_cycles++;
      end
   end

   // Borrowed from clockgen.sv
   integer counter = 0;
   always_ff @(posedge clk) begin
      counter <= counter + 1;
      if (counter < `RESET_CYCLES) begin
         rst <= 1;
      end else begin
         rst <= 0;
      end
      if (counter >= `TIMEOUT) begin
         $fatal(1, "top_tb timed out");
      end
   end

   //---------- Memory check: every store the program made is in memory ----------//
   // Each store is recorded when it leaves MEM, in program order. After the drain the
   // recorded bytes must be in main memory, which shows the SB wrote every store.
   logic [31:0] stored_word [int];   // word index -> value the program last wrote
   logic [3:0]  stored_be   [int];   // word index -> bytes the program wrote

   // Decode architectural byte lanes from the raw X/M operation, independently
   // of the formatter, SB forwarding and data-port payload.
   always @(posedge clk) begin : record_stores
      if (!rst && hut.x_m_memwren && hut.m_data_ready) begin
         int bytes, w, lane;
         logic [31:0] addr;
         addr = hut.x_m_alu_res;
         bytes = hut.x_m_funct3 <= 2 ? (1 << hut.x_m_funct3) : 0;
         if (bytes > 0 && addr >= MEM_BASE_ADDR &&
             (addr - MEM_BASE_ADDR) <= ($size(hut.memory1.ram.main_memory)*4 - bytes) &&
             (addr & (bytes-1)) == 0) begin
            w = int'((addr - MEM_BASE_ADDR) >> 2);
            lane = int'(addr[1:0]);
            if (stored_be.exists(w) == 0) begin
               stored_be[w] = '0;
               stored_word[w] = '0;
            end
            for (int b = 0; b < bytes; b++) begin
               stored_word[w][8*(lane+b) +: 8] = hut.x_m_rs2data[8*b +: 8];
               stored_be[w][lane+b] = 1;
            end
         end
      end
   end

   // Returns the number of recorded words whose bytes are not in memory.
   function automatic int check_memory();
      int bad = 0;
      foreach (stored_word[w]) begin
         logic [31:0] mask = {{8{stored_be[w][3]}}, {8{stored_be[w][2]}},
                              {8{stored_be[w][1]}}, {8{stored_be[w][0]}}};
         if ((hut.memory1.ram.main_memory[w] & mask) !== (stored_word[w] & mask)) begin
            bad++;
            if (bad <= 5)
               $display("Memory check: word %0d holds 0x%08h, expected 0x%08h (mask 0x%08h)",
                        w, hut.memory1.ram.main_memory[w], stored_word[w], mask);
         end
      end
      $display("Memory check : %0d words stored, %0d wrong", stored_word.num(), bad);
      return bad;
   endfunction

   // Reports the result after the drain and stops the simulation.
   task automatic finish_run();
      int bad = check_memory();
      logic [31:0] signature = retired_end == ECALL_END ? hut.register_file1.x[1]
                                                       : hut.register_file1.x[10];
      check_fence_coverage();
      if (signature !== 1 || bad != 0)
         $fatal(1, "Program failed: %s = 0x%08h, wrong memory words = %0d",
                retired_end == ECALL_END ? "x1" : "a0", signature, bad);
      if (retired_end == ECALL_END) $display("Completion          : ECALL/x1");
      else $display("Completion          : RET/a0");
      $display("Test Passed");
      print_metrics();
      $finish;
   endtask

   int total_cycles = 0;
   int insn_exe = 0;
   int stalls = 0;
   int squashes = 0;
   real cpi = 0.0;

   //---------- Stall-cause counters for the store buffer (SB) measurements ----------//
   // Each counts cycles after reset, except the ones marked "events".
   // Probes read rv_core wires and memory.sv signals, not hazard-unit ports, so they
   // work on a core without the SB and survive a rename of the hazard unit's ports.
   int store_stalls      = 0; // a store in MEM waits: for its write without the SB, for a free entry with it
   int store_only_stalls = 0; // a store waits while the next instruction is already fetched
                              // (the time an SB can save: Amdahl's f)
   int load_stalls       = 0; // a load in MEM waits for its data
   int mem_writes        = 0; // events: memory finished a write
`ifndef NO_STORE_BUFFER
   int sb_full_stalls    = 0; // a store waits because every SB entry is in use
   int sb_partial_stalls = 0; // a load waits on a partial match until the older store is written
   int sb_forwards       = 0; // events: a load took its value from the SB
   int sb_merges         = 0; // events: a store merged into an unsent SB entry
   int sb_sends          = 0; // events: memory accepted a store from the SB
   int sb_peak_count     = 0; // most stores held in the SB at once
`endif

   // Adds this cycle's stall causes to the counters.
   task automatic count_stall_causes();
      if (hut.x_m_memwren && !hut.m_data_ready) begin
         store_stalls++;
         if (hut.f_insn_ready) store_only_stalls++;
      end
      if (hut.x_m_memren && !hut.m_data_ready) load_stalls++;
      if (hut.memory1.dmem_wdone) mem_writes++;
`ifndef NO_STORE_BUFFER
      if (hut.memory1.store_access && hut.memory1.sb_full) sb_full_stalls++;
      if (hut.memory1.sb_partial) sb_partial_stalls++;
      if (hut.memory1.sb_forward) sb_forwards++;
      if (hut.memory1.sb.sb_merged) sb_merges++;
      if (hut.memory1.sb_send_accepted) sb_sends++;
      if (int'(hut.memory1.sb.sb_count) > sb_peak_count) sb_peak_count = int'(hut.memory1.sb.sb_count);
`ifdef SB_TRACE
      trace_sb_cycle();
`endif
`endif
   endtask

`ifdef SB_TRACE
`ifndef NO_STORE_BUFFER
   logic sb_trace_hdr  = 0;
   logic sb_prev_wait  = 0;
   int   sb_wait_count = 0;

   // Prints a compact cycle-by-cycle timing dump of store buffer and FENCE activity.
   // Enable at build time with DEFINES="SB_TRACE" for live demos.
   task automatic trace_sb_cycle();
      logic st_alloc, st_merge, st_full, ld_fwd, ld_part, sb_send, sb_done, fence_st, draining;
      logic active_evt, wait_only;
      st_alloc   = hut.memory1.sb.sb_allocate;
      st_merge   = hut.memory1.sb.sb_merged;
      st_full    = hut.memory1.store_access && hut.memory1.sb_full;
      ld_fwd     = hut.memory1.sb_forward;
      ld_part    = hut.memory1.sb_partial;
      sb_send    = hut.memory1.sb_send_accepted;
      sb_done    = hut.memory1.dmem_wdone;
      fence_st   = fence_should_wait && hut.f_d_stall && !hut.pc_en;
      draining   = retired_end != NO_END && !drained;
      active_evt = st_alloc || st_merge || ld_fwd || sb_send || sb_done || fence_advances;
      wait_only  = !active_evt && (st_full || ld_part || fence_st || draining);

      if (wait_only && sb_prev_wait) begin
         sb_wait_count++;
         return;
      end
      if (sb_wait_count > 0) begin
         $display("  ... |   (%0d wait cycles omitted)", sb_wait_count);
         sb_wait_count = 0;
      end
      sb_prev_wait = wait_only;

      if (active_evt || wait_only) begin
         if (!sb_trace_hdr) begin
            sb_trace_hdr = 1;
            $display("  cyc |    x_m_pc | cnt/inf | E F | events");
            $display("------+-----------+---------+-----+----------------------------------------------");
         end
         $write("%5d | %08h  |  %2d/%2d  | %0d %0d |",
                total_cycles, hut.x_m_pc,
                int'(hut.memory1.sb.sb_count), int'(hut.memory1.sb.sb_inflight),
                hut.m_sb_empty, hut.memory1.sb_full);
         if (st_alloc) $write(" ALLOC(a=%06h,be=%b,v=%08h)", hut.memory1.mem_address[23:0], hut.memory1.store_be, hut.memory1.store_value);
         if (st_merge) $write(" MERGE(a=%06h,be=%b,v=%08h)", hut.memory1.mem_address[23:0], hut.memory1.store_be, hut.memory1.store_value);
         if (st_full)  $write(" FULL_STALL");
         if (ld_fwd)   $write(" FWD(a=%06h->%08h)", hut.memory1.mem_address[23:0], hut.memory1.sb.ld_value_o);
         if (ld_part)  $write(" PARTIAL_INTERLOCK(a=%06h)", hut.memory1.mem_address[23:0]);
         if (sb_send)  $write(" SEND_ACC(a=%06h)", hut.memory1.sb_send_address[23:0]);
         if (sb_done)  $write(" WRITE_DONE");
         if (fence_st) $write(" FENCE_WAIT(id=%08h)", hut.f_d_pc);
         if (fence_advances) $write(" FENCE_RELEASE(id=%08h)", hut.f_d_pc);
         if (draining) $write(" DRAIN");
         $display("");
      end
   endtask
`endif
`endif

   // Prints the stall-cause counters (called by print_metrics).
   task automatic print_stall_causes();
      $display("Instructions        : %0d", insn_exe);
      $display("Drain cycles        : %0d", drain_cycles);
      $display("Store stalls        : %0d", store_stalls);
      $display("Store-only stalls   : %0d", store_only_stalls);
      $display("Load stalls         : %0d", load_stalls);
      $display("Memory writes       : %0d", mem_writes);
`ifndef NO_STORE_BUFFER
      $display("SB full stalls      : %0d", sb_full_stalls);
      $display("SB partial stalls   : %0d", sb_partial_stalls);
      $display("SB forwards         : %0d", sb_forwards);
      $display("SB merges           : %0d", sb_merges);
      $display("SB stores sent      : %0d", sb_sends);
      $display("SB peak count       : %0d", sb_peak_count);
`endif
   endtask

initial begin
`ifndef NO_WAVES  // -DNO_WAVES skips the waveform, for long slow-memory runs
      $dumpfile("top_tb.vcd");
      $dumpvars(0, top_tb);
`endif
      wait (!rst);
      forever begin
         @(posedge clk);

         total_cycles++;
         if (hut.flush) begin
            squashes++;
         end
         else if (hut.stall) begin
            stalls++;
         end
         if (retired_end == NO_END && hut.m_w_pc != '0) begin   // the NOPs of the drain do not count
            insn_exe++;
         end
         count_stall_causes();
      end
   end

   function automatic void print_metrics();

      // Calculate CPI after cycle sync
      if (insn_exe > 0) begin
         cpi = real'(total_cycles) / real'(insn_exe);
      end else begin
         cpi = 0.0;
      end

      $display("\n===========================================");
      $display("       PIPELINE PERFORMANCE METRICS       ");
      $display("===========================================");
      $display("Total Cycles : %0d", total_cycles);
      $display("Stalls       : %0d", stalls);
      $display("Squashes     : %0d", squashes);
      $display("Final CPI    : %0.2f", cpi);
      print_stall_causes();
      $display("===========================================\n");
   endfunction

endmodule: top_tb
