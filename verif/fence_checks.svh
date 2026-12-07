// Check the raw instruction and the pipeline registers on both sides of the
// active edge, independently of the controller's c_is_fence output.
wire fence_in_id = hut.f_d_insn[6:0] == `MISC_MEM && hut.f_d_insn[14:12] == `F3_FENCE;
wire data_wait = (hut.x_m_memren || hut.x_m_memwren) && !hut.m_data_ready;
int writes_issued, writes_completed;
`ifdef NO_STORE_BUFFER
wire new_write = hut.memory1.dmem_req_valid && hut.memory1.dmem_req_ready &&
                 hut.memory1.dmem_req_write;
`else
// An allocation creates one future physical write; merging changes that payload.
wire new_write = hut.memory1.sb.sb_allocate;
`endif
wire older_store = hut.d_x_memwren || hut.x_m_memwren || !hut.m_sb_empty ||
                   writes_issued != writes_completed;
wire fence_should_wait = fence_in_id && !hut.jump_branch && older_store;
wire fence_advances = fence_in_id && !hut.jump_branch && decode_advances;
logic check_hold, held_ex;
logic [31:0] held_pc, held_id_pc, held_id_insn, held_ex_pc;
int fence_watermark, dx_watermark, xm_watermark;
bit saw_dx_only, saw_xm_only, saw_sb_only, saw_redirect, saw_consecutive;
logic [31:0] last_fence_pc;
int releases;

always @(posedge clk) begin : verify_fence_order
    if (rst) begin
        writes_issued <= 0; writes_completed <= 0;
        fence_watermark <= 0; dx_watermark <= 0; xm_watermark <= 0;
        check_hold <= 0;
    end else begin
        if (new_write) writes_issued <= writes_issued + 1;
        if (hut.memory1.dmem_wdone) writes_completed <= writes_completed + 1;

        // A younger load or store in MEM inherits its preceding FENCE's
        // write count. Even a locally forwarded load must respect this bound.
        if ((hut.x_m_memren || hut.x_m_memwren) && writes_completed < xm_watermark)
            $fatal(1, "Younger data access preceded FENCE write completion at %h", hut.x_m_pc);
        if (!hut.d_x_stall) dx_watermark <= hut.d_x_flush ? 0 : fence_watermark;
        if (!hut.x_m_stall) xm_watermark <= hut.x_m_flush ? 0 : dx_watermark;

        // Verify the contents captured on the last waiting edge.
        if (check_hold && (hut.f_pc != held_pc || hut.f_d_pc != held_id_pc ||
            hut.f_d_insn != held_id_insn || hut.d_x_pc != (held_ex ? held_ex_pc : 0)))
            $fatal(1, "FENCE failed to hold PC/ID or hold/bubble EX at %h", held_id_pc);
        check_hold <= fence_should_wait;
        if (fence_should_wait) begin
            if (hut.pc_en || !hut.f_d_stall || hut.f_d_flush || hut.f_d_bubble ||
                (data_wait ? (!hut.d_x_stall || hut.d_x_flush) :
                             (hut.d_x_stall || !hut.d_x_flush)))
                $fatal(1, "FENCE ordering violation at %h: older store, PC/ID/EX advanced", hut.f_d_pc);
            held_pc <= hut.f_pc; held_id_pc <= hut.f_d_pc; held_id_insn <= hut.f_d_insn;
            held_ex <= data_wait; held_ex_pc <= hut.d_x_pc;
            if (hut.d_x_memwren && !hut.x_m_memwren && hut.m_sb_empty) saw_dx_only <= 1;
            if (!hut.d_x_memwren && hut.x_m_memwren && hut.m_sb_empty) saw_xm_only <= 1;
            if (!hut.d_x_memwren && !hut.x_m_memwren && !hut.m_sb_empty) saw_sb_only <= 1;
        end
        if (fence_in_id && hut.jump_branch && !data_wait) begin
            if (!hut.pc_en || !hut.f_d_flush || !hut.d_x_flush || hut.f_d_stall)
                $fatal(1, "Wrong-path FENCE blocked redirect at %h", hut.f_d_pc);
            saw_redirect <= 1;
        end
        if (fence_in_id && !hut.jump_branch && !data_wait && !older_store && !decode_advances)
            $fatal(1, "FENCE held after all older stores completed at %h", hut.f_d_pc);
        if (fence_advances) begin
            if (older_store) $fatal(1, "FENCE advanced before older writes completed");
            fence_watermark <= writes_issued;
            if (releases > 0 && hut.f_d_pc == last_fence_pc + INSN_BYTES) saw_consecutive <= 1;
            last_fence_pc <= hut.f_d_pc;
            releases <= releases + 1;
        end
    end
end

task automatic check_fence_coverage();
    if ($test$plusargs("CHECK_FENCE_COVERAGE")) begin
        $display("FENCE coverage: D/X=%b X/M=%b SB=%b redirect=%b consecutive=%b releases=%0d",
                 saw_dx_only, saw_xm_only, saw_sb_only, saw_redirect, saw_consecutive, releases);
        if (!(saw_dx_only && saw_xm_only && saw_redirect && saw_consecutive)
`ifndef NO_STORE_BUFFER
            || !saw_sb_only
`endif
            ) $fatal(1, "Missing directed FENCE coverage");
    end
endtask
