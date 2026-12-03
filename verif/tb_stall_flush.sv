
/*
 * Testbench: tb_stall_flush
 *
 * Tests the Stage 4 stall and flush hazard logic.
 * Includes RAW hazards, redirects, memory waits, fetch waits and FENCE.
 */

module tb_stall_flush;

    logic insn_ready_i;

    logic [4:0] id_rs1_i, id_rs2_i;
    logic id_rs1_valid_i, id_rs2_valid_i;
    logic c_is_fence_i;

    logic [4:0] d_x_rd_i;
    logic d_x_regwren_i, d_x_memwren_i;
    logic d_x_brtaken_i, d_x_is_jump_i;

    logic [4:0] x_m_rd_i;
    logic x_m_regwren_i, x_m_memren_i, x_m_memwren_i;
    logic m_data_ready_i;
    logic m_sb_empty_i;

    logic pc_en_o;
    logic f_d_stall_o, f_d_flush_o, f_d_bubble_o;
    logic d_x_stall_o, d_x_flush_o;
    logic x_m_stall_o, x_m_flush_o;
    logic m_w_flush_o;

    integer test_count;

    stall_flush_logic dut (
        .insn_ready_i(insn_ready_i),
        .id_rs1_i(id_rs1_i),
        .id_rs2_i(id_rs2_i),
        .id_rs1_valid_i(id_rs1_valid_i),
        .id_rs2_valid_i(id_rs2_valid_i),
        .c_is_fence_i(c_is_fence_i),

        .d_x_rd_i(d_x_rd_i),
        .d_x_regwren_i(d_x_regwren_i),
        .d_x_memwren_i(d_x_memwren_i),
        .d_x_brtaken_i(d_x_brtaken_i),
        .d_x_is_jump_i(d_x_is_jump_i),

        .x_m_rd_i(x_m_rd_i),
        .x_m_regwren_i(x_m_regwren_i),
        .x_m_memren_i(x_m_memren_i),
        .x_m_memwren_i(x_m_memwren_i),
        .m_data_ready_i(m_data_ready_i),
        .m_sb_empty_i(m_sb_empty_i),

        .pc_en_o(pc_en_o),
        .f_d_stall_o(f_d_stall_o),
        .f_d_flush_o(f_d_flush_o),
        .f_d_bubble_o(f_d_bubble_o),
        .d_x_stall_o(d_x_stall_o),
        .d_x_flush_o(d_x_flush_o),
        .x_m_stall_o(x_m_stall_o),
        .x_m_flush_o(x_m_flush_o),
        .m_w_flush_o(m_w_flush_o)
    );

    task automatic check_outputs(
        input logic exp_pc,
        input logic exp_fd_stall,
        input logic exp_fd_flush,
        input logic exp_fd_bubble,
        input logic exp_dx_stall,
        input logic exp_dx_flush,
        input logic exp_xm_stall,
        input logic exp_xm_flush,
        input logic exp_mw_flush
    );
        begin
            #1;
            test_count = test_count + 1;

            if ({pc_en_o, f_d_stall_o, f_d_flush_o,
                 f_d_bubble_o, d_x_stall_o, d_x_flush_o,
                 x_m_stall_o, x_m_flush_o, m_w_flush_o}
                !==
                {exp_pc, exp_fd_stall, exp_fd_flush,
                 exp_fd_bubble, exp_dx_stall, exp_dx_flush,
                 exp_xm_stall, exp_xm_flush, exp_mw_flush}) begin

                $display("FAIL: Test %0d", test_count);
                $display("Expected: %b%b%b%b%b%b%b%b%b",
                    exp_pc, exp_fd_stall, exp_fd_flush,
                    exp_fd_bubble, exp_dx_stall, exp_dx_flush,
                    exp_xm_stall, exp_xm_flush, exp_mw_flush);
                $display("Actual:   %b%b%b%b%b%b%b%b%b",
                    pc_en_o, f_d_stall_o, f_d_flush_o,
                    f_d_bubble_o, d_x_stall_o, d_x_flush_o,
                    x_m_stall_o, x_m_flush_o, m_w_flush_o);
                $fatal(1, "STALL/FLUSH TEST FAILED");
            end

            $display("PASS: Test %0d", test_count);
        end
    endtask

    task automatic clear_inputs;
        begin
            insn_ready_i = 1'b1;
            id_rs1_i = 5'd0;
            id_rs2_i = 5'd0;
            id_rs1_valid_i = 1'b0;
            id_rs2_valid_i = 1'b0;
            c_is_fence_i = 1'b0;

            d_x_rd_i = 5'd0;
            d_x_regwren_i = 1'b0;
            d_x_memwren_i = 1'b0;
            d_x_brtaken_i = 1'b0;
            d_x_is_jump_i = 1'b0;

            x_m_rd_i = 5'd0;
            x_m_regwren_i = 1'b0;
            x_m_memren_i = 1'b0;
            x_m_memwren_i = 1'b0;
            m_data_ready_i = 1'b1;
            m_sb_empty_i = 1'b1;
        end
    endtask

    initial begin
        test_count = 0;
        clear_inputs();

        // Test 1: Normal instruction flow
        check_outputs(1,0,0,0,0,0,0,0,0);

        // Test 2: RAW dependency on D/X
        id_rs1_i = 5'd5;
        id_rs1_valid_i = 1'b1;
        d_x_rd_i = 5'd5;
        d_x_regwren_i = 1'b1;
        check_outputs(0,1,0,0,0,1,0,0,0);

        // Test 3: RAW dependency on X/M
        clear_inputs();
        id_rs2_i = 5'd8;
        id_rs2_valid_i = 1'b1;
        x_m_rd_i = 5'd8;
        x_m_regwren_i = 1'b1;
        check_outputs(0,1,0,0,0,1,0,0,0);

        // Test 4: x0 must not create a RAW hazard
        clear_inputs();
        id_rs1_i = 5'd0;
        id_rs1_valid_i = 1'b1;
        d_x_rd_i = 5'd0;
        d_x_regwren_i = 1'b1;
        check_outputs(1,0,0,0,0,0,0,0,0);

        // Test 5: Taken branch redirects the PC
        clear_inputs();
        d_x_brtaken_i = 1'b1;
        check_outputs(1,0,1,0,0,1,0,0,0);

        // Test 6: Jump redirects the PC
        clear_inputs();
        d_x_is_jump_i = 1'b1;
        check_outputs(1,0,1,0,0,1,0,0,0);

        // Test 7: Memory operation not ready
        clear_inputs();
        x_m_memren_i = 1'b1;
        m_data_ready_i = 1'b0;
        check_outputs(0,1,0,0,1,0,1,0,1);

        // Test 8: Fetch is not ready
        clear_inputs();
        insn_ready_i = 1'b0;
        check_outputs(0,0,0,1,0,0,0,0,0);

        // Test 9: FENCE waits for a store in D/X
        clear_inputs();
        c_is_fence_i = 1'b1;
        d_x_memwren_i = 1'b1;
        check_outputs(0,1,0,0,0,1,0,0,0);

        // Test 10: FENCE waits for a store in X/M
        clear_inputs();
        c_is_fence_i = 1'b1;
        x_m_memwren_i = 1'b1;
        check_outputs(0,1,0,0,0,1,0,0,0);

        // Test 11: FENCE waits while the store buffer is not empty
        clear_inputs();
        c_is_fence_i = 1'b1;
        m_sb_empty_i = 1'b0;
        check_outputs(0,1,0,0,0,1,0,0,0);

        // Test 12: FENCE proceeds when all older stores are gone
        clear_inputs();
        c_is_fence_i = 1'b1;
        check_outputs(1,0,0,0,0,0,0,0,0);

        // Test 13: Older branch redirect overrides wrong-path FENCE
        clear_inputs();
        c_is_fence_i = 1'b1;
        d_x_memwren_i = 1'b1;
        d_x_brtaken_i = 1'b1;
        check_outputs(1,0,1,0,0,1,0,0,0);

        // Test 14: Memory wait takes priority over branch redirect
        clear_inputs();
        x_m_memwren_i = 1'b1;
        m_data_ready_i = 1'b0;
        d_x_brtaken_i = 1'b1;
        check_outputs(0,1,0,0,1,0,1,0,1);

        $display("------------------------------------");
        $display("ALL %0d STALL/FLUSH TESTS PASSED", test_count);
        $display("------------------------------------");
        $finish;
    end

endmodule
