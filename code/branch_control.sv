
/*
 * Module: branch_control
 *
 * Description:
 * RV32I branch comparator. Implements Lecture-6 BrUn, BrEq (breq_o), and
 * BrLt (brlt_o) comparison logic for B-type instructions.
 *
 * TODO: Support compressed C.BEQZ / C.BNEZ comparisons if RV32C is added.
 */
`include "constants.svh"

module branch_control #(
    parameter int DWIDTH = XLEN    // operand width in bits
)(
    input  logic [OPCODE_W-1:0]        opcode_i,  // instruction opcode
    input  logic [FUNCT3_W-1:0]        funct3_i,  // funct3 selects signed vs unsigned (BrUn)
    input  logic [DWIDTH-1:0] rs1_i,     // source register 1 value
    input  logic [DWIDTH-1:0] rs2_i,     // source register 2 value

    output logic              breq_o,    // Lecture-6 BrEq: operands are equal
    output logic              brlt_o     // Lecture-6 BrLt: rs1_i < rs2_i
);

    logic is_branch;    // 1 when instruction is a B-type branch
    logic is_unsigned;  // Lecture-6 BrUn: 1 for BLTU/BGEU unsigned compare

    assign is_branch = (opcode_i == `B_TYPE);

    assign is_unsigned =
        (funct3_i == `F3_BLTU) ||
        (funct3_i == `F3_BGEU);

    assign breq_o = is_branch && (rs1_i == rs2_i);

    assign brlt_o = is_branch &&
        (is_unsigned
            ? (rs1_i < rs2_i)
            : ($signed(rs1_i) < $signed(rs2_i)));

endmodule : branch_control
