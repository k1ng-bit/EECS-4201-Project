
/*
 * Module: decode
 * Description: Decode stage
 */

`include "constants.svh"

module decode #(
    parameter int DWIDTH = 32,
    parameter int AWIDTH = 32
)(
    input logic clk,
    input logic rst,
    input logic [DWIDTH-1:0] insn_i,
    input logic [AWIDTH-1:0] pc_i,

    output logic [AWIDTH-1:0] pc_o,
    output logic [DWIDTH-1:0] insn_o,
    output logic [6:0] opcode_o,
    output logic [4:0] rd_o,
    output logic [4:0] rs1_o,
    output logic [4:0] rs2_o,
    output logic [6:0] funct7_o,
    output logic [2:0] funct3_o,
    output logic [4:0] shamt_o,
    output logic [DWIDTH-1:0] imm_o
);

    // Pass the instruction and program counter forward.
    assign pc_o = pc_i;
    assign insn_o = insn_i;

    // Extract instruction fields.
    assign opcode_o = insn_i[6:0];
    assign funct3_o = insn_i[14:12];
    assign funct7_o = insn_i[31:25];
    assign shamt_o = insn_i[24:20];

    // Extract destination register.
    assign rd_o =
        (opcode_o != `S_TYPE && opcode_o != `B_TYPE)
        ? insn_i[11:7] : 5'd0;

    // Extract source register 1.
    assign rs1_o =
        (opcode_o != `U_TYPE_LUI &&
         opcode_o != `U_TYPE_AUIPC &&
         opcode_o != `J_TYPE)
        ? insn_i[19:15] : 5'd0;

    // Extract source register 2.
    assign rs2_o =
        (opcode_o == `R_TYPE ||
         opcode_o == `S_TYPE ||
         opcode_o == `B_TYPE)
        ? insn_i[24:20] : 5'd0;

    // Generate the immediate based on the instruction format.
    igen #(
        .DWIDTH(DWIDTH)
    ) immediate_generator (
        .opcode_i(opcode_o),
        .insn_i(insn_i),
        .imm_o(imm_o)
    );

endmodule : decode
