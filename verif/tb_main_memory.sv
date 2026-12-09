/*
 * Testbench: tb_main_memory
 *
 * Description: Self-checking unit testbench for main_memory, run at three
 *   (fetch, data) latency settings: (1, 1), (2, 4) and (1, 50).
 *   A reference model keeps a queue of the requests memory has taken, each with
 *   the cycle it must finish in, and a copy of the array. Every cycle the model
 *   says whether a read or a write finishes, the word a read must return, and
 *   whether the pipeline is idle; the RTL must agree. The directed cases also
 *   state their expected values by hand, so a wrong model cannot hide a wrong
 *   memory.
 *
 * Test cases, grouped by rubric category:
 *   Trivial
 *     T1  A fetch returns the program word FETCH_LAT cycles after the PC moves.
 *     T2  One write, then one read of the same word; each finishes DATA_LAT
 *         cycles after memory takes it.
 *   Corner
 *     C1  A request every cycle: one finishes every cycle, in the order taken.
 *     C2  A read sent the cycle after a write to the same word sees the new value.
 *     C3  A one-byte write leaves the other bytes of the word unchanged.
 *     C4  DATA_LAT requests in flight at once: idle only after the last finishes.
 *     C5  A fetch outside memory returns INSN_OUT_OF_RANGE.
 *   Invalid
 *     I1  Reset with requests in flight drops them, and memory takes nothing
 *         while reset is held.
 *     I2  A write with no byte enables changes nothing.
 *     I3  A write outside memory is ignored, and a read outside memory returns 0.
 *   Non-trivial sequences
 *     S1  Seeded random reads and writes against the model.
 *
 * Prints PASS or FAIL per case, then "Test Passed" or "Test Failed".
 * TODO: add an SB-side bench that drives memory.sv, to check the port order and
 *       the send, accepted and done pulses together.
 */

`timescale 1ns/1ps

// A small memory keeps the bench fast; the program image is the first sample program.
`ifndef MEM_DEPTH
  `define MEM_DEPTH 4096
`endif
`ifndef MEM_PATH
  `define MEM_PATH "tests/sample-bmarks/test1.x"
`endif
`include "constants.svh"

// One run of the whole suite at one (fetch, data) latency setting.
module mm_test #(
    parameter int FETCH_LAT = 1,      // cycles from a new PC to its instruction
    parameter int DATA_LAT  = 1,      // cycles from a data request to its result
    parameter int SEED      = 1,      // seed of the random sequence
    parameter int RANDOM_CYCLES = 2000
)(
    input  logic clk,     // clock, from the top
    input  logic start,   // 1 = begin this run
    output logic done,    // 1 = this run finished
    output int   errors   // failed checks in this run
);

    localparam int MEM_BYTES = `MEM_DEPTH;
    localparam int MEM_WORDS = MEM_BYTES / 4;
    localparam logic [31:0] BASE = MEM_BASE_ADDR;

    // A request memory has taken, waiting to finish.
    typedef struct {
        int          due;     // cycle it finishes in
        logic        write;   // 1 = write
        logic [31:0] addr;    // base-relative byte address
        logic [31:0] wdata;   // write data
        logic [3:0]  be;      // byte enables of a write
    } pending_t;

    //---------- Device under test ----------//
    logic        rst;          // asynchronous reset
    logic [31:0] pc;           // instruction address
    logic        insn_taken;   // the PC moved this cycle
    logic        insn_ready;   // the instruction has arrived
    logic [31:0] insn;         // the instruction
    logic        req_valid;    // a data request this cycle
    logic        req_write;    // 1 = write
    logic [31:0] req_addr;     // base-relative byte address
    logic [31:0] req_wdata;    // write data
    logic [3:0]  req_be;       // byte enables
    logic        req_ready;    // memory takes the request
    logic        rvalid;       // a read finished
    logic [31:0] rdata;        // its word
    logic        wdone;        // a write finished
    logic        idle;         // nothing in the pipeline

    main_memory #(.AWIDTH(32), .DWIDTH(32), .BASE_ADDR(BASE),
                  .FETCH_LAT(FETCH_LAT), .DATA_LAT(DATA_LAT)) dut (
        .clk(clk), .rst(rst),
        .pc_i(pc), .insnen_i(1'b1), .insn_taken_i(insn_taken),
        .insn_ready_o(insn_ready), .insn_o(insn),
        .dmem_req_valid_i(req_valid), .dmem_req_write_i(req_write),
        .dmem_req_addr_i(req_addr), .dmem_req_wdata_i(req_wdata), .dmem_req_be_i(req_be),
        .dmem_req_ready_o(req_ready),
        .dmem_rvalid_o(rvalid), .dmem_rdata_o(rdata), .dmem_wdone_o(wdone), .dmem_idle_o(idle)
    );

    //---------- Testbench state ----------//
    logic [31:0] image [0:MEM_WORDS-1];          // the program image, as loaded into memory
    logic [31:0] model [0:MEM_WORDS-1];  // reference copy of the array
    pending_t    pending [$];            // requests taken and not yet finished
    int          cyc;                    // cycle number
    int          checks;                 // checks done in this run
    int          case_errors;            // errors when the current case started
    string       case_name;              // name of the current case
    logic [31:0] last_read;              // word returned by the most recent read
    logic [31:0] rng;                    // random state (never 0)
    int          reads, writes;          // requests finished in the random run

    //---------- Helpers ----------//
    function automatic logic [31:0] next_random();
        rng = rng ^ (rng << 13);
        rng = rng ^ (rng >> 17);
        rng = rng ^ (rng << 5);
        return rng;
    endfunction

    function automatic logic [31:0] model_read(input logic [31:0] addr);
        return ((addr >> 2) < MEM_WORDS) ? model[addr >> 2] : '0;
    endfunction

    task automatic model_write(input pending_t p);
        if ((p.addr >> 2) < MEM_WORDS)
            for (int b = 0; b < 4; b++)
                if (p.be[b]) model[p.addr >> 2][b*8 +: 8] = p.wdata[b*8 +: 8];
    endtask

    task automatic check(input string what, input logic ok);
        checks++;
        if (!ok) begin
            errors++;
            $display("  mismatch: %s (case %s, cycle %0d)", what, case_name, cyc);
        end
    endtask

    task automatic begin_case(input string name);
        case_name   = name;
        case_errors = errors;
    endtask

    task automatic end_case();
        if (errors == case_errors) $display("PASS: %s", case_name);
        else                       $display("FAIL: %s", case_name);
    endtask

    // One clock cycle. The request is driven just after an edge; this cycle's
    // outputs are checked against the model; then the cycle ends.
    task automatic step(input logic v, input logic w, input logic [31:0] a,
                        input logic [31:0] d, input logic [3:0] be);
        logic exp_r, exp_w;
        req_valid = v;  req_write = w;  req_addr = a;  req_wdata = d;  req_be = be;
        #1;
        exp_r = 1'b0;  exp_w = 1'b0;
        check("idle flag", idle === (pending.size() == 0));
        if (pending.size() > 0 && pending[0].due == cyc) begin
            pending_t p = pending.pop_front();
            if (p.write) begin
                exp_w = 1'b1;
                model_write(p);   // the array changes on the edge that ends this cycle
                writes++;
            end else begin
                exp_r = 1'b1;
                check("read data", rdata === model_read(p.addr));
                last_read = rdata;
                reads++;
            end
        end
        check("read valid", rvalid === exp_r);
        check("write done", wdone === exp_w);
        check("ready", req_ready === !rst);
        if (v && req_ready) begin
            pending_t taken;   // the request memory takes this cycle
            taken.due = cyc + DATA_LAT;  taken.write = w;  taken.addr = a;
            taken.wdata = d;             taken.be = be;
            pending.push_back(taken);
        end
        @(posedge clk);
        #1;
        cyc++;
    endtask

    task automatic idle_step();
        step(1'b0, 1'b0, '0, '0, '0);
    endtask

    task automatic write(input logic [31:0] a, input logic [31:0] d, input logic [3:0] be);
        step(1'b1, 1'b1, a, d, be);
    endtask

    task automatic read(input logic [31:0] a);
        step(1'b1, 1'b0, a, '0, '0);
    endtask

    // Waits until every request has finished.
    task automatic drain();
        while (pending.size() > 0) idle_step();
    endtask

    // Moves the PC like the core does and checks the fetched word.
    task automatic fetch_check(input logic [31:0] new_pc, input logic [31:0] want);
        insn_taken = 1'b1;
        idle_step();                        // the core moves the PC at the end of this cycle
        insn_taken = 1'b0;
        pc = new_pc;
        for (int k = 0; k < FETCH_LAT; k++) begin
            check("fetch not ready yet", insn_ready === 1'b0);
            idle_step();
        end
        check("fetch ready after FETCH_LAT cycles", insn_ready === 1'b1);
        check("fetched word", insn === want);
    endtask

    //---------- The test sequence ----------//
    initial begin
        string image_path;
        if (!$value$plusargs("MEM_PATH=%s", image_path)) image_path = `MEM_PATH;
        done = 1'b0;  errors = 0;  checks = 0;  cyc = 0;  rng = 32'(SEED);
        reads = 0;  writes = 0;
        rst = 1'b1;  pc = BASE;  insn_taken = 1'b0;
        req_valid = 1'b0;  req_write = 1'b0;  req_addr = '0;  req_wdata = '0;  req_be = '0;
        foreach (image[i]) image[i] = '0;
        $readmemh(image_path, image);
        foreach (model[i]) model[i] = image[i];
        wait (start);
        $display("---- main memory, fetch %0d, data %0d ----", FETCH_LAT, DATA_LAT);
        @(posedge clk);
        #1 rst = 1'b0;

        //--- Trivial ---
        begin_case("T1  a fetch returns the program word FETCH_LAT cycles after the PC moves");
        for (int k = 0; k < 4; k++) fetch_check(BASE + 32'(4 * k), image[k]);
        end_case();

        begin_case("T2  one write, then one read of the same word, each DATA_LAT cycles");
        write(32'h100, 32'hCAFE_F00D, 4'b1111);
        drain();
        read(32'h100);
        drain();
        check("read returns the written word", last_read === 32'hCAFE_F00D);
        end_case();

        //--- Corner ---
        // Alternate requests without idle cycles to keep the data pipeline occupied.
        begin_case("C1  a request every cycle finishes every cycle, in order");
        for (int k = 0; k < 2 * DATA_LAT + 3; k++) begin
            if (k % 2 == 0) write(32'h200 + 32'(4 * k), 32'(1000 + k), 4'b1111);
            else            read(32'h200 + 32'(4 * (k - 1)));
        end
        drain();
        end_case();

        // Follow a write with a read before the write has left the pipeline.
        begin_case("C2  a read sent right after a write to the same word sees the new value");
        write(32'h300, 32'h1234_5678, 4'b1111);
        read(32'h300);
        drain();
        check("read after write", last_read === 32'h1234_5678);
        end_case();

        begin_case("C3  a one-byte write leaves the other bytes unchanged");
        write(32'h304, 32'h1122_3344, 4'b1111);
        write(32'h304, 32'h00AA_0000, 4'b0100);
        read(32'h304);
        drain();
        check("byte lane 2 only", last_read === 32'h11AA_3344);
        end_case();

        begin_case("C4  DATA_LAT requests in flight: idle only after the last one");
        for (int k = 0; k < DATA_LAT; k++) read(32'h200);
        check("busy while requests are in flight", idle === 1'b0);
        drain();
        check("idle once every request finished", idle === 1'b1);
        end_case();

        begin_case("C5  a fetch outside memory returns INSN_OUT_OF_RANGE");
        fetch_check(BASE + 32'(MEM_BYTES), INSN_OUT_OF_RANGE);
        fetch_check(32'hFFFF_FFFC, INSN_OUT_OF_RANGE);
        fetch_check(32'hFFFF_FFFF, INSN_OUT_OF_RANGE);
        fetch_check(BASE, image[0]);
        end_case();

        //--- Invalid ---
        // Reset between edges while writes are still in flight.
        begin_case("I1  reset drops requests in flight and memory takes nothing during reset");
        write(32'h400, 32'hDEAD_0001, 4'b1111);
        write(32'h404, 32'hDEAD_0002, 4'b1111);
        #0 rst = 1'b1;                       // asynchronous: between edges
        pending.delete();                    // the dropped writes never reach the array
        repeat (3) write(32'h408, 32'hDEAD_0003, 4'b1111);   // not taken while reset is held
        rst = 1'b0;
        repeat (DATA_LAT + 2) idle_step();   // nothing may finish
        fetch_check(BASE, image[0]);
        read(32'h304);
        drain();
        check("committed data survived reset", last_read === 32'h11AA_3344);
        read(32'h404);
        drain();
        check("last in-flight write was cancelled", last_read === image[32'h404 >> 2]);
        read(32'h400);
        drain();
        check("a dropped write left the word alone", last_read === model_read(32'h400));
        read(32'h408);
        drain();
        check("a write during reset left the word alone", last_read === model_read(32'h408));
        end_case();

        begin_case("I2  a write with no byte enables changes nothing");
        write(32'h304, 32'hFFFF_FFFF, 4'b0000);
        read(32'h304);
        drain();
        check("word unchanged", last_read === 32'h11AA_3344);
        end_case();

        begin_case("I3  a write outside memory is ignored, a read outside memory returns 0");
        write(32'(MEM_BYTES), 32'h5555_5555, 4'b1111);
        read(32'(MEM_BYTES));
        drain();
        check("read outside memory", last_read === 32'h0);
        read(32'(MEM_BYTES - 4));
        drain();
        check("last word still readable", last_read === model_read(32'(MEM_BYTES - 4)));
        end_case();

        //--- Non-trivial sequences ---
        // Exercise a repeatable mix of reads, writes, idle cycles and invalid addresses.
        begin_case("S1  seeded random reads and writes against the model");
        reads = 0;  writes = 0;
        repeat (RANDOM_CYCLES) begin
            logic [31:0] r;   // random bits for this cycle
            logic [31:0] a;   // request address
            r = next_random();
            a = (r[7:4] == 4'hF) ? 32'(MEM_BYTES) + {28'b0, r[9:8], 2'b00}   // sometimes outside memory
                                 : {22'b0, r[13:6], 2'b00};                  // one of 256 words
            if (r[2:0] < 3'd5) step(1'b1, r[3], a, next_random(), r[20:17]);
            else               idle_step();
        end
        drain();
        check("the random run read and wrote", reads > 0 && writes > 0);
        $display("  random run: seed %0d, %0d cycles, %0d reads, %0d writes", SEED, RANDOM_CYCLES, reads, writes);
        end_case();

        $display("  fetch %0d, data %0d: %0d checks, %0d errors", FETCH_LAT, DATA_LAT, checks, errors);
        done = 1'b1;
    end

endmodule : mm_test

// Runs the suite at three latency settings, one after the other.
module tb_main_memory;

    localparam int HALF_CYCLE = 5;           // half the clock period, in ns
    localparam int WATCHDOG   = 50_000_000;  // bounded run time, in ns

    logic       clk = 1'b0;                  // clock
    logic [2:0] start = '0;                  // start of each run
    logic [2:0] done;                        // end of each run
    int         errors_a, errors_b, errors_c;

    always #HALF_CYCLE clk = ~clk;

    // Run the same checks at three fetch/data latency settings.
    mm_test #(.FETCH_LAT(1), .DATA_LAT(1),  .SEED(11)) run_a (.clk(clk), .start(start[0]), .done(done[0]), .errors(errors_a));
    mm_test #(.FETCH_LAT(2), .DATA_LAT(4),  .SEED(22)) run_b (.clk(clk), .start(start[1]), .done(done[1]), .errors(errors_b));
    mm_test #(.FETCH_LAT(1), .DATA_LAT(50), .SEED(33)) run_c (.clk(clk), .start(start[2]), .done(done[2]), .errors(errors_c));

    initial begin
        start[0] = 1'b1;  wait (done[0]);
        start[1] = 1'b1;  wait (done[1]);
        start[2] = 1'b1;  wait (done[2]);
        $display("Errors at (1,1), (2,4), (1,50): %0d, %0d, %0d", errors_a, errors_b, errors_c);
        if (errors_a + errors_b + errors_c == 0) begin
            $display("Test Passed");
            $finish;
        end else begin
            $display("Test Failed");
            $fatal(1, "tb_main_memory: check(s) failed");
        end
    end

    // Stops a run that never finishes.
    initial begin
        #WATCHDOG;
        $display("Simulation TIMEOUT");
        $fatal(1, "tb_main_memory: watchdog expired");
    end

endmodule : tb_main_memory
