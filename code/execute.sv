
/* RV32I execute-stage ALU and branch decision logic. */
`include "constants.svh"

module alu #(
    parameter int DWIDTH = 32,
    parameter int AWIDTH = 32
)(
    input logic [AWIDTH-1:0] pc_i,
    input logic [DWIDTH-1:0] rs1_i,
    input logic [DWIDTH-1:0] rs2_i,
    input logic [2:0] funct3_i,
    input logic [6:0] funct7_i,
    input logic [6:0] opcode_i,
    input logic [DWIDTH-1:0] imm_i,
    input logic [3:0] alusel_i,
    output logic [DWIDTH-1:0] res_o,
    output logic brtaken_o
);

    logic breq, brlt;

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
            `ALU_SLT:  alu_result = ($signed(a) < $signed(b));
            `ALU_SLTU: alu_result = (a < b);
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
