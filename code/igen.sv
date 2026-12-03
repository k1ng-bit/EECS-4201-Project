
/*
 * Module: igen
 *
 * Description:
 * Generates sign-extended or zero-shifted RV32I immediate values.
 *
 * Supported formats:
 * I-type, S-type, B-type, U-type and J-type.
 */

`include "constants.svh"

module igen #(
    parameter int DWIDTH = 32
)(
    input  logic [6:0]      opcode_i,
    input  logic [DWIDTH-1:0] insn_i,
    output logic [DWIDTH-1:0] imm_o
);

    always_comb begin
        // Default immediate for unsupported instructions.
        imm_o = '0;

        case (opcode_i)

            // I-type: loads, arithmetic immediates and JALR.
            `I_TYPE,
            `I_TYPE_L,
            `I_TYPE_JALR: begin
                imm_o = {{20{insn_i[31]}}, insn_i[31:20]};
            end

            // S-type: store immediate.
            `S_TYPE: begin
                imm_o = {{20{insn_i[31]}},
                         insn_i[31:25],
                         insn_i[11:7]};
            end

            // B-type: branch immediate (two-byte aligned).
            `B_TYPE: begin
                imm_o = {{19{insn_i[31]}},
                         insn_i[31],
                         insn_i[7],
                         insn_i[30:25],
                         insn_i[11:8],
                         1'b0};
            end

            // U-type: LUI and AUIPC.
            `U_TYPE_LUI,
            `U_TYPE_AUIPC: begin
                imm_o = {insn_i[31:12], 12'b0};
            end

            // J-type: JAL immediate (two-byte aligned).
            `J_TYPE: begin
                imm_o = {{11{insn_i[31]}},
                         insn_i[31],
                         insn_i[19:12],
                         insn_i[20],
                         insn_i[30:21],
                         1'b0};
            end

            default: begin
                imm_o = '0;
            end

        endcase
    end

endmodule : igen
