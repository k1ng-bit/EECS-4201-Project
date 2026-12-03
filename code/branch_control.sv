
/*
 * Module: branch_control
 * Description: Branch comparison logic.
 * Generates equality and less-than signals for branch instructions.
 */
`include "constants.svh"

module branch_control #(
    parameter int DWIDTH = 32
)(
    input logic [6:0] opcode_i,
    input logic [2:0] funct3_i,
    input logic [DWIDTH-1:0] rs1_i,
    input logic [DWIDTH-1:0] rs2_i,

    output logic breq_o,
    output logic brlt_o
);

    logic is_branch;
    logic is_unsigned;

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
