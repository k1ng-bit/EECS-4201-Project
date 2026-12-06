
`timescale 1ns/1ps
`include "constants.svh"

module tb_paradoxtests;
    logic clk = 0;
    logic rst = 1;
    int cycles = 0;
    string test_name;

    rv_core hut (
        .clk(clk),
        .reset(rst)
    );

    localparam bit ALLOW_MAIN_RETURN = 0;
    `include "program_completion.svh"
    bit uses_x31;

    // Connect verification assertions to the actual processor signals.
    paradoxtests_pipeline_checks pipeline_checks (
        .clk(clk),
        .reset(rst),
        .pc_stall(!hut.pc_en),
        .if_id_flush(hut.f_d_flush || hut.f_d_bubble),
        .pc(hut.f_pc),
        .id_insn(hut.f_d_insn),
        .x0(hut.register_file1.x[0])
    );

    // Simulation clock: ten time units per cycle.
    always #5 clk = ~clk;

    // Observe after rising-edge register updates have completed.
    task automatic step_cycle();
        @(negedge clk);
        cycles++;
    endtask

    // Stop simulation immediately when a register is incorrect.
    task automatic check_reg_val(
        input int reg_id,
        input logic [31:0] expected
    );
        if (hut.register_file1.x[reg_id] !== expected)
            $fatal(
                1,
                "x%0d: got %08x, expected %08x",
                reg_id,
                hut.register_file1.x[reg_id],
                expected
            );
    endtask

    // Check architectural register zero.
    a_x0: assert property (@(posedge clk) disable iff (rst)
        hut.register_file1.x[0] == 32'b0)
        else $fatal(1, "x0 changed");

    initial begin
        if (!$value$plusargs("TEST=%s", test_name))
            $fatal(1, "Missing +TEST");

        repeat (3) step_cycle();
        rst = 0;
        cycles = 0;

        // The five assembly hazards publish x31=1/2 in WB. The listing
        // images use ECALL and may freely use x31 as an ordinary register.
        uses_x31 = test_name == "load_use" || test_name == "raw_distance" ||
                   test_name == "branch_delay" || test_name == "jalr_flush" ||
                   test_name == "x0_hazard";
        while ((uses_x31 ? hut.register_file1.x[31] == 0 : retired_end != ECALL_END)
               || !drained) begin
            if (cycles >= 20000) $fatal(1, "Test timed out: %s", test_name);
            step_cycle();
        end

        check_reg_val(0, 0);

        case (test_name)
            // --- Five Paradox functional hazard tests ---
            "load_use": begin
                check_reg_val(31, 1);
                check_reg_val(5, 41);
                check_reg_val(6, 48);
                check_reg_val(8, 32'hfffffffd);
                check_reg_val(9, 45);
            end

            "raw_distance": begin
                check_reg_val(31, 1);
                check_reg_val(6, 11);
                check_reg_val(8, 22);
                check_reg_val(10, 33);
                check_reg_val(12, 44);
                check_reg_val(14, 8);
            end

            "branch_delay": begin
                check_reg_val(31, 1);
                check_reg_val(8, 0);
                check_reg_val(20, 0);
                check_reg_val(21, 7);
                check_reg_val(22, 9);
                check_reg_val(23, 0);
            end

            "jalr_flush": begin
                check_reg_val(31, 1);
                check_reg_val(9, 0);
                check_reg_val(20, 0);
            end

            "x0_hazard": begin
                check_reg_val(31, 1);
                check_reg_val(5, 7);
                check_reg_val(6, 9);
                check_reg_val(7, 11);
                check_reg_val(8, 17);
                check_reg_val(9, 8);
            end

            // --- Thirteen pipeline listing end-state checkers ---
            "5-stage-pipeline": begin
                check_reg_val(1, 10);
                check_reg_val(2, 20);
                check_reg_val(3, 30);
                check_reg_val(4, 40);
                check_reg_val(5, 50);
            end

            "br-taken": begin
                check_reg_val(3, 0);
                check_reg_val(4, 0);
                check_reg_val(5, 0);
                check_reg_val(6, 0);
            end

            "load-use-stall": begin
                check_reg_val(2, 32'h010f_fff8);
                check_reg_val(3, 10);
                check_reg_val(4, 10);
                check_reg_val(5, 10);
            end

            "mx-bypass-rs1-alu": begin
                check_reg_val(1, 10);
                check_reg_val(2, 30);
            end

            "mx-bypass-rs1-brcomp": begin
                check_reg_val(1, 10);
                check_reg_val(2, 20);
                check_reg_val(3, 30);
                check_reg_val(4, 40);
            end

            "mx-bypass-rs2-alu": begin
                check_reg_val(1, 10);
                check_reg_val(3, 10);
            end

            "mx-bypass-rs2-brcomp": begin
                check_reg_val(1, 10);
                check_reg_val(2, 20);
                check_reg_val(3, 30);
                check_reg_val(4, 40);
            end

            "wd-stall": begin
                check_reg_val(1, 10);
                check_reg_val(2, 20);
                check_reg_val(3, 50);
            end

            "wm-bypass-rs2-mem": begin
                check_reg_val(2, 32'h010f_fff8);
                check_reg_val(3, 10);
                check_reg_val(4, 10);
                check_reg_val(5, 10);
            end

            "wx-bypass-rs1-alu": begin
                check_reg_val(1, 10);
                check_reg_val(2, 20);
                check_reg_val(3, 40);
            end

            "wx-bypass-rs1-brcomp": begin
                check_reg_val(1, 10);
                check_reg_val(2, 20);
                check_reg_val(3, 30);
                check_reg_val(4, 40);
            end

            "wx-bypass-rs2-alu": begin
                check_reg_val(1, 10);
                check_reg_val(2, 20);
                check_reg_val(3, 10);
            end

            "wx-bypass-rs2-brcomp": begin
                check_reg_val(1, 10);
                check_reg_val(2, 20);
                check_reg_val(3, 30);
                check_reg_val(4, 40);
            end

            default:
                $fatal(1, "Unknown test name: %s", test_name);
        endcase

        $display(
            "paradoxtests_pass %s cycles=%0d",
            test_name,
            cycles
        );
        $finish;
    end
endmodule
