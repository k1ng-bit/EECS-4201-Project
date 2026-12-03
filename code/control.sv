
/*
 * Module: control
 *
 * Description:
 * Decodes RV32I instructions and generates the control signals.
 * FENCE is identified separately for the hazard unit.
 */

`include "constants.svh"

module control #(
    parameter int DWIDTH = 32
)(
    input  logic [DWIDTH-1:0] insn_i,
    input  logic [6:0] opcode_i,
    input  logic [6:0] funct7_i,
    input  logic [2:0] funct3_i,

    output logic pcsel_o,
    output logic immsel_o,
    output logic regwren_o,
    output logic rs1sel_o,
    output logic rs2sel_o,
    output logic memren_o,
    output logic memwren_o,
    output logic [1:0] wbsel_o,
    output logic [3:0] alusel_o,
    output logic is_fence_o
);

    // Decode R-type register-register ALU instructions.
    function automatic logic [3:0] decode_r_alu(
        input logic [2:0] funct3,
        input logic [6:0] funct7
    );
        begin
            case (funct3)
                `F3_ADD:
                    decode_r_alu = (funct7 == `F7_SUB) ?
                                   `ALU_SUB :
                                   ((funct7 == `F7_ADD) ?
                                   `ALU_ADD : `ALU_NOP);

                `F3_XOR:
                    decode_r_alu = (funct7 == `F7_ADD) ?
                                   `ALU_XOR : `ALU_NOP;

                `F3_OR:
                    decode_r_alu = (funct7 == `F7_ADD) ?
                                   `ALU_OR : `ALU_NOP;

                `F3_AND:
                    decode_r_alu = (funct7 == `F7_ADD) ?
                                   `ALU_AND : `ALU_NOP;

                `F3_SLEFT:
                    decode_r_alu = (funct7 == `F7_SLL) ?
                                   `ALU_SLL : `ALU_NOP;

                `F3_SRIGHT:
                    decode_r_alu = (funct7 == `F7_SRA) ?
                                   `ALU_SRA :
                                   ((funct7 == `F7_SRL) ?
                                   `ALU_SRL : `ALU_NOP);

                `F3_SLT:
                    decode_r_alu = (funct7 == `F7_ADD) ?
                                   `ALU_SLT : `ALU_NOP;

                `F3_SLTU:
                    decode_r_alu = (funct7 == `F7_ADD) ?
                                   `ALU_SLTU : `ALU_NOP;

                default:
                    decode_r_alu = `ALU_NOP;
            endcase
        end
    endfunction

    // Decode I-type immediate ALU instructions.
    function automatic logic [3:0] decode_i_alu(
        input logic [2:0] funct3,
        input logic [6:0] funct7
    );
        begin
            case (funct3)
                `F3_ADD:   decode_i_alu = `ALU_ADD;
                `F3_XOR:   decode_i_alu = `ALU_XOR;
                `F3_OR:    decode_i_alu = `ALU_OR;
                `F3_AND:   decode_i_alu = `ALU_AND;
                `F3_SLT:   decode_i_alu = `ALU_SLT;
                `F3_SLTU:  decode_i_alu = `ALU_SLTU;

                `F3_SLEFT:
                    decode_i_alu = (funct7 == `F7_SLL) ?
                                   `ALU_SLL : `ALU_NOP;

                `F3_SRIGHT:
                    decode_i_alu = (funct7 == `F7_SRA) ?
                                   `ALU_SRA :
                                   ((funct7 == `F7_SRL) ?
                                   `ALU_SRL : `ALU_NOP);

                default:
                    decode_i_alu = `ALU_NOP;
            endcase
        end
    endfunction

    // Select the ALU operation for each instruction class.
    function automatic logic [3:0] decode_alu(
        input logic [6:0] opcode,
        input logic [2:0] funct3,
        input logic [6:0] funct7
    );
        begin
            case (opcode)
                `R_TYPE: decode_alu = decode_r_alu(funct3, funct7);
                `I_TYPE: decode_alu = decode_i_alu(funct3, funct7);

                `I_TYPE_L,
                `I_TYPE_JALR,
                `S_TYPE,
                `B_TYPE,
                `J_TYPE,
                `U_TYPE_AUIPC,
                `U_TYPE_LUI: decode_alu = `ALU_ADD;

                default: decode_alu = `ALU_NOP;
            endcase
        end
    endfunction

    // Select the ALU operation.
    assign alusel_o = decode_alu(opcode_i, funct3_i, funct7_i);

    // Register write enable.
    assign regwren_o =
        (opcode_i == `R_TYPE)      ||
        (opcode_i == `I_TYPE)      ||
        (opcode_i == `I_TYPE_L)    ||
        (opcode_i == `I_TYPE_JALR) ||
        (opcode_i == `J_TYPE)      ||
        (opcode_i == `U_TYPE_LUI)  ||
        (opcode_i == `U_TYPE_AUIPC);

    // Register source select signals.
    assign rs1sel_o =
        (opcode_i == `R_TYPE)      ||
        (opcode_i == `I_TYPE)      ||
        (opcode_i == `I_TYPE_L)    ||
        (opcode_i == `I_TYPE_JALR) ||
        (opcode_i == `S_TYPE)      ||
        (opcode_i == `B_TYPE);

    assign rs2sel_o =
        (opcode_i == `R_TYPE) ||
        (opcode_i == `S_TYPE) ||
        (opcode_i == `B_TYPE);

    // Memory and immediate controls.
    assign memren_o  = (opcode_i == `I_TYPE_L);
    assign memwren_o = (opcode_i == `S_TYPE);
    assign immsel_o  = (opcode_i != `R_TYPE);

    // PC selection: jumps redirect the PC.
    assign pcsel_o =
        (opcode_i == `J_TYPE) ||
        (opcode_i == `I_TYPE_JALR);

    // FENCE is handled by the hazard unit.
    assign is_fence_o =
        (opcode_i == `MISC_MEM) &&
        (funct3_i == `F3_FENCE);

    // Writeback source selection.
    assign wbsel_o =
        (opcode_i == `I_TYPE_L) ? `WB_MEM :
        ((opcode_i == `J_TYPE || opcode_i == `I_TYPE_JALR) ? `WB_PC4 :
        (opcode_i == `U_TYPE_LUI) ? `WB_IMM : `WB_ALU);

endmodule : control
