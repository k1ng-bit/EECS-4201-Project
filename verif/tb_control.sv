
/*
 * Testbench: tb_control
 * Description: Self-checking tests for RV32I control decoding.
 * Covers every opcode, funct3 and funct7 encoding.
 */

`timescale 1ns/1ps
`include "constants.svh"

module tb_control;

    logic [6:0] opcode, funct7;
    logic [2:0] funct3;

    logic pcsel, immsel, regwren;
    logic rs1sel, rs2sel, memren, memwren;
    logic is_fence;
    logic [1:0] wbsel;
    logic [3:0] alusel;

    int errors;
    int checks;

    control dut (
        .opcode_i(opcode),
        .funct7_i(funct7),
        .funct3_i(funct3),
        .pcsel_o(pcsel),
        .immsel_o(immsel),
        .regwren_o(regwren),
        .rs1sel_o(rs1sel),
        .rs2sel_o(rs2sel),
        .memren_o(memren),
        .memwren_o(memwren),
        .wbsel_o(wbsel),
        .alusel_o(alusel),
        .is_fence_o(is_fence)
    );

    // Expected R-type ALU operation.
    function automatic logic [3:0] expected_r_alu(
        input logic [2:0] f3,
        input logic [6:0] f7
    );
        begin
            case (f3)
                `F3_ADD:
                    expected_r_alu = (f7 == `F7_SUB) ? `ALU_SUB :
                                     (f7 == `F7_ADD) ? `ALU_ADD : `ALU_NOP;
                `F3_XOR:
                    expected_r_alu = (f7 == `F7_ADD) ? `ALU_XOR : `ALU_NOP;
                `F3_OR:
                    expected_r_alu = (f7 == `F7_ADD) ? `ALU_OR : `ALU_NOP;
                `F3_AND:
                    expected_r_alu = (f7 == `F7_ADD) ? `ALU_AND : `ALU_NOP;
                `F3_SLEFT:
                    expected_r_alu = (f7 == `F7_SLL) ? `ALU_SLL : `ALU_NOP;
                `F3_SRIGHT:
                    expected_r_alu = (f7 == `F7_SRA) ? `ALU_SRA :
                                     (f7 == `F7_SRL) ? `ALU_SRL : `ALU_NOP;
                `F3_SLT:
                    expected_r_alu = (f7 == `F7_ADD) ? `ALU_SLT : `ALU_NOP;
                `F3_SLTU:
                    expected_r_alu = (f7 == `F7_ADD) ? `ALU_SLTU : `ALU_NOP;
                default: expected_r_alu = `ALU_NOP;
            endcase
        end
    endfunction

    // Expected I-type ALU operation.
    function automatic logic [3:0] expected_i_alu(
        input logic [2:0] f3,
        input logic [6:0] f7
    );
        begin
            case (f3)
                `F3_ADD:   expected_i_alu = `ALU_ADD;
                `F3_XOR:   expected_i_alu = `ALU_XOR;
                `F3_OR:    expected_i_alu = `ALU_OR;
                `F3_AND:   expected_i_alu = `ALU_AND;
                `F3_SLT:   expected_i_alu = `ALU_SLT;
                `F3_SLTU:  expected_i_alu = `ALU_SLTU;
                `F3_SLEFT:
                    expected_i_alu = (f7 == `F7_SLL) ? `ALU_SLL : `ALU_NOP;
                `F3_SRIGHT:
                    expected_i_alu = (f7 == `F7_SRA) ? `ALU_SRA :
                                     (f7 == `F7_SRL) ? `ALU_SRL : `ALU_NOP;
                default: expected_i_alu = `ALU_NOP;
            endcase
        end
    endfunction

    // Expected ALU operation for every instruction class.
    function automatic logic [3:0] expected_alu(
        input logic [6:0] op,
        input logic [2:0] f3,
        input logic [6:0] f7
    );
        begin
            case (op)
                `R_TYPE: expected_alu = expected_r_alu(f3, f7);
                `I_TYPE: expected_alu = expected_i_alu(f3, f7);
                `I_TYPE_L,
                `I_TYPE_JALR,
                `S_TYPE,
                `B_TYPE,
                `J_TYPE,
                `U_TYPE_AUIPC,
                `U_TYPE_LUI: expected_alu = `ALU_ADD;
                default: expected_alu = `ALU_NOP;
            endcase
        end
    endfunction

    // Check all control outputs for the current instruction.
    task automatic check_control;
        logic exp_pcsel, exp_immsel, exp_regwren;
        logic exp_rs1sel, exp_rs2sel;
        logic exp_memren, exp_memwren, exp_fence;
        logic [1:0] exp_wbsel;
        logic [3:0] exp_alusel;
        begin
            exp_pcsel = (opcode == `J_TYPE) ||
                        (opcode == `I_TYPE_JALR);

            exp_immsel = (opcode != `R_TYPE);

            // The RV32I memory-width table, including its reserved encodings.
            exp_memren  = (opcode == `I_TYPE_L) && (funct3 < 3 || funct3 == 4 || funct3 == 5);
            exp_memwren = (opcode == `S_TYPE) && (funct3 < 3);

            exp_regwren =
                (opcode == `R_TYPE)      ||
                (opcode == `I_TYPE)      ||
                exp_memren               ||
                (opcode == `I_TYPE_JALR) ||
                (opcode == `J_TYPE)      ||
                (opcode == `U_TYPE_LUI)  ||
                (opcode == `U_TYPE_AUIPC);

            exp_rs1sel =
                (opcode == `R_TYPE)      ||
                (opcode == `I_TYPE)      ||
                (opcode == `I_TYPE_L)    ||
                (opcode == `I_TYPE_JALR) ||
                (opcode == `S_TYPE)      ||
                (opcode == `B_TYPE);

            exp_rs2sel =
                (opcode == `R_TYPE) ||
                (opcode == `S_TYPE) ||
                (opcode == `B_TYPE);

            exp_fence = (opcode == `MISC_MEM) &&
                        (funct3 == `F3_FENCE);

            exp_wbsel =
                (opcode == `I_TYPE_L) ? `WB_MEM :
                ((opcode == `J_TYPE || opcode == `I_TYPE_JALR) ? `WB_PC4 :
                (opcode == `U_TYPE_LUI) ? `WB_IMM : `WB_ALU);

            exp_alusel = expected_alu(opcode, funct3, funct7);

            checks++;
            if (pcsel !== exp_pcsel) begin
                errors++;
                $display("FAIL PCSel: op=%b f3=%b f7=%b", opcode, funct3, funct7);
            end

            checks++;
            if (immsel !== exp_immsel) begin
                errors++;
                $display("FAIL ImmSel: op=%b", opcode);
            end

            checks++;
            if (regwren !== exp_regwren) begin
                errors++;
                $display("FAIL RegWEn: op=%b", opcode);
            end

            checks++;
            if (rs1sel !== exp_rs1sel) begin
                errors++;
                $display("FAIL RS1Sel: op=%b", opcode);
            end

            checks++;
            if (rs2sel !== exp_rs2sel) begin
                errors++;
                $display("FAIL RS2Sel: op=%b", opcode);
            end

            checks++;
            if (memren !== exp_memren) begin
                errors++;
                $display("FAIL MemRead: op=%b", opcode);
            end

            checks++;
            if (memwren !== exp_memwren) begin
                errors++;
                $display("FAIL MemWrite: op=%b", opcode);
            end

            checks++;
            if (wbsel !== exp_wbsel) begin
                errors++;
                $display("FAIL WBSel: op=%b", opcode);
            end

            checks++;
            if (alusel !== exp_alusel) begin
                errors++;
                $display("FAIL ALUSel: op=%b f3=%b f7=%b expected=%b actual=%b",
                         opcode, funct3, funct7, exp_alusel, alusel);
            end

            checks++;
            if (is_fence !== exp_fence) begin
                errors++;
                $display("FAIL FENCE: op=%b f3=%b", opcode, funct3);
            end
        end
    endtask

    initial begin
        errors = 0;
        checks = 0;

        $display("Starting comprehensive control tests...");

        // Test every opcode, funct3 and funct7 combination.
        for (int op = 0; op < 128; op++) begin
            for (int f3 = 0; f3 < 8; f3++) begin
                for (int f7 = 0; f7 < 128; f7++) begin
                    opcode = 7'(op);
                    funct3 = 3'(f3);
                    funct7 = 7'(f7);
                    #1;
                    check_control();
                end
            end
        end

        $display("------------------------------------");
        $display("Total checks: %0d", checks);
        $display("Total errors: %0d", errors);

        if (errors == 0) begin
            $display("Test Passed");
            $finish;
        end else begin
            $display("Test Failed");
            $fatal(1, "tb_control: %0d errors", errors);
        end
    end

endmodule : tb_control
