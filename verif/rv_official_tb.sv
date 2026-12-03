
`timescale 1ns/1ps
`include "constants.svh"

`ifndef TIMEOUT
    `define TIMEOUT 32'd10000
`endif

`ifndef RESET_CYCLES
    `define RESET_CYCLES 2
`endif

module rv_official_tb;

    logic clk = 0;
    logic rst = 1;

    localparam int DWIDTH = 32;
    localparam int AWIDTH = 32;
    localparam int PIPELINE_CYCLES = 5;

    always #1 clk = ~clk;

    rv_core #(
        .AWIDTH(AWIDTH),
        .DWIDTH(DWIDTH)
    ) hut (
        .clk(clk),
        .reset(rst)
    );

    logic is_program = 0;

    logic [DWIDTH-1:0] first_test_register;
    logic [DWIDTH-1:0] second_test_register;

    assign first_test_register  = hut.register_file1.x[3];
    assign second_test_register = hut.register_file1.x[3];

    // Delay checking until the instruction reaches writeback.
    int ecall_delay_cnt = 0;
    int program_delay_cnt = 0;

    // Use optional stall and flush signals when available.
`ifdef HAS_STALL_SIGNAL
    `define GET_STALL (hut.stall)
`else
    `define GET_STALL (1'b0)
`endif

`ifdef HAS_FLUSH_SIGNAL
    `define GET_FLUSH (hut.flush)
`else
    `define GET_FLUSH (1'b0)
`endif

    int total_cycles = 0;
    int insn_exe = 0;
    int stalls = 0;
    int squashes = 0;
    real cpi = 0.0;

    // Reset and timeout counter.
    integer counter = 0;

    always_ff @(posedge clk) begin
        counter <= counter + 1;

        if (counter < `RESET_CYCLES)
            rst <= 1'b1;
        else
            rst <= 1'b0;

        if (counter >= `TIMEOUT) begin
            $display("========== Simulation TIMEOUT ==========");
            $fatal(1, "rv_official_tb timed out");
        end
    end

    // Count cycles, stalls, squashes and completed instructions.
    initial begin
        $dumpfile("rv_official_tb.vcd");
        $dumpvars(0, rv_official_tb);

        wait (!rst);

        forever begin
            @(posedge clk);

            total_cycles++;

            if (`GET_FLUSH)
                squashes++;
            else if (`GET_STALL)
                stalls++;

            if (hut.wb_wb1.pc_i != '0)
                insn_exe++;
        end
    end

    // Report performance metrics.
    function automatic void print_metrics();

        if (insn_exe > 0)
            cpi = real'(total_cycles) / real'(insn_exe);
        else
            cpi = 0.0;

        $display("");
        $display("===========================================");
        $display("       PIPELINE PERFORMANCE METRICS");
        $display("===========================================");
        $display("Total Cycles : %0d", total_cycles);
        $display("Instructions : %0d", insn_exe);
        $display("Stalls       : %0d", stalls);
        $display("Squashes     : %0d", squashes);
        $display("Final CPI    : %0.2f", cpi);
        $display("===========================================");
    endfunction

    // Detect program completion and ECALL.
    always_ff @(negedge clk) begin

        if (hut.f_insn == 32'h00000073 &&
            ecall_delay_cnt == 0) begin

            ecall_delay_cnt <= PIPELINE_CYCLES;

        end else if (ecall_delay_cnt > 1) begin

            ecall_delay_cnt <= ecall_delay_cnt - 1;

        end else if (ecall_delay_cnt == 1) begin

            ecall_delay_cnt <= 0;

            $display("========== Simulation Completed by ECALL ==========");

            if (first_test_register == 32'd1) begin
                $display("Test Passed");
                print_metrics();
                $finish;
            end else begin
                $display("Test Failed");
                $fatal(1, "ECALL completion check failed");
            end
        end

        // Detect return instruction.
        if (hut.f_insn == 32'h00008067)
            is_program <= 1'b1;

        // Detect completion of the program.
        if (is_program &&
            hut.register_file1.x[2] == (32'h01000000 + `MEM_DEPTH) &&
            program_delay_cnt == 0) begin

            program_delay_cnt <= PIPELINE_CYCLES;

        end else if (program_delay_cnt > 1) begin

            program_delay_cnt <= program_delay_cnt - 1;

        end else if (program_delay_cnt == 1) begin

            program_delay_cnt <= 0;

            $display("========== Simulation Completed by Program Return ==========");

            if (second_test_register == 32'd1) begin
                $display("Test Passed");
                print_metrics();
                $finish;
            end else begin
                $display("Test Failed");
                $fatal(1, "Program completion check failed");
            end
        end
    end

endmodule : rv_official_tb
