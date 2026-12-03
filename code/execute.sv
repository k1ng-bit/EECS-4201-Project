
/*
 * Module: alu (execute stage)
 *
 * Description:
 * RV32I execute-stage ALU and branch decision logic.
 * Maps to Lecture-6 datapath signals: ALUSel (alusel_i), BrEq (breq),
 * BrLt (brlt), and branch taken resolution (brtaken_o).
 *
 * TODO: Add support for RV32M multiply/divide operations as a future extension.
 * TODO: Share the branch target adder with the main ALU adder to reduce area.
 */
`include "constants.svh"

module alu #(
    parameter int DWIDTH = 32,   // data path width in bits
    parameter int AWIDTH = 32    // instruction address width in bits
)(
    input  logic [AWIDTH-1:0] pc_i,      // PC of the instruction in EX
    input  logic [DWIDTH-1:0] rs1_i,     // source operand 1 (ASel input)
    input  logic [DWIDTH-1:0] rs2_i,     // source operand 2 (BSel input)
    input  logic [2:0]        funct3_i,  // funct3 field for branch condition
    input  logic [6:0]        funct7_i,  // funct7 field (reserved for extensions)
    input  logic [6:0]        opcode_i,  // opcode field for address/branch selection
    input  logic [DWIDTH-1:0] imm_i,     // sign-extended immediate from igen
    input  logic [3:0]        alusel_i,  // Lecture-6 ALUSel operation code
    output logic [DWIDTH-1:0] res_o,     // ALU result or branch/jump target
    output logic              brtaken_o  // 1 when a B-type branch is taken
);

    logic breq;   // Lecture-6 BrEq: 1 when rs1_i == rs2_i
    logic brlt;   // Lecture-6 BrLt: 1 when rs1_i < rs2_i (signed or unsigned)

    branch_control #(.DWIDTH(DWIDTH)) bc (
        .opcode_i(opcode_i),
        .funct3_i(funct3_i),
        .rs1_i(rs1_i),
        .rs2_i(rs2_i),
        .breq_o(breq),
        .brlt_o(brlt)
    );

    function automatic logic branch_taken(
        input logic [6:0] opcode,
        input logic [2:0] funct3,
        input logic equal,
        input logic less
    );
        case (opcode)
            `B_TYPE: begin
                case (funct3)
                    `F3_BEQ:  branch_taken = equal;
                    `F3_BNE:  branch_taken = !equal;
                    `F3_BLT,
                    `F3_BLTU: branch_taken = less;
                    `F3_BGE,
                    `F3_BGEU: branch_taken = !less;
                    default:  branch_taken = 1'b0;
                endcase
            end
            default: branch_taken = 1'b0;
        endcase
    endfunction

    function automatic logic [DWIDTH-1:0] alu_result(
        input logic [3:0] sel,
        input logic [6:0] opcode,
        input logic [AWIDTH-1:0] pc,
        input logic [DWIDTH-1:0] a,
        input logic [DWIDTH-1:0] b,
        input logic [DWIDTH-1:0] imm
    );
        case (sel)
            `ALU_ADD: begin
                if ((opcode == `B_TYPE) ||
                    (opcode == `J_TYPE) ||
                    (opcode == `U_TYPE_AUIPC))
                    alu_result = pc + imm;
                else if (opcode == `I_TYPE_JALR)
                    alu_result = (a + imm) & JALR_TARGET_MASK;
                else
                    alu_result = a + b;
            end
            `ALU_SUB:  alu_result = a - b;
            `ALU_AND:  alu_result = a & b;
            `ALU_OR:   alu_result = a | b;
            `ALU_XOR:  alu_result = a ^ b;
            `ALU_SLL:  alu_result = a << b[4:0];
            `ALU_SRL:  alu_result = a >> b[4:0];
            `ALU_SRA:  alu_result = $signed(a) >>> b[4:0];
            `ALU_SLT:  alu_result = {{(DWIDTH-1){1'b0}}, ($signed(a) < $signed(b))};
            `ALU_SLTU: alu_result = {{(DWIDTH-1){1'b0}}, (a < b)};
            default:   alu_result = '0;
        endcase
    endfunction

    assign brtaken_o = branch_taken(
        opcode_i, funct3_i, breq, brlt
    );

    assign res_o = alu_result(
        alusel_i, opcode_i, pc_i, rs1_i, rs2_i, imm_i
    );

endmodule : alu
