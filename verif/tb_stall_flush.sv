
/*
 * Testbench: tb_stall_flush
 * Description: Self-checking Stage 4 stall and flush tests.
 * Covers RAW hazards, redirects, memory waits, fetch waits,
 * FENCE ordering and combined hazards.
 */

`timescale 1ns/1ps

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
    integer errors;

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
            test_count++;

            if ({pc_en_o, f_d_stall_o, f_d_flush_o,
                 f_d_bubble_o, d_x_stall_o, d_x_flush_o,
                 x_m_stall_o, x_m_flush_o, m_w_flush_o}
                !==
                {exp_pc, exp_fd_stall, exp_fd_flush,
                 exp_fd_bubble, exp_dx_stall, exp_dx_flush,
                 exp_xm_stall, exp_xm_flush, exp_mw_flush}) begin

                errors++;
                $display("FAIL: Test %0d", test_count);
                $display("Expected: %b%b%b%b%b%b%b%b%b",
                    exp_pc, exp_fd_stall, exp_fd_flush,
                    exp_fd_bubble, exp_dx_stall, exp_dx_flush,
                    exp_xm_stall, exp_xm_flush, exp_mw_flush);
                $display("Actual:   %b%b%b%b%b%b%b%b%b",
                    pc_en_o, f_d_stall_o, f_d_flush_o,
                    f_d_bubble_o, d_x_stall_o, d_x_flush_o,
                    x_m_stall_o, x_m_flush_o, m_w_flush_o);
            end else begin
                $display("PASS: Test %0d", test_count);
            end
        end
    endtask

    task automatic clear_inputs;
        begin
            insn_ready_i = 1'b1;
            id_rs1_i = 0;
            id_rs2_i = 0;
            id_rs1_valid_i = 0;
            id_rs2_valid_i = 0;
            c_is_fence_i = 0;
            d_x_rd_i = 0;
            d_x_regwren_i = 0;
            d_x_memwren_i = 0;
            d_x_brtaken_i = 0;
            d_x_is_jump_i = 0;
            x_m_rd_i = 0;
            x_m_regwren_i = 0;
            x_m_memren_i = 0;
            x_m_memwren_i = 0;
            m_data_ready_i = 1;
            m_sb_empty_i = 1;
        end
    endtask

    initial begin
        test_count = 0;
        errors = 0;
        clear_inputs();

        // 1. Normal pipeline flow.
        check_outputs(1,0,0,0,0,0,0,0,0);

        // 2. RAW dependency on D/X through rs1.
        id_rs1_i = 5'd5;
        id_rs1_valid_i = 1;
        d_x_rd_i = 5'd5;
        d_x_regwren_i = 1;
        check_outputs(0,1,0,0,0,1,0,0,0);

        // 3. RAW dependency on X/M through rs2.
        clear_inputs();
        id_rs2_i = 5'd8;
        id_rs2_valid_i = 1;
        x_m_rd_i = 5'd8;
        x_m_regwren_i = 1;
        check_outputs(0,1,0,0,0,1,0,0,0);

        // 4. Both source registers depend on D/X.
        clear_inputs();
        id_rs1_i = 5'd5;
        id_rs2_i = 5'd5;
        id_rs1_valid_i = 1;
        id_rs2_valid_i = 1;
        d_x_rd_i = 5'd5;
        d_x_regwren_i = 1;
        check_outputs(0,1,0,0,0,1,0,0,0);

        // 5. Destination x0 must not create a RAW hazard.
        clear_inputs();
        id_rs1_i = 0;
        id_rs1_valid_i = 1;
        d_x_rd_i = 0;
        d_x_regwren_i = 1;
        check_outputs(1,0,0,0,0,0,0,0,0);

        // 6. Taken branch redirects the PC.
        clear_inputs();
        d_x_brtaken_i = 1;
        check_outputs(1,0,1,0,0,1,0,0,0);

        // 7. Jump redirects the PC.
        clear_inputs();
        d_x_is_jump_i = 1;
        check_outputs(1,0,1,0,0,1,0,0,0);

        // 8. Load waits for memory.
        clear_inputs();
        x_m_memren_i = 1;
        m_data_ready_i = 0;
        check_outputs(0,1,0,0,1,0,1,0,1);

        // 9. Store waits for memory.
        clear_inputs();
        x_m_memwren_i = 1;
        m_data_ready_i = 0;
        check_outputs(0,1,0,0,1,0,1,0,1);

        // 10. Fetch instruction is not ready.
        clear_inputs();
        insn_ready_i = 0;
        check_outputs(0,0,0,1,0,0,0,0,0);

        // 11. FENCE waits for a store in D/X.
        clear_inputs();
        c_is_fence_i = 1;
        d_x_memwren_i = 1;
        check_outputs(0,1,0,0,0,1,0,0,0);

        // 12. FENCE waits for a store in X/M.
        clear_inputs();
        c_is_fence_i = 1;
        x_m_memwren_i = 1;
        check_outputs(0,1,0,0,0,1,0,0,0);

        // 13. FENCE waits for a non-empty store buffer.
        clear_inputs();
        c_is_fence_i = 1;
        m_sb_empty_i = 0;
        check_outputs(0,1,0,0,0,1,0,0,0);

        // 14. FENCE proceeds when all older stores are gone.
        clear_inputs();
        c_is_fence_i = 1;
        check_outputs(1,0,0,0,0,0,0,0,0);

        // 15. With a sent store still outstanding, an older branch squashes FENCE.
        clear_inputs();
        c_is_fence_i = 1;
        m_sb_empty_i = 0;
        d_x_brtaken_i = 1;
        check_outputs(1,0,1,0,0,1,0,0,0);

        // 16. Memory wait takes priority over branch redirect.
        clear_inputs();
        x_m_memwren_i = 1;
        m_data_ready_i = 0;
        d_x_brtaken_i = 1;
        check_outputs(0,1,0,0,1,0,1,0,1);

        // 17. Memory wait and RAW hazard together.
        clear_inputs();
        x_m_memren_i = 1;
        m_data_ready_i = 0;
        id_rs1_i = 5'd7;
        id_rs1_valid_i = 1;
        d_x_rd_i = 5'd7;
        d_x_regwren_i = 1;
        check_outputs(0,1,0,0,1,0,1,0,1);

        // 18. JAL writes a link register and redirects over a consumer.
        clear_inputs();
        id_rs1_i = 5'd9;
        id_rs1_valid_i = 1;
        d_x_rd_i = 5'd9;
        d_x_regwren_i = 1;
        d_x_is_jump_i = 1;
        check_outputs(1,0,1,0,0,1,0,0,0);

        // 19. An older X/M store holds the redirect until the memory port is ready.
        clear_inputs();
        c_is_fence_i = 1;
        d_x_is_jump_i = 1;
        x_m_memwren_i = 1;
        m_data_ready_i = 0;
        check_outputs(0,1,0,0,1,0,1,0,1);
        m_data_ready_i = 1;
        check_outputs(1,0,1,0,0,1,0,0,0);

        // 20. Fetch wait and redirect together.
        clear_inputs();
        insn_ready_i = 0;
        d_x_brtaken_i = 1;
        check_outputs(1,0,1,0,0,1,0,0,0);

        // 21. FENCE waits while fetch is also unavailable.
        clear_inputs();
        c_is_fence_i = 1;
        m_sb_empty_i = 0;
        insn_ready_i = 0;
        check_outputs(0,1,0,0,0,1,0,0,0);

        $display("------------------------------------");
        $display("Total tests: %0d", test_count);
        $display("Total errors: %0d", errors);

        if (errors == 0) begin
            $display("ALL STALL/FLUSH TESTS PASSED");
            $finish;
        end else begin
            $fatal(1, "STALL/FLUSH TESTS FAILED: %0d errors", errors);
        end
    end

endmodule
