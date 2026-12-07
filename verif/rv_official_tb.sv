`timescale 1ns/1ps
`include "constants.svh"
`ifndef TIMEOUT
    `define TIMEOUT 10000
`endif
`ifndef RESET_CYCLES
    `define RESET_CYCLES 2
`endif

module rv_official_tb;
    logic clk = 0;
    logic rst = 1;
    always #1 clk = ~clk;
    rv_core hut (.clk(clk), .reset(rst));

    localparam bit ALLOW_MAIN_RETURN = 0;
    `include "program_completion.svh"

    int cycles = 0, instructions = 0, stalls = 0, squashes = 0;
    initial begin
`ifndef NO_WAVES
        $dumpfile("rv_official_tb.vcd");
        $dumpvars(0, rv_official_tb);
`endif
        repeat (`RESET_CYCLES + 1) @(negedge clk);
        rst = 0;
    end

    always @(posedge clk) begin
        if (!rst) begin
            cycles++;
            if (cycles >= `TIMEOUT) $fatal(1, "rv_official_tb timed out");
            if (hut.flush) squashes++;
            else if (hut.stall) stalls++;
            if (retired_end == NO_END && hut.m_w_pc != '0) instructions++;
        end
    end

    always @(negedge clk) begin
        if (retired_end == ECALL_END && drained) begin
            if (hut.register_file1.x[3] !== 1)
                $fatal(1, "Official test failed: gp = 0x%08h", hut.register_file1.x[3]);
            $display("Test Passed");
            $display("Total Cycles : %0d", cycles);
            $display("Instructions : %0d", instructions);
            $display("Stalls       : %0d", stalls);
            $display("Squashes     : %0d", squashes);
            $display("Final CPI    : %0.2f", real'(cycles)/real'(instructions));
            $finish;
        end
    end
endmodule
