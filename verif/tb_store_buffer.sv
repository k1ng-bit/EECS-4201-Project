/*
 * Testbench: tb_store_buffer
 *
 * Description: Self-checking unit testbench for store_buffer (SB), run at depths 2, 4, 8 and 16
 *   with MERGE=0 and MERGE=1 (8 configurations). A reference model tracks unsent, in-flight
 *   (sent), and done stores, plus tag-matching merges. After every clock edge, count, inflight,
 *   full, empty, and send_* outputs are compared with the RTL. Every load search is checked for
 *   forward, partial match, or no match, and the forwarded byte lanes.
 *
 * Test cases, grouped by rubric category:
 *   Trivial
 *     T1  One store is allocated, sent, accepted, and freed on write_done.
 *     T2  A load with no matching store.
 *     T3  sw then lw to the same word forwards while unsent.
 *     T4  A store merges into an unsent entry for the same word (or allocates when MERGE=0).
 *   Corner
 *     C1  Fill to depth with in-flight stores, hold a non-merging store while full, accept after done.
 *     C2  Forward from a store already sent (in flight) but not yet done.
 *     C3  A store whose word's youngest entry is already sent takes a new entry (no merge into sent).
 *     C4  A merge into the entry offered at sb_send holds send_valid_o low for that cycle.
 *     C5  A merge while the SB is full is accepted (when MERGE=1).
 *     C6  sb + sb + sh into one word then lw forwards; merge turns partial match into forward.
 *     C7  send_accepted_i and write_done_i on the same edge.
 *     C8  Done order and youngest match across pointer wrap.
 *     C9  All 7 x 7 store/load size & lane combinations, plus younger store over older store.
 *   Invalid (I1, I2, I3 are skipped under -DSB_SKIP_ILLEGAL when protocol assertions are armed)
 *     I1  send_accepted_i while nothing is offered is ignored.
 *     I2  write_done_i with no store in flight is ignored.
 *     I3  A store with zero byte enables never matches or merges.
 *     I4  Async reset with both unsent and in-flight stores clears everything immediately.
 *   Non-trivial sequences
 *     S1  Seeded random run with in-order latency queue (1..50 cycles between accept and done),
 *         checking every load, every send, and final memory image against an architectural model.
 *
 * Prints PASS or FAIL per case, then "Test Passed" or "Test Failed".
 */

`timescale 1ns/1ps
`include "constants.svh"

module sb_test #(
    parameter int DEPTH         = 4,      // entries in the SB under test
    parameter bit MERGE         = 1'b1,   // 1 = enable tag-matching merge
    parameter int SEED          = 1,      // seed of the random sequence
    parameter int RANDOM_CYCLES = 2000    // length of the random sequence S1
)(
    input  logic clk,      // clock, from the top
    input  logic start,    // 1 = begin this run
    output logic done,     // 1 = this run finished
    output int   errors    // failed checks in this run
);

    localparam int AWIDTH = 32;           // address width
    localparam int DWIDTH = 32;           // data width
    localparam int BYTES  = DWIDTH / 8;   // bytes per word

    localparam logic [BYTES-1:0] LEGAL_BE [7] = '{4'b0001, 4'b0010, 4'b0100, 4'b1000,
                                                  4'b0011, 4'b1100, 4'b1111};
    localparam logic [BYTES-1:0] WORD_BE = 4'b1111;
    localparam logic [DWIDTH-1:0] VALUE_A = 32'h80ff_7f01;
    localparam logic [DWIDTH-1:0] VALUE_B = 32'h1234_abcd;

    typedef enum logic [1:0] {NONE, FORWARD, PARTIAL} result_t;

    typedef struct packed {
        logic [AWIDTH-1:0] address;
        logic [BYTES-1:0]  be;
        logic [DWIDTH-1:0] value;
    } entry_t;

    //---------- DUT signals ----------//
    logic              rst;
    logic              st_valid;
    logic [AWIDTH-1:0] st_address;
    logic [DWIDTH-1:0] st_value;
    logic [BYTES-1:0]  st_be;
    logic              ld_valid;
    logic [AWIDTH-1:0] ld_address;
    logic [BYTES-1:0]  ld_be;
    logic              send_accepted;
    logic              write_done;
    logic              ld_forward;
    logic [DWIDTH-1:0] ld_value;
    logic              ld_partial;
    logic              send_valid;
    logic [AWIDTH-1:0] send_address;
    logic [DWIDTH-1:0] send_value;
    logic [BYTES-1:0]  send_be;
    logic              full;
    logic              empty;

    //---------- Reference model state ----------//
    entry_t      model [$];    // [0 .. inflight-1] = sent/in-flight, [inflight .. end] = unsent
    bit          observe_sends;         // enabled for S1, including its final drain
    logic [DWIDTH-1:0] sent_mem [4];    // reconstructed only from accepted DUT sends
    int          inflight;     // number of sent stores not yet freed by write_done
    logic [31:0] rng;
    int          checks;
    int          case_errors;
    string       case_name;
    int          forwards;
    int          partials;
    int          no_matches;
    int          held_stores;
    int          merges;
    int          sends;
    int          dones;
    int          peak;

    store_buffer #(.AWIDTH(AWIDTH), .DWIDTH(DWIDTH), .DEPTH(DEPTH), .MERGE(MERGE)) dut (
        .clk(clk), .rst(rst),
        .st_valid_i(st_valid), .st_address_i(st_address), .st_value_i(st_value), .st_be_i(st_be),
        .ld_valid_i(ld_valid), .ld_address_i(ld_address), .ld_be_i(ld_be),
        .ld_forward_o(ld_forward), .ld_value_o(ld_value), .ld_partial_o(ld_partial),
        .send_valid_o(send_valid), .send_address_o(send_address),
        .send_value_o(send_value), .send_be_o(send_be),
        .send_accepted_i(send_accepted), .write_done_i(write_done),
        .full_o(full), .empty_o(empty)
    );

    //---------- Helper functions ----------//
    function automatic logic [DWIDTH-1:0] lane_mask(input logic [BYTES-1:0] be);
        lane_mask = '0;
        for (int b = 0; b < BYTES; b++) lane_mask[b*8 +: 8] = {8{be[b]}};
    endfunction

    function automatic logic [AWIDTH-1:0] word_addr(input int n);
        return AWIDTH'(n) << 2;
    endfunction

    function automatic logic [31:0] next_random();
        rng = rng ^ (rng << 13);
        rng = rng ^ (rng >> 17);
        rng = rng ^ (rng << 5);
        return rng;
    endfunction

    function automatic int rand_below(input int n);
        return int'(next_random() % 32'(n));
    endfunction

    function automatic logic [BYTES-1:0] random_be();
        return LEGAL_BE[rand_below(7)];
    endfunction

    function automatic logic [DWIDTH-1:0] random_value();
        return DWIDTH'(next_random());
    endfunction

    // Returns index of the unsent entry to merge into, or -1 if no merge occurs.
    function automatic int model_merge_idx(input logic st, input logic [AWIDTH-1:0] addr,
                                           input logic [BYTES-1:0] be);
        int youngest;
        youngest = -1;
        if (!MERGE || !st || (be == '0)) return -1;
        for (int i = int'(model.size()) - 1; i >= 0; i--) begin
            if (model[i].address == addr) begin
                youngest = i;
                break;
            end
        end
        if (youngest >= inflight) return youngest;
        return -1;
    endfunction

    function automatic entry_t merge_entry(input entry_t old_e, input logic [DWIDTH-1:0] v,
                                           input logic [BYTES-1:0] b);
        entry_t res;
        res = old_e;
        for (int k = 0; k < BYTES; k++)
            if (b[k]) res.value[k*8 +: 8] = v[k*8 +: 8];
        res.be = old_e.be | b;
        return res;
    endfunction

    // Expected load search outcome across all valid entries (sent or unsent).
    function automatic result_t search(input logic [AWIDTH-1:0] addr, input logic [BYTES-1:0] be,
                                       output logic [DWIDTH-1:0] value);
        value  = '0;
        search = NONE;
        for (int i = int'(model.size()) - 1; i >= 0; i--) begin
            if (model[i].address == addr && (model[i].be & be) != '0) begin
                if ((model[i].be & be) == be) begin
                    value = model[i].value;
                    return FORWARD;
                end
                return PARTIAL;
            end
        end
    endfunction

    //---------- Check & case tasks ----------//
    task automatic check(input string what, input logic ok);
        checks++;
        if (!ok) begin
            errors++;
            $display("  mismatch: %s (depth=%0d merge=%0d case=%s time=%0t)",
                     what, DEPTH, MERGE, case_name, $time);
        end
    endtask

    task automatic begin_case(input string name);
        case_name   = name;
        case_errors = errors;
    endtask

    task automatic end_case();
        if (errors == case_errors) $display("PASS: %s", case_name);
        else                       $display("FAIL: %s", case_name);
    endtask

    // Compares post-edge RTL state with the model (with idle combinational inputs).
    task automatic check_state();
        int m_idx;
        logic exp_sv;
        logic exp_full;
        m_idx    = model_merge_idx(st_valid, st_address, st_be);
        exp_sv   = (int'(model.size()) > inflight) && !(m_idx >= 0 && m_idx == inflight);
        exp_full = (int'(model.size()) == DEPTH) && !(m_idx >= 0);

        check("count matches model",    int'(dut.sb_count) == int'(model.size()));
        check("inflight matches model", int'(dut.sb_inflight) == inflight);
        check("full flag",              full === exp_full);
        check("empty flag",             empty === (model.size() == 0));
        check("send_valid flag",        send_valid === exp_sv);
        if (exp_sv) begin
            check("send address",      send_address === model[inflight].address);
            check("send value",        send_value   === model[inflight].value);
            check("send byte enables", send_be      === model[inflight].be);
        end
    endtask

    // Applies one clock edge to the reference model.
    task automatic update_model(input logic st, input logic [AWIDTH-1:0] a,
                                input logic [BYTES-1:0] b, input logic [DWIDTH-1:0] v,
                                input logic sa, input logic wd);
        int     m_idx;
        logic   exp_sv;
        logic   allocate;
        logic   accept;
        logic   free_head;
        entry_t new_e;

        m_idx     = model_merge_idx(st, a, b);
        exp_sv    = (int'(model.size()) > inflight) && !(m_idx >= 0 && m_idx == inflight);
        allocate  = st && (b != '0) && (int'(model.size()) < DEPTH) && !(m_idx >= 0);
        accept    = sa && exp_sv;
        free_head = wd && ((inflight > 0) || accept);

        if (st && !allocate && !(m_idx >= 0)) held_stores++;
        if (m_idx >= 0) begin
            model[m_idx] = merge_entry(model[m_idx], v, b);
            merges++;
        end else if (allocate) begin
            new_e = '{address: a, be: b, value: v};
            model.push_back(new_e);
        end
        if (accept) begin
            inflight++;
            sends++;
        end
        if (free_head) begin
            void'(model.pop_front());
            inflight--;
            dones++;
        end
        if (int'(model.size()) > peak) peak = int'(model.size());
    endtask

    // Drives one full cycle, checks combinational outputs pre-edge, then updates and checks post-edge.
    task automatic cycle(input logic st, input logic [AWIDTH-1:0] st_a, input logic [BYTES-1:0] st_b,
                         input logic [DWIDTH-1:0] st_v, input logic ld, input logic [AWIDTH-1:0] ld_a,
                         input logic [BYTES-1:0] ld_b, input logic sa, input logic wd);
        result_t           expected;
        logic [DWIDTH-1:0] expected_value;
        int                m_idx;
        logic              exp_sv;
        logic              exp_full;

        st_valid = st;  st_address = st_a;  st_be = st_b;  st_value = st_v;
        ld_valid = ld;  ld_address = ld_a;  ld_be = ld_b;
        send_accepted = sa;  write_done = wd;
        #1;

        m_idx    = model_merge_idx(st, st_a, st_b);
        exp_sv   = (int'(model.size()) > inflight) && !(m_idx >= 0 && m_idx == inflight);
        exp_full = (int'(model.size()) == DEPTH) && !(m_idx >= 0);
        check("pre-edge send_valid", send_valid === exp_sv);
        check("pre-edge full",       full === exp_full);
        check("pre-edge sb_merged",  dut.sb_merged === (m_idx >= 0));
        if (exp_sv) begin
            check("pre-edge send_address", send_address === model[inflight].address);
            check("pre-edge send_value",   send_value   === model[inflight].value);
            check("pre-edge send_be",      send_be      === model[inflight].be);
        end

        expected = search(ld_a, ld_b, expected_value);
        check("load forward flag", ld_forward === (ld && expected == FORWARD));
        check("load partial flag", ld_partial === (ld && expected == PARTIAL));
        if (ld && expected == FORWARD)
            check("forwarded value", (ld_value & lane_mask(ld_b)) === (expected_value & lane_mask(ld_b)));
        if (ld) begin
            if (expected == FORWARD)      forwards++;
            else if (expected == PARTIAL) partials++;
            else                          no_matches++;
        end

        // The DUT drives the data port before this edge. Sample its actual handshake.
        if (observe_sends && send_valid && send_accepted) begin
            check("sent address is in the S1 window", (send_address < 16) && (send_address[1:0] == 0));
            if (send_address < 16)
                for (int lane = 0; lane < BYTES; lane++)
                    if (send_be[lane]) sent_mem[send_address >> 2][lane*8 +: 8] = send_value[lane*8 +: 8];
        end
        @(posedge clk);
        update_model(st, st_a, st_b, st_v, sa, wd);
        #1;
        st_valid = 1'b0;  ld_valid = 1'b0;  send_accepted = 1'b0;  write_done = 1'b0;
        #1;
        check_state();
    endtask

    task automatic do_idle();
        cycle(1'b0, '0, '0, '0, 1'b0, '0, '0, 1'b0, 1'b0);
    endtask

    task automatic do_store(input logic [AWIDTH-1:0] a, input logic [BYTES-1:0] b, input logic [DWIDTH-1:0] v);
        cycle(1'b1, a, b, v, 1'b0, '0, '0, 1'b0, 1'b0);
    endtask

    task automatic do_accept();
        cycle(1'b0, '0, '0, '0, 1'b0, '0, '0, 1'b1, 1'b0);
    endtask

    task automatic do_done();
        cycle(1'b0, '0, '0, '0, 1'b0, '0, '0, 1'b0, 1'b1);
    endtask

    task automatic do_accept_and_done();
        cycle(1'b0, '0, '0, '0, 1'b0, '0, '0, 1'b1, 1'b1);
    endtask

    task automatic do_load_expect(input logic [AWIDTH-1:0] a, input logic [BYTES-1:0] b,
                                  input result_t want, input logic [DWIDTH-1:0] v);
        st_valid = 1'b0;  ld_valid = 1'b1;  ld_address = a;  ld_be = b;
        send_accepted = 1'b0;  write_done = 1'b0;
        #1;
        check("expected forward flag", ld_forward === (want == FORWARD));
        check("expected partial flag", ld_partial === (want == PARTIAL));
        if (want == FORWARD)
            check("expected forwarded value", (ld_value & lane_mask(b)) === (v & lane_mask(b)));
        cycle(1'b0, '0, '0, '0, 1'b1, a, b, 1'b0, 1'b0);
    endtask

    // Drains all unsent and in-flight stores cleanly.
    task automatic drain();
        while (int'(model.size()) > inflight) do_accept();
        while (inflight > 0) do_done();
    endtask

    task automatic reset_between_edges();
        st_valid = 1'b0;  ld_valid = 1'b0;  send_accepted = 1'b0;  write_done = 1'b0;
        #2;
        rst = 1'b1;
        #1;
        check("reset empties SB at once",      empty === 1'b1 && int'(dut.sb_count) == 0);
        check("reset clears inflight at once", int'(dut.sb_inflight) == 0);
        check("reset clears send_valid",       send_valid === 1'b0);
        model.delete();
        inflight = 0;
        @(posedge clk);
        #1;
        rst = 1'b0;
        check_state();
    endtask

    task automatic clear_counters();
        forwards = 0;  partials = 0;  no_matches = 0;
        held_stores = 0;  merges = 0;  sends = 0;  dones = 0;  peak = 0;
    endtask

    //---------- Test sequence ----------//
    initial begin
        done = 1'b0;  errors = 0;  checks = 0;  rng = 32'(SEED);
        rst = 1'b1;  inflight = 0;
        st_valid = 1'b0;  ld_valid = 1'b0;  send_accepted = 1'b0;  write_done = 1'b0;
        st_address = '0;  st_value = '0;  st_be = '0;  ld_address = '0;  ld_be = '0;
        clear_counters();
        wait (start);
        $display("---- store buffer, depth %0d, merge %0d ----", DEPTH, MERGE);
        repeat (2) @(posedge clk);
        #1 rst = 1'b0;
        check_state();

        //--- Trivial ---
        begin_case("T1  allocate, send, accepted, then write_done frees entry");
        do_store(word_addr(1), WORD_BE, VALUE_A);
        check("1 unsent store", int'(dut.sb_count) == 1 && int'(dut.sb_inflight) == 0 && send_valid);
        do_accept();
        check("1 inflight store, nothing unsent", int'(dut.sb_count) == 1 && int'(dut.sb_inflight) == 1 && !send_valid && !empty);
        do_done();
        check("empty after write_done", empty && int'(dut.sb_count) == 0 && int'(dut.sb_inflight) == 0);
        end_case();

        begin_case("T2  a load with no matching store");
        do_load_expect(word_addr(2), WORD_BE, NONE, '0);
        do_store(word_addr(1), WORD_BE, VALUE_A);
        do_load_expect(word_addr(2), WORD_BE, NONE, '0);
        drain();
        end_case();

        begin_case("T3  sw then lw to the same word forwards while unsent");
        do_store(word_addr(3), WORD_BE, VALUE_A);
        do_load_expect(word_addr(3), WORD_BE, FORWARD, VALUE_A);
        drain();
        end_case();

        begin_case("T4  store to same word merges into unsent entry (when MERGE=1)");
        do_store(word_addr(4), 4'b0011, 32'h0000_1234);
        do_store(word_addr(4), 4'b1100, 32'h5678_0000);
        if (MERGE) begin
            check("merged into 1 entry", int'(dut.sb_count) == 1);
            do_load_expect(word_addr(4), WORD_BE, FORWARD, 32'h5678_1234);
        end else begin
            check("allocated 2 entries with MERGE=0", int'(dut.sb_count) == 2);
            do_load_expect(word_addr(4), 4'b1100, FORWARD, 32'h5678_0000);
        end
        drain();
        end_case();

        //--- Corner ---
        begin_case("C1  fill with in-flight stores, hold next store until done");
        for (int i = 0; i < DEPTH; i++) begin
            do_store(word_addr(i), WORD_BE, 32'(1000 + i));
            do_accept();
        end
        check("full and all inflight", full && int'(dut.sb_count) == DEPTH && int'(dut.sb_inflight) == DEPTH);
        do_store(word_addr(20), WORD_BE, VALUE_B);
        check("held store changes nothing", int'(dut.sb_count) == DEPTH);
        do_done();
        do_store(word_addr(20), WORD_BE, VALUE_B);
        check("accepted after one done", int'(dut.sb_count) == DEPTH);
        do_load_expect(word_addr(20), WORD_BE, FORWARD, VALUE_B);
        drain();
        end_case();

        begin_case("C2  forward from a store already sent (in flight) but not yet done");
        do_store(word_addr(5), WORD_BE, VALUE_A);
        do_accept();
        check("store is in flight", int'(dut.sb_inflight) == 1 && !empty);
        do_load_expect(word_addr(5), WORD_BE, FORWARD, VALUE_A);
        do_done();
        do_load_expect(word_addr(5), WORD_BE, NONE, '0);
        end_case();

        begin_case("C3  store whose youngest same-word entry is already sent takes a new entry");
        do_store(word_addr(6), WORD_BE, VALUE_A);
        do_accept();
        do_store(word_addr(6), WORD_BE, VALUE_B);
        check("took a second entry instead of merging into sent", int'(dut.sb_count) == 2 && int'(dut.sb_inflight) == 1);
        do_load_expect(word_addr(6), WORD_BE, FORWARD, VALUE_B);
        drain();
        end_case();

        begin_case("C4  merge into the entry offered at sb_send holds send_valid low");
        do_store(word_addr(7), 4'b0001, 32'h0000_00aa);
        // Drive a merge to word 7 on the same cycle; cycle() checks pre-edge send_valid == !MERGE.
        cycle(1'b1, word_addr(7), 4'b0010, 32'h0000_bb00, 1'b0, '0, '0, 1'b0, 1'b0);
        if (MERGE) begin
            check("send_valid resumes after merge with combined bytes",
                  send_valid && send_be == 4'b0011 && (send_value & 32'h0000_ffff) == 32'h0000_bbaa);
        end
        drain();
        end_case();

        begin_case("C5  merge while the SB is full is accepted (when MERGE=1)");
        for (int i = 0; i < DEPTH; i++) do_store(word_addr(i), 4'b0011, 32'(2000 + i));
        check("SB is full", full && int'(dut.sb_count) == DEPTH);
        do_store(word_addr(DEPTH - 1), 4'b1100, 32'hdead_0000);
        if (MERGE) begin
            do_load_expect(word_addr(DEPTH - 1), WORD_BE, FORWARD, {16'hdead, 16'(2000 + DEPTH - 1)});
        end else begin
            do_load_expect(word_addr(DEPTH - 1), 4'b1100, NONE, '0);
        end
        drain();
        end_case();

        begin_case("C6  sb + sb + sh into one word then lw forwards (partial -> forward)");
        do_store(word_addr(8), 4'b0001, 32'h0000_0011);
        do_load_expect(word_addr(8), WORD_BE, PARTIAL, '0);
        do_store(word_addr(8), 4'b0010, 32'h0000_2200);
        do_store(word_addr(8), 4'b1100, 32'h4433_0000);
        if (MERGE) begin
            check("all three merged into 1 entry", int'(dut.sb_count) == 1);
            do_load_expect(word_addr(8), WORD_BE, FORWARD, 32'h4433_2211);
        end
        drain();
        end_case();

        begin_case("C7  send_accepted_i and write_done_i on the same edge");
        do_store(word_addr(1), WORD_BE, VALUE_A);
        do_store(word_addr(2), WORD_BE, VALUE_B);
        do_accept();
        do_accept_and_done();
        check("count is 1, inflight is 1", int'(dut.sb_count) == 1 && int'(dut.sb_inflight) == 1);
        do_load_expect(word_addr(2), WORD_BE, FORWARD, VALUE_B);
        do_done();
        check("empty after second done", empty);
        do_store(word_addr(3), WORD_BE, VALUE_A);
        do_accept_and_done();
        check("first send completes immediately with no prior in-flight write",
              empty && int'(dut.sb_inflight) == 0);
        do_load_expect(word_addr(3), WORD_BE, NONE, '0);
        end_case();

        begin_case("C8  done order and youngest match across pointer wrap");
        for (int k = 0; k < 2 * DEPTH + 3; k++) begin
            do_store(word_addr(k % 3), WORD_BE, 32'(3000 + k));
            do_accept();
            do_done();
        end
        do_store(word_addr(9), WORD_BE, 32'haaaa_0001);
        do_accept();
        do_store(word_addr(9), WORD_BE, 32'hbbbb_0002);
        do_load_expect(word_addr(9), WORD_BE, FORWARD, 32'hbbbb_0002);
        drain();
        end_case();

        begin_case("C9  7x7 store/load sizes & lanes plus younger over older store");
        for (int s = 0; s < 7; s++) begin
            for (int l = 0; l < 7; l++) begin
                logic [DWIDTH-1:0] v;
                logic [BYTES-1:0]  overlap;
                v       = VALUE_A + 32'(s * 7 + l);
                overlap = LEGAL_BE[s] & LEGAL_BE[l];
                do_store(word_addr(1), LEGAL_BE[s], v);
                if (overlap == LEGAL_BE[l]) do_load_expect(word_addr(1), LEGAL_BE[l], FORWARD, v);
                else if (overlap == '0)     do_load_expect(word_addr(1), LEGAL_BE[l], NONE, '0);
                else                        do_load_expect(word_addr(1), LEGAL_BE[l], PARTIAL, '0);
                drain();
            end
        end
        // Younger disjoint store over sent older store
        do_store(word_addr(1), WORD_BE, VALUE_A);
        do_accept();
        do_store(word_addr(1), 4'b0010, 32'h0000_9900);
        do_load_expect(word_addr(1), 4'b0100, FORWARD, VALUE_A);
        do_load_expect(word_addr(1), WORD_BE, PARTIAL, '0);
        drain();
        end_case();

        //--- Invalid ---
`ifndef SB_SKIP_ILLEGAL
        begin_case("I1  send_accepted_i while nothing is offered is ignored");
        do_accept();
        check("count still 0", empty && int'(dut.sb_count) == 0);
        end_case();

        begin_case("I2  write_done_i with no store in flight is ignored");
        do_store(word_addr(1), WORD_BE, VALUE_A);
        do_done();
        check("unsent store still present", int'(dut.sb_count) == 1 && int'(dut.sb_inflight) == 0);
        drain();
        end_case();

        begin_case("I3  store with zero byte enables never matches or merges");
        do_store(word_addr(1), '0, VALUE_A);
        do_load_expect(word_addr(1), WORD_BE, NONE, '0);
        do_store(word_addr(1), '0, VALUE_B);
        check("zero-mask stores leave the buffer empty", empty);
        do_store(word_addr(1), WORD_BE, VALUE_A);
        do_store(word_addr(1), '0, VALUE_B);
        do_load_expect(word_addr(1), WORD_BE, FORWARD, VALUE_A);
        drain();
        end_case();
`endif

        begin_case("I4  async reset with unsent and in-flight stores clears all state");
        do_store(word_addr(0), WORD_BE, VALUE_A);
        do_accept();
        do_store(word_addr(1), WORD_BE, VALUE_B);
        reset_between_edges();
        do_load_expect(word_addr(0), WORD_BE, NONE, '0);
        do_load_expect(word_addr(1), WORD_BE, NONE, '0);
        end_case();

        //--- Non-trivial sequence ---
        begin_case("S1  seeded random run with 1..50 cycle in-order latency queue");
        begin
            int                cyc;
            int                done_q [$];       // scheduled write_done cycles (in order)
            logic [DWIDTH-1:0] gold_mem [4];     // architectural memory updated on allocate/merge
            observe_sends = 1;

            clear_counters();
            for (int w = 0; w < 4; w++) begin
                gold_mem[w] = '0;
                sent_mem[w] = '0;
            end

            for (cyc = 0; cyc < RANDOM_CYCLES; cyc++) begin
                int                kind;
                int                widx;
                logic [AWIDTH-1:0] a;
                logic [BYTES-1:0]  b;
                logic [DWIDTH-1:0] v;
                logic              sa;
                logic              wd;
                logic              st;
                logic              ld;
                int                m_idx;
                logic              exp_sv;
                logic              will_take_st;

                kind = rand_below(100);
                widx = rand_below(4);
                a    = word_addr(widx);
                b    = random_be();
                v    = random_value();

                st = (kind < 50);
                ld = (kind >= 50 && kind < 85);

                m_idx  = model_merge_idx(st, a, b);
                exp_sv = (int'(model.size()) > inflight) && !(m_idx >= 0 && m_idx == inflight);
                sa     = exp_sv && (rand_below(100) < 40);
                wd     = (done_q.size() > 0) && (done_q[0] <= cyc);

                will_take_st = st && ((m_idx >= 0) || (int'(model.size()) < DEPTH));

                // Update architectural memory if store is accepted or merged.
                if (will_take_st) begin
                    for (int k = 0; k < BYTES; k++)
                        if (b[k]) gold_mem[widx][k*8 +: 8] = v[k*8 +: 8];
                end

                // Schedule in-order completions. cycle() samples the actual send payload.
                if (sa) begin
                    int lat;
                    int finish_cyc;
                    lat = 1 + rand_below(50);
                    finish_cyc = cyc + lat;
                    if (done_q.size() > 0 && finish_cyc <= done_q[$])
                        finish_cyc = done_q[$] + 1;
                    done_q.push_back(finish_cyc);
                end

                if (wd) void'(done_q.pop_front());

                cycle(st, a, b, v, ld, a, b, sa, wd);
            end

            drain();
            observe_sends = 0;

            for (int w = 0; w < 4; w++)
                check("final memory word matches golden model", sent_mem[w] === gold_mem[w]);

            check("random run forwarded loads",     forwards > 0);
            check("random run met partial matches", partials > 0);
            check("random run filled SB",           peak == DEPTH);
            if (MERGE) check("random run performed merges", merges > 0);
            $display("  random: depth=%0d merge=%0d forwards=%0d partials=%0d merges=%0d sends=%0d dones=%0d peak=%0d",
                     DEPTH, MERGE, forwards, partials, merges, sends, dones, peak);
        end
        end_case();

        do_idle();
        $display("  depth %0d merge %0d: %0d checks, %0d errors", DEPTH, MERGE, checks, errors);
        done = 1'b1;
    end

endmodule : sb_test

module tb_store_buffer;

    localparam int HALF_CYCLE = 5;
    localparam int WATCHDOG   = 100_000_000;

    logic       clk = 1'b0;
    logic [7:0] start = '0;
    logic [7:0] done;
    int         err [8];

    always #HALF_CYCLE clk = ~clk;

    sb_test #(.DEPTH(2),  .MERGE(1'b0), .SEED(11)) r0 (.clk(clk), .start(start[0]), .done(done[0]), .errors(err[0]));
    sb_test #(.DEPTH(4),  .MERGE(1'b0), .SEED(22)) r1 (.clk(clk), .start(start[1]), .done(done[1]), .errors(err[1]));
    sb_test #(.DEPTH(8),  .MERGE(1'b0), .SEED(33)) r2 (.clk(clk), .start(start[2]), .done(done[2]), .errors(err[2]));
    sb_test #(.DEPTH(16), .MERGE(1'b0), .SEED(44)) r3 (.clk(clk), .start(start[3]), .done(done[3]), .errors(err[3]));
    sb_test #(.DEPTH(2),  .MERGE(1'b1), .SEED(55)) r4 (.clk(clk), .start(start[4]), .done(done[4]), .errors(err[4]));
    sb_test #(.DEPTH(4),  .MERGE(1'b1), .SEED(66)) r5 (.clk(clk), .start(start[5]), .done(done[5]), .errors(err[5]));
    sb_test #(.DEPTH(8),  .MERGE(1'b1), .SEED(77)) r6 (.clk(clk), .start(start[6]), .done(done[6]), .errors(err[6]));
    sb_test #(.DEPTH(16), .MERGE(1'b1), .SEED(88)) r7 (.clk(clk), .start(start[7]), .done(done[7]), .errors(err[7]));

    initial begin
        int total_errors;
        total_errors = 0;
        for (int i = 0; i < 8; i++) begin
            start[i] = 1'b1;
            wait (done[i]);
            total_errors += err[i];
        end
        $display("Total errors across depths 2,4,8,16 x merge 0,1: %0d", total_errors);
        if (total_errors == 0) begin
            $display("Test Passed");
            $finish;
        end else begin
            $display("Test Failed");
            $fatal(1, "tb_store_buffer: %0d check(s) failed", total_errors);
        end
    end

    initial begin
        #WATCHDOG;
        $display("Simulation TIMEOUT");
        $fatal(1, "tb_store_buffer: watchdog expired");
    end

endmodule : tb_store_buffer
