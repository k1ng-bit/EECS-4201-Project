/*
 * Testbench: tb_memory_controller
 *
 * Description: Self-checking unit testbench for memory_controller (combinational).
 *   Directed cases state their expected values by hand. The random run compares
 *   every output with reference functions written from the RV32I load and store
 *   rules (lb, lbu, lh, lhu, lw, sb, sh, sw), not from the RTL.
 *
 * Test cases, grouped by rubric category:
 *   Trivial
 *     T1  lw at offset 0 returns the word; sw at offset 0 writes all four bytes.
 *   Corner
 *     C1  Every load size and sign at every aligned offset, with bytes 0x80 and
 *         0x7f so sign and zero extension differ.
 *     C2  Every store size at every aligned offset: data on the right lanes.
 *     C3  The address is base-relative and word-aligned (offset bits cleared).
 *   Invalid
 *     I1  Neither a load nor a store: every output is zero.
 *     I2  Reset: load data reads as zero.
 *     I3  A store with a funct3 that is not sb, sh or sw enables no byte.
 *   Non-trivial sequences
 *     S1  Seeded random aligned loads and stores against the reference.
 *
 * Prints PASS or FAIL per case, then "Test Passed" or "Test Failed".
 * sb-invalid-access exercises alignment and range at the integrated memory input.
 */

`timescale 1ns/1ps
`include "constants.svh"

module tb_memory_controller;

    localparam logic [31:0] BASE = MEM_BASE_ADDR;   // address of the first byte of memory
    localparam int RANDOM_VECTORS = 5000;           // length of the random run

    //---------- Device under test ----------//
    logic        rst;          // reset
    logic [31:0] addr;         // byte address
    logic [31:0] data;         // store data
    logic [31:0] mem_data;     // word from memory
    logic [2:0]  funct3;       // access size and sign
    logic        ren, wen;     // load, store
    logic [31:0] waddr;        // word-aligned, base-relative address
    logic [31:0] wdata;        // store data on its lanes
    logic [31:0] rdata;        // formatted load data
    logic [3:0]  be;           // store byte enables

    memory_controller #(.AWIDTH(32), .DWIDTH(32), .OWIDTH(2), .BASE_ADDR(BASE)) dut (
        .rst(rst), .addr_i(addr), .data_i(data), .mem_data_i(mem_data),
        .funct3_i(funct3), .memren_i(ren), .memwren_i(wen),
        .waddr_o(waddr), .wdata_o(wdata), .rdata_o(rdata), .byteen_o(be)
    );

    int          errors = 0;       // failed checks
    int          checks = 0;       // checks done
    int          case_errors;      // errors when the current case started
    string       case_name;        // name of the current case
    logic [31:0] rng = 32'd7;      // random state (never 0)

    //---------- Reference functions, from the RV32I rules ----------//
    // The byte at a byte offset of a word.
    function automatic logic [7:0] byte_at(input logic [31:0] w, input int off);
        return w[off*8 +: 8];
    endfunction

    // A load's result: the bytes it reads, sign- or zero-extended.
    function automatic logic [31:0] ref_load(input logic [2:0] f3, input logic [31:0] w, input int off);
        logic [7:0] lo = byte_at(w, off);                         // first byte read
        logic [7:0] hi = (off < 3) ? byte_at(w, off + 1) : 8'h0;  // second byte, for halfwords
        case (f3)
            `F3_LB  : return {{24{lo[7]}}, lo};
            `F3_LBU : return {24'b0, lo};
            `F3_LH  : return {{16{hi[7]}}, hi, lo};
            `F3_LHU : return {16'b0, hi, lo};
            `F3_LW  : return w;
            default : return '0;
        endcase
    endfunction

    // The bytes a store writes.
    function automatic logic [3:0] ref_be(input logic [2:0] f3, input int off);
        case (f3)
            `F3_SB  : return 4'b0001 << off;
            `F3_SH  : return 4'b0011 << off;
            `F3_SW  : return 4'b1111;
            default : return 4'b0000;
        endcase
    endfunction

    // The store data on the lanes it writes (other lanes are not checked).
    function automatic logic [31:0] ref_store_lanes(input logic [2:0] f3, input logic [31:0] d, input int off);
        logic [31:0] w = '0;
        case (f3)
            `F3_SB  : w[off*8 +: 8]   = d[7:0];
            `F3_SH  : w[off*8 +: 16]  = d[15:0];
            `F3_SW  : w               = d;
            default : w               = '0;
        endcase
        return w;
    endfunction

    function automatic logic [31:0] lane_mask(input logic [3:0] m);
        return {{8{m[3]}}, {8{m[2]}}, {8{m[1]}}, {8{m[0]}}};
    endfunction

    function automatic logic [31:0] next_random();
        rng = rng ^ (rng << 13);
        rng = rng ^ (rng >> 17);
        rng = rng ^ (rng << 5);
        return rng;
    endfunction

    //---------- Check tasks ----------//
    task automatic check(input string what, input logic ok);
        checks++;
        if (!ok) begin
            errors++;
            $display("  mismatch: %s (case %s, addr 0x%08h, funct3 %0d)", what, case_name, addr, funct3);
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

    // Applies a load and checks its result against the reference.
    task automatic load(input logic [2:0] f3, input logic [31:0] w, input int off);
        rst = 1'b0;  ren = 1'b1;  wen = 1'b0;  funct3 = f3;  mem_data = w;  data = '0;
        addr = BASE + 32'h40 + 32'(off);
        #1;
        check("load data", rdata === ref_load(f3, w, off));
        check("load writes no byte", be === 4'b0000);
    endtask

    // Applies a store and checks its lanes and byte enables against the reference.
    task automatic store(input logic [2:0] f3, input logic [31:0] d, input int off);
        rst = 1'b0;  ren = 1'b0;  wen = 1'b1;  funct3 = f3;  mem_data = '0;  data = d;
        addr = BASE + 32'h80 + 32'(off);
        #1;
        check("store byte enables", be === ref_be(f3, off));
        check("store lanes", (wdata & lane_mask(be)) === (ref_store_lanes(f3, d, off) & lane_mask(be)));
    endtask

    //---------- The test sequence ----------//
    initial begin
        rst = 1'b0;  ren = 1'b0;  wen = 1'b0;  funct3 = '0;  addr = BASE;  data = '0;  mem_data = '0;

        //--- Trivial ---
        begin_case("T1  lw at offset 0 returns the word; sw at offset 0 writes all four bytes");
        load(`F3_LW, 32'hDEAD_BEEF, 0);
        check("lw by hand", rdata === 32'hDEAD_BEEF);
        store(`F3_SW, 32'h0123_4567, 0);
        check("sw by hand", be === 4'b1111 && wdata === 32'h0123_4567);
        end_case();

        //--- Corner ---
        // Compare signed and unsigned loads from the same byte and halfword lanes.
        begin_case("C1  every load size and sign at every aligned offset");
        // Word bytes, low to high: 0x7f, 0x80, 0xff, 0x01.
        load(`F3_LB,  32'h01FF_807F, 1);  check("lb 0x80 by hand",  rdata === 32'hFFFF_FF80);
        load(`F3_LBU, 32'h01FF_807F, 1);  check("lbu 0x80 by hand", rdata === 32'h0000_0080);
        load(`F3_LB,  32'h01FF_807F, 0);  check("lb 0x7f by hand",  rdata === 32'h0000_007F);
        load(`F3_LH,  32'h01FF_807F, 0);  check("lh 0x807f by hand", rdata === 32'hFFFF_807F);
        load(`F3_LHU, 32'h01FF_807F, 0);  check("lhu 0x807f by hand", rdata === 32'h0000_807F);
        load(`F3_LH,  32'h01FF_807F, 2);  check("lh 0x01ff by hand", rdata === 32'h0000_01FF);
        for (int off = 0; off < 4; off++) begin
            load(`F3_LB,  32'h01FF_807F, off);
            load(`F3_LBU, 32'h01FF_807F, off);
        end
        for (int off = 0; off < 4; off += 2) begin
            load(`F3_LH,  32'h01FF_807F, off);
            load(`F3_LHU, 32'h01FF_807F, off);
        end
        end_case();

        // Check that each store size selects the intended byte lanes.
        begin_case("C2  every store size at every aligned offset");
        store(`F3_SB, 32'h0000_00AB, 3);  check("sb lane 3 by hand", be === 4'b1000 && wdata[31:24] === 8'hAB);
        store(`F3_SH, 32'h0000_CDEF, 2);  check("sh upper half by hand", be === 4'b1100 && wdata[31:16] === 16'hCDEF);
        for (int off = 0; off < 4; off++)     store(`F3_SB, 32'hA5A5_A55A, off);
        for (int off = 0; off < 4; off += 2)  store(`F3_SH, 32'h5AA5_1234, off);
        end_case();

        begin_case("C3  the address is base-relative and word-aligned");
        rst = 1'b0;  ren = 1'b1;  wen = 1'b0;  funct3 = `F3_LW;  addr = BASE + 32'h1236;
        #1;
        check("offset bits cleared", waddr === 32'h1234);
        addr = BASE;
        #1;
        check("the base maps to address 0", waddr === 32'h0);
        end_case();

        //--- Invalid ---
        begin_case("I1  neither a load nor a store: every output is zero");
        rst = 1'b0;  ren = 1'b0;  wen = 1'b0;  funct3 = `F3_SW;  data = 32'hFFFF_FFFF;  mem_data = 32'hFFFF_FFFF;
        #1;
        check("no load data", rdata === '0);
        check("no store data", wdata === '0);
        check("no byte enables", be === 4'b0000);
        end_case();

        begin_case("I2  reset: load data reads as zero");
        rst = 1'b1;  ren = 1'b1;  funct3 = `F3_LW;  mem_data = 32'hFFFF_FFFF;
        #1;
        check("load data in reset", rdata === '0);
        rst = 1'b0;
        end_case();

        // Reserved store widths must leave the write mask empty.
        begin_case("I3  a store with a funct3 that is not sb, sh or sw enables no byte");
        for (int f3 = 3; f3 < 8; f3++) begin
            store(3'(f3), 32'hFFFF_FFFF, 0);
            check("no byte enables", be === 4'b0000);
        end
        end_case();

        begin_case("I4  reserved load widths return zero");
        load(3'b011, '1, 0);
        load(3'b110, '1, 0);
        load(3'b111, '1, 0);
        end_case();

        //--- Non-trivial sequences ---
        // Sample legal widths and offsets with a fixed seed for repeatable checks.
        begin_case("S1  seeded random aligned loads and stores against the reference");
        repeat (RANDOM_VECTORS) begin
            logic [31:0] r;   // random bits for this vector
            logic [2:0]  f3;  // access type
            int          off; // aligned byte offset for the access size
            r   = next_random();
            if (r[0]) begin
                f3  = (r[3:1] % 5 == 0) ? `F3_LB : (r[3:1] % 5 == 1) ? `F3_LBU
                    : (r[3:1] % 5 == 2) ? `F3_LH : (r[3:1] % 5 == 3) ? `F3_LHU : `F3_LW;
                off = (f3 == `F3_LW) ? 0 : (f3 == `F3_LH || f3 == `F3_LHU) ? 2 * int'(r[5]) : int'(r[5:4]);
                load(f3, next_random(), off);
            end else begin
                f3  = (r[2:1] == 2'd0) ? `F3_SB : (r[2:1] == 2'd1) ? `F3_SH : `F3_SW;
                off = (f3 == `F3_SW) ? 0 : (f3 == `F3_SH) ? 2 * int'(r[5]) : int'(r[5:4]);
                store(f3, next_random(), off);
            end
        end
        end_case();

        $display("Checks: %0d, errors: %0d", checks, errors);
        if (errors == 0) begin
            $display("Test Passed");
            $finish;
        end else begin
            $display("Test Failed");
            $fatal(1, "tb_memory_controller: check(s) failed");
        end
    end

endmodule : tb_memory_controller
