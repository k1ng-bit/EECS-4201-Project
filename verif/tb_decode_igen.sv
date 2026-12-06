
`timescale 1ns/1ps
`include "constants.svh"

module tb_decode_igen;

    localparam int DWIDTH = 32;
    localparam int AWIDTH = 32;

    logic [31:0] insn, pc;
    logic [31:0] pc_out, insn_out, imm;
    logic [6:0] opcode, funct7;
    logic [4:0] rd, rs1, rs2, shamt;
    logic [2:0] funct3;

    int errors = 0;
    int checks = 0;

    decode #(.DWIDTH(DWIDTH), .AWIDTH(AWIDTH)) dec (
        .insn_i(insn), .pc_i(pc),
        .pc_o(pc_out), .insn_o(insn_out),
        .opcode_o(opcode), .rd_o(rd),
        .rs1_o(rs1), .rs2_o(rs2),
        .funct7_o(funct7), .funct3_o(funct3),
        .shamt_o(shamt), .imm_o(imm)
    );

    task automatic check(input string name, input logic condition);
        checks++;
        if (condition !== 1'b1) begin
            errors++;
            $display("FAIL: %s instruction=%h", name, insn);
        end
    endtask

    task automatic drive(input logic [31:0] value);
        insn = value;
        #1;
    endtask

    task automatic check_imm(input string name, input logic [31:0] instruction, input int offset);
        drive(instruction);
        check(name, $signed(imm) == offset);
    endtask

    initial begin
        pc = 32'h1000;
        insn = 0;

        // R-type field extraction.
        drive(32'h003100B3);
        check("R opcode", opcode == `R_TYPE);
        check("R rd", rd == 5'd1);
        check("R rs1", rs1 == 5'd2);
        check("R rs2", rs2 == 5'd3);
        check("R funct3", funct3 == 3'b000);
        check("R funct7", funct7 == 7'b0000000);
        check("R immediate default", imm == 32'd0);

        // I-type positive immediate.
        drive(32'h00710093);
        check("I rd", rd == 5'd1);
        check("I rs1", rs1 == 5'd2);
        check("I immediate positive", imm == 32'd7);

        // I-type negative immediate.
        drive(32'hFFF10093);
        check("I immediate negative", imm == 32'hFFFFFFFF);

        // S-type immediate.
        drive(32'h00312023);
        check("S rs1", rs1 == 5'd2);
        check("S rs2", rs2 == 5'd3);
        check("S immediate", imm == 32'd0);

        // B-type immediate.
        drive(32'h00310063);
        check("B immediate zero", imm == 32'd0);

        drive(32'hFE310FE3);
        check("B negative immediate", $signed(imm) == -2);

        // U-type LUI immediate.
        drive(32'h123450B7);
        check("U LUI immediate", imm == 32'h12345000);
        check("U LUI rd", rd == 5'd1);
        check("U LUI rs1 zero", rs1 == 5'd0);

        // U-type AUIPC immediate.
        drive(32'hFFFFF097);
        check("U AUIPC immediate", imm == 32'hFFFFF000);

        // J-type immediate.
        drive(32'h008000EF);
        check("J immediate", imm == 32'd8);
        check("J rd", rd == 5'd1);
        check("J rs1 zero", rs1 == 5'd0);

        // J-type negative immediate.
        drive(32'hFFDFF0EF);
        check("J negative immediate", $signed(imm) == -4);

        // Extremes and isolated shuffled bits distinguish B/J immediate permutations.
        check_imm("I min", 32'h80010093, -2048);
        check_imm("I max", 32'h7FF10093, 2047);
        check_imm("S min", 32'h80312023, -2048);
        check_imm("S max", 32'h7E312FA3, 2047);
        check_imm("B min", 32'h80310063, -4096);
        check_imm("B max", 32'h7E310FE3, 4094);
        check_imm("B bit 11", 32'h003100E3, 2048);
        check_imm("J min", 32'h800000EF, -1048576);
        check_imm("J max", 32'h7FFFF0EF, 1048574);
        check_imm("J bit 11", 32'h001000EF, 2048);

        // Shift amount extraction.
        drive(32'h01F11093);
        check("I shift amount", shamt == 5'd31);

        // PC and instruction passthrough.
        check("PC passthrough", pc_out == pc);
        check("Instruction passthrough", insn_out == insn);

        // Unsupported opcode.
        drive(32'h0000007F);
        check("Unknown immediate zero", imm == 32'd0);

        $display("-------------------------------");
        $display("Checks: %0d Errors: %0d", checks, errors);

        if (errors == 0) begin
            $display("Test Passed");
            $finish;
        end else begin
            $display("Test Failed");
            $fatal(1, "tb_decode_igen failed");
        end
    end

endmodule
