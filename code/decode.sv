
/*
 * Module: decode
 *
 * Description:
 * RV32I instruction decode stage. Extracts opcode, register indices
 * (rd, rs1, rs2), funct3, funct7, shift amount, and sign-extended immediate.
 *
 * TODO: Remove unused clk/rst ports once all standalone testbenches drop them.
 * TODO: Add RV32C compressed instruction decompression as a future extension.
 */

`include "constants.svh"

module decode #(
    parameter int DWIDTH = 32,   // data and instruction width in bits
    parameter int AWIDTH = 32    // program counter width in bits
)(
    input  logic              clk,       // clock (unused in combinational decode)
    input  logic              rst,       // reset (unused in combinational decode)
    input  logic [DWIDTH-1:0] insn_i,    // fetched 32-bit instruction
    input  logic [AWIDTH-1:0] pc_i,      // PC of the fetched instruction

    output logic [AWIDTH-1:0] pc_o,      // passthrough PC
    output logic [DWIDTH-1:0] insn_o,    // passthrough instruction
    output logic [6:0]        opcode_o,  // opcode field insn[6:0]
    output logic [4:0]        rd_o,      // destination register index (0 if none)
    output logic [4:0]        rs1_o,     // source register 1 index (0 if unused)
    output logic [4:0]        rs2_o,     // source register 2 index (0 if unused)
    output logic [6:0]        funct7_o,  // funct7 field insn[31:25]
    output logic [2:0]        funct3_o,  // funct3 field insn[14:12]
    output logic [4:0]        shamt_o,   // shift amount insn[24:20]
    output logic [DWIDTH-1:0] imm_o      // sign-extended immediate from igen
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
