
`timescale 1ns/1ps
`include "constants.svh"

module tb_execute;

    localparam int DWIDTH = 32;
    localparam int AWIDTH = 32;

    logic [AWIDTH-1:0] pc;
    logic [DWIDTH-1:0] rs1, rs2, imm, result;
    logic [2:0] funct3;
    logic [6:0] opcode;
    logic [3:0] alusel;
    logic brtaken;

    int errors = 0;
    int checks = 0;

    alu #(
        .DWIDTH(DWIDTH),
        .AWIDTH(AWIDTH)
    ) dut (
        .pc_i(pc),
        .rs1_i(rs1),
        .rs2_i(rs2),
        .funct3_i(funct3),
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
                $display(
                    "FAIL %s: expected=%h actual=%h",
                    name, expected, result
                );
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
                $display(
                    "FAIL %s: expected=%b actual=%b",
                    name, expected, brtaken
                );
            end
        end
    endtask

    initial begin
        pc = 32'h00001000;
        rs1 = 32'd10;
        rs2 = 32'd5;
        imm = 32'd4;
        funct3 = 3'b000;
        opcode = `R_TYPE;

        // ADD and SUB.
        alusel = `ALU_ADD;
        check_result("ADD", 32'd15);

        alusel = `ALU_SUB;
        check_result("SUB", 32'd5);

        rs1 = 32'hFFFFFFFF;
        rs2 = 32'd1;

        alusel = `ALU_ADD;
        check_result("ADD overflow wraps", 32'd0);

        alusel = `ALU_SUB;
        check_result("SUB negative result", 32'hFFFFFFFE);

        // AND, OR and XOR.
        rs1 = 32'h0000F0F0;
        rs2 = 32'h00000FF0;

        alusel = `ALU_AND;
        check_result("AND", 32'h000000F0);

        alusel = `ALU_OR;
        check_result("OR", 32'h0000FFF0);

        alusel = `ALU_XOR;
        check_result("XOR", 32'h0000FF00);

        // Shift left: boundary shift amounts 0 and 31.
        rs1 = 32'h00000001;
        rs2 = 32'd0;
        alusel = `ALU_SLL;
        check_result("SLL shift 0", 32'h00000001);

        rs2 = 32'd31;
        check_result("SLL shift 31", 32'h80000000);

        // Logical right shift.
        rs1 = 32'h80000000;
        rs2 = 32'd0;
        alusel = `ALU_SRL;
        check_result("SRL shift 0", 32'h80000000);

        rs2 = 32'd31;
        check_result("SRL shift 31", 32'h00000001);

        // Arithmetic right shift preserves the sign bit.
        rs1 = 32'h80000000;
        rs2 = 32'd0;
        alusel = `ALU_SRA;
        check_result("SRA shift 0", 32'h80000000);

        rs2 = 32'd31;
        check_result("SRA negative shift 31", 32'hFFFFFFFF);

        rs1 = 32'h7FFFFFFF;
        rs2 = 32'd31;
        check_result("SRA positive shift 31", 32'h00000000);

        // Signed and unsigned less-than comparisons.
        rs1 = 32'hFFFFFFFF;
        rs2 = 32'd1;

        alusel = `ALU_SLT;
        check_result("SLT negative less than positive", 32'd1);

        alusel = `ALU_SLTU;
        check_result("SLTU unsigned comparison", 32'd0);

        rs1 = 32'h80000000;
        rs2 = 32'h7FFFFFFF;

        alusel = `ALU_SLT;
        check_result("SLT signed minimum", 32'd1);

        alusel = `ALU_SLTU;
        check_result("SLTU high bit set", 32'd0);

        rs1 = 32'd5;
        rs2 = 32'd5;

        alusel = `ALU_SLT;
        check_result("SLT equal operands", 32'd0);

        alusel = `ALU_SLTU;
        check_result("SLTU equal operands", 32'd0);

        // Branch equality and inequality.
        opcode = `B_TYPE;
        rs1 = 32'd10;
        rs2 = 32'd10;

        funct3 = `F3_BEQ;
        check_branch("BEQ taken", 1'b1);

        funct3 = `F3_BNE;
        check_branch("BNE not taken", 1'b0);

        rs2 = 32'd11;
        funct3 = `F3_BNE;
        check_branch("BNE taken", 1'b1);

        funct3 = `F3_BEQ;
        check_branch("BEQ not taken", 1'b0);

        // Signed branch comparisons.
        rs1 = 32'hFFFFFFFF;
        rs2 = 32'd1;

        funct3 = `F3_BLT;
        check_branch("BLT taken", 1'b1);

        funct3 = `F3_BGE;
        check_branch("BGE not taken", 1'b0);

        rs1 = 32'd1;
        rs2 = 32'hFFFFFFFF;

        funct3 = `F3_BLT;
        check_branch("BLT not taken", 1'b0);

        funct3 = `F3_BGE;
        check_branch("BGE taken", 1'b1);

        // Unsigned branch comparisons.
        rs1 = 32'hFFFFFFFF;
        rs2 = 32'd1;

        funct3 = `F3_BLTU;
        check_branch("BLTU not taken", 1'b0);

        funct3 = `F3_BGEU;
        check_branch("BGEU taken", 1'b1);

        rs1 = 32'd1;
        rs2 = 32'hFFFFFFFF;

        funct3 = `F3_BLTU;
        check_branch("BLTU taken", 1'b1);

        funct3 = `F3_BGEU;
        check_branch("BGEU not taken", 1'b0);

        rs1 = 32'h80000000;
        rs2 = 32'h7FFFFFFF;
        funct3 = `F3_BLT;  check_branch("BLT signed min vs max", 1);
        funct3 = `F3_BGE;  check_branch("BGE signed min vs max", 0);
        funct3 = `F3_BLTU; check_branch("BLTU high unsigned half", 0);
        funct3 = `F3_BGEU; check_branch("BGEU high unsigned half", 1);
        rs2 = rs1;
        funct3 = `F3_BLT;  check_branch("BLT equality", 0);
        funct3 = `F3_BGE;  check_branch("BGE equality", 1);
        funct3 = `F3_BLTU; check_branch("BLTU equality", 0);
        funct3 = `F3_BGEU; check_branch("BGEU equality", 1);

        // Branches must not be taken for non-branch instructions.
        opcode = `R_TYPE;
        funct3 = `F3_BEQ;
        check_branch("Non-branch instruction", 1'b0);

        // Branch target address: PC + immediate.
        opcode = `B_TYPE;
        alusel = `ALU_ADD;
        pc = 32'h00001000;
        imm = 32'd16;
        check_result("Branch target address", 32'h00001010);

        // JAL target address: PC + immediate.
        opcode = `J_TYPE;
        pc = 32'h00002000;
        imm = 32'd32;
        check_result("JAL target address", 32'h00002020);

        // AUIPC result: PC + immediate.
        opcode = `U_TYPE_AUIPC;
        pc = 32'h00003000;
        imm = 32'h00012000;
        check_result("AUIPC result", 32'h00015000);

        // JALR target address: (rs1 + immediate) with bit zero cleared.
        opcode = `I_TYPE_JALR;
        rs1 = 32'h00001003;
        imm = 32'd4;
        check_result("JALR target address", 32'h00001006);

        // Unknown ALU selection must produce zero.
        alusel = 4'hF;
        check_result("Unknown ALU selection", 32'd0);

        $display("--------------------------------");
        $display("Checks: %0d Errors: %0d", checks, errors);

        if (errors == 0) begin
            $display("Test Passed");
            $finish;
        end
        else begin
            $display("Test Failed");
            $fatal(1, "tb_execute failed");
        end
    end

endmodule
