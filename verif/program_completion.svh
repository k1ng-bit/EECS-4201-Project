// Testbench sideband for the in-order core. Each including bench supplies hut,
// clk, rst and ALLOW_MAIN_RETURN. The reset value of ra is the halt target 0.
localparam logic [31:0] ECALL_INSN = 32'h0000_0073;
localparam logic [31:0] RET_INSN   = 32'h0000_8067; // jalr x0, 0(ra)
typedef enum logic [1:0] {NO_END, ECALL_END, RET_END} program_end_t;
program_end_t decode_marker, ex_marker, mem_marker, wb_marker, retired_end;
wire decode_advances = !hut.d_x_flush && !hut.d_x_stall;
wire outer_return = ALLOW_MAIN_RETURN && ex_marker == RET_END &&
                    hut.jump_branch && hut.e_res == '0;
wire stop_fetch = (decode_advances && decode_marker == ECALL_END) ||
                  (outer_return && !hut.x_m_stall && !hut.x_m_flush);
wire drained = hut.m_sb_empty && hut.memory1.mem_idle;

assign decode_marker = hut.f_d_insn == ECALL_INSN ? ECALL_END :
                       hut.f_d_insn == RET_INSN   ? RET_END : NO_END;

// Mask the younger instruction on the fetch bus before the accepting edge.
// The current decode instruction and all older instructions continue normally.
always @(negedge clk)
    if (!rst && stop_fetch) force hut.f_insn = `NOP;

always_ff @(posedge clk or posedge rst) begin : track_retirement
    if (rst) begin
        ex_marker <= NO_END; mem_marker <= NO_END; wb_marker <= NO_END;
        retired_end <= NO_END;
    end else begin
        if (hut.d_x_flush) ex_marker <= NO_END;
        else if (!hut.d_x_stall) ex_marker <= decode_marker;
        if (hut.x_m_flush) mem_marker <= NO_END;
        else if (!hut.x_m_stall)
            mem_marker <= (ex_marker == RET_END && !outer_return) ? NO_END : ex_marker;
        wb_marker <= hut.m_w_flush ? NO_END : mem_marker;
        if (wb_marker != NO_END) retired_end <= wb_marker;
    end
end
