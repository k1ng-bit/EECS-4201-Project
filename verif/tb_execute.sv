
`timescale 1ns/1ps
`include "constants.svh"

module tb_execute;

    localparam int DWIDTH = 32;
    localparam int AWIDTH = 32;

    logic [AWIDTH-1:0] pc;
    logic [DWIDTH-1:0] rs1, rs2, imm, result;
    logic [2:0] funct3;
    logic [6:0] funct7, opcode;
    logic [3:0] alusel;
    logic brtaken;

    int errors = 0;
    int checks = 0;

    alu #(.DWIDTH(DWIDTH), .AWIDTH(AWIDTH)) dut (
        .pc_i(pc),
        .rs1_i(rs1),
        .rs2_i(rs2),
        .funct3_i(funct3),
        .funct7_i(funct7),
        .opcode_i(opcode),
        .imm_i(imm),
        .alusel_i(alusel),
        .res_o(result),
        .brtaken_o(brtaken)
    );

    task automatic check_result(
        input string name,
        input logic [31:0] expected
    );
        begin
            #1;
            checks++;
            if (result !== expected) begin
                errors++;
                $display("FAIL %s: expected=%h actual=%h",
                         name, expected, result);
            end
        end
    endtask

    task automatic check_branch(
        input string name,
        input logic expected
    );
        begin
            #1;
            checks++;
            if (brtaken !== expected) begin
                errors++;
                $display("FAIL %s: expected=%b actual=%b",
                         name, expected, brtaken);
            end
        end
    endtask

    initial begin
        pc = 32'h1000;
        rs1 = 32'd10;
        rs2 = 32'd5;
        imm = 32'd4;
        funct3 = 0;
        funct7 = 0;
        opcode = `R_TYPE;

        // Arithmetic operations.
        alusel = `ALU_ADD;
        check_result("ADD", 32'd15);

        alusel = `ALU_SUB;
        check_result("SUB", 32'd5);

        // Logical operations.
        rs1 = 32'hF0F0;
        rs2 = 32'h0FF0;

        alusel = `ALU_AND;
        check_result("AND", 32'h00F0);

        alusel = `ALU_OR;
        check_result("OR", 32'hFFF0);

        alusel = `ALU_XOR;
        check_result("XOR", 32'hFF00);

        // Shift operations.
        rs1 = 32'h00000001;
        rs2 = 32'd0;

        alusel = `ALU_SLL;
        check_result("SLL shift 0", 32'h00000001);

        rs2 = 32'd31;
        check_result("SLL shift 31", 32'h80000000);

        rs1 = 32'h80000000;
        alusel = `ALU_SRL;
        check_result("SRL shift 31", 32'h00000001);

        alusel = `ALU_SRA;
        check_result("SRA shift 31", 32'hFFFFFFFF);

        // Signed and unsigned comparisons.
        rs1 = 32'hFFFFFFFF;
        rs2 = 32'd1;

        alusel = `ALU_SLT;
        check_result("SLT negative less than positive", 32'd1);

        alusel = `ALU_SLTU;
        check_result("SLTU unsigned comparison", 32'd0);

        // Branch equality.
        opcode = `B_TYPE;
        rs1 = 32'd10;
        rs2 = 32'd10;
        funct3 = `F3_BEQ;
        check_branch("BEQ taken", 1'b1);

        funct3 = `F3_BNE;
        check_branch("BNE not taken", 1'b0);

        // Branch inequality.
        rs2 = 32'd11;
        funct3 = `F3_BNE;
        check_branch("BNE taken", 1'b1);

        // Signed branches.
        rs1 = 32'hFFFFFFFF;
        rs2 = 32'd1;
        funct3 = `F3_BLT;
        check_branch("BLT taken", 1'b1);

        funct3 = `F3_BGE;
        check_branch("BGE not taken", 1'b0);

        // Unsigned branches.
        funct3 = `F3_BLTU;
        check_branch("BLTU not taken", 1'b0);

        funct3 = `F3_BGEU;
        check_branch("BGEU taken", 1'b1);

        // Branches must not be taken for non-branch instructions.
        opcode = `R_TYPE;
        check_branch("Non-branch instruction", 1'b0);

        // PC-relative address calculation.
        opcode = `B_TYPE;
        alusel = `ALU_ADD;
        imm = 32'd16;
        check_result("Branch target address", 32'h1010);

        // JALR address calculation and bit-zero clearing.
        opcode = `I_TYPE_JALR;
        rs1 = 32'h1003;
        imm = 32'd4;
        check_result("JALR target address", 32'h1006);

        $display("--------------------------------");
        $display("Checks: %0d Errors: %0d", checks, errors);

        if (errors == 0) begin
            $display("Test Passed");
            $finish;
        end else begin
            $display("Test Failed");
            $fatal(1, "tb_execute failed");
        end
    end

endmodule
