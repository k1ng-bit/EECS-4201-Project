
/*
 * Module: igen
 *
 * Description:
 * RV32I immediate generator (Lecture-6 ImmGen / ImmSel). Extracts and
 * sign-extends I, S, B, U, and J immediates from the 32-bit instruction.
 *
 * TODO: Add compressed instruction immediate formats if RV32C is added.
 */
`include "constants.svh"

module igen #(
    parameter int DWIDTH = XLEN    // immediate width in bits
)(
    input  logic [OPCODE_W-1:0]        opcode_i,  // instruction opcode (selects format)
    input  logic [DWIDTH-1:0] insn_i,    // full 32-bit instruction word
    output logic [DWIDTH-1:0] imm_o      // sign-extended immediate output
);

    function automatic logic [DWIDTH-1:0] decode_imm(
        input logic [OPCODE_W-1:0] opcode,
        input logic [DWIDTH-1:0] insn
    );
        begin
            case (opcode)
                `I_TYPE, `I_TYPE_L, `I_TYPE_JALR:
                    decode_imm = {{20{insn[31]}}, insn[31:20]};
                `S_TYPE:
                    decode_imm = {{20{insn[31]}}, insn[31:25], insn[11:7]};
                `B_TYPE:
                    decode_imm = {{19{insn[31]}}, insn[31], insn[7],
                                  insn[30:25], insn[11:8], 1'b0};
                `U_TYPE_LUI, `U_TYPE_AUIPC:
                    decode_imm = {insn[31:12], 12'b0};
                `J_TYPE:
                    decode_imm = {{11{insn[31]}}, insn[31], insn[19:12],
                                  insn[20], insn[30:21], 1'b0};
                default: decode_imm = '0;
            endcase
        end
    endfunction

    // Generate the immediate from the instruction format.
    assign imm_o = decode_imm(opcode_i, insn_i);

endmodule : igen
