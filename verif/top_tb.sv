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

   reg is_program = 0;   // the program's final return (ret) has been fetched

   logic [DWIDTH-1:0] first_test_register, second_test_register;

   assign first_test_register  = hut.register_file1.x[1];
   assign second_test_register = hut.register_file1.x[15];

   //---------- Program end and the drain ----------//
   // The program ends when an ecall reaches WB (result in x1), or at main's final
   // return (result in x15). An ecall counts only once it reaches WB: one fetched
   // after a taken branch is on the wrong path and is squashed. From the end on the
   // fetched instruction is held at a NOP, so nothing after the end runs. After
   // PIPELINE_CYCLES the result register is checked. Then the bench waits until every
   // store has been written to memory (milestone feedback: drain the SB after the
   // program ends), so the total cycles include the drain.
   localparam int PIPELINE_CYCLES = 5;              // cycles for the last instructions to reach WB
   localparam logic [31:0] ECALL = 32'h00000073;    // ecall
   localparam logic [31:0] RET   = 32'h00008067;    // jalr x0, 0(x1)

   logic end_seen     = 0;   // the program has ended
   logic end_by_ecall = 0;   // 1 = it ended at an ecall, 0 = at the final return
   int   end_delay    = 0;   // cycles left before the result register is checked
   logic checked      = 0;   // the result register has been checked
   logic passed       = 0;   // the result register said "pass"
   int   drain_cycles = 0;   // cycles spent waiting for stores after the check
   logic drained;            // every store is in memory and no request is in flight
   logic ecall_fetched = 0;  // an ecall has been fetched (perhaps on a wrong path)
   logic [31:0] ecall_pc;    // PC of the most recently fetched ecall

   assign drained = hut.m_sb_empty && hut.memory1.mem_idle;

   always_ff @(negedge clk) begin : ecall_watch
      if (hut.f_insn_ready && hut.f_insn == ECALL) begin
         ecall_fetched <= 1;
         ecall_pc      <= hut.f_pc;
      end
   end

   always_ff @(negedge clk) begin : program_end
      if (hut.f_insn == RET) is_program <= 1;
      if (!end_seen && ecall_fetched && hut.wb_wb1.pc_i == ecall_pc) begin
         end_seen <= 1;  end_by_ecall <= 1;  end_delay <= PIPELINE_CYCLES;
      end else if (!end_seen && is_program
                   && (hut.register_file1.x[2] == 32'h01000000 + `MEM_DEPTH)) begin
         end_seen <= 1;  end_by_ecall <= 0;  end_delay <= PIPELINE_CYCLES;
      end else if (end_seen && !checked) begin
         if (end_delay > 1) end_delay <= end_delay - 1;
         else begin
            checked <= 1;
            passed  <= end_by_ecall ? (first_test_register == 1) : (second_test_register == 1);
         end
      end
   end

   // Holds the fetched instruction at a NOP once the program has ended.
   initial begin
      wait (end_seen);
      force hut.f_insn = `NOP;
   end

   always_ff @(negedge clk) begin : program_drain
      if (checked) begin
         if (drained) finish_run();
         else         drain_cycles <= drain_cycles + 1;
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
         $display("========== Simulation TIMEOUT!!! ==========");
         $finish;
      end
   end

   //---------- Memory check: every store the program made is in memory ----------//
   // Each store is recorded when it leaves MEM, in program order. After the drain the
   // recorded bytes must be in main memory, which shows the SB wrote every store.
   logic [31:0] stored_word [int];   // word index -> value the program last wrote
   logic [3:0]  stored_be   [int];   // word index -> bytes the program wrote

   always @(posedge clk) begin : record_stores
      if (!rst && !end_seen && hut.x_m_memwren && hut.m_data_ready)
         record_store(int'(hut.memory1.mem_address >> 2), hut.memory1.store_value,
                      hut.memory1.store_be);
   end

   task automatic record_store(input int w, input logic [31:0] value, input logic [3:0] be);
      logic [31:0] v = (stored_word.exists(w) != 0) ? stored_word[w] : '0;
      for (int b = 0; b < 4; b++)
         if (be[b]) v[b*8 +: 8] = value[b*8 +: 8];
      stored_word[w] = v;
      stored_be[w]   = ((stored_be.exists(w) != 0) ? stored_be[w] : 4'b0) | be;
   endtask

   // Returns the number of recorded words whose bytes are not in memory.
   function automatic int check_memory();
      int bad = 0;
      foreach (stored_word[w]) begin
         logic [31:0] mask = {{8{stored_be[w][3]}}, {8{stored_be[w][2]}},
                              {8{stored_be[w][1]}}, {8{stored_be[w][0]}}};
         if ((hut.memory1.ram.main_memory[w] & mask) != (stored_word[w] & mask)) begin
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
      $display("========== Simulation Completed! ==========");
      if (passed && bad == 0) begin
         $display("Test Passed");
         print_metrics();
      end else begin
         $display("Test Failed");
      end
      $display("========== Terminating Simulation after the drain ==========");
      $finish;
   endtask

   int total_cycles = 0;
   int insn_exe = 0;
   int stalls = 0;
   int squashes = 0;
   real cpi = 0.0;

   `ifdef HAS_STALL_SIGNAL
      `define GET_STALL (hut.stall)
   `else
      `define GET_STALL (0)
   `endif
   `ifdef HAS_FLUSH_SIGNAL
      `define GET_FLUSH (hut.flush)
   `else
      `define GET_FLUSH (0)
   `endif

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
      if (hut.x_m_memwren && hut.memory1.sb_full) sb_full_stalls++;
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
      st_alloc   = hut.x_m_memwren && !hut.memory1.sb_full && !hut.memory1.sb.sb_merged;
      st_merge   = hut.memory1.sb.sb_merged;
      st_full    = hut.x_m_memwren && hut.memory1.sb_full;
      ld_fwd     = hut.memory1.sb_forward;
      ld_part    = hut.memory1.sb_partial;
      sb_send    = hut.memory1.sb_send_accepted;
      sb_done    = hut.memory1.dmem_wdone;
      fence_st   = hut.c_is_fence && !hut.m_sb_empty;
      draining   = checked && !drained;
      active_evt = st_alloc || st_merge || ld_fwd || sb_send || sb_done;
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
         if (fence_st) $write(" FENCE_WAIT");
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
      $system("date");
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
         if (!checked && hut.wb_wb1.pc_i != '0) begin   // the NOPs of the drain do not count
            insn_exe++;
         end
         count_stall_causes();
      end
   end

   function automatic void print_metrics();

      // Calculate CPI after cycle sync
      if ((total_cycles - stalls - squashes) > 0) begin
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
