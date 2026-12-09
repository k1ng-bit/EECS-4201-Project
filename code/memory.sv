/*
 * Module: memory
 *
 * Description: MEM-stage memory unit: the lecture's "memory FU" (lec10 slide 47),
 *              built from three parts.
 *   1) memory_controller - word-aligns the address, places store data on its
 *                          byte lanes, and formats (shifts and extends) load data.
 *   2) store_buffer (SB) - holds stores so the pipeline keeps going while they are
 *                          written to memory in the background (lec13 slide 65).
 *                          Loads search it first and get forwarded data on a match.
 *   3) main_memory       - an instruction port and a pipelined data port.
 *
 *   How a store drains to memory, one signal per event:
 *     send      - the SB offers its oldest unsent store         (sb_send_valid)
 *     accepted  - the data port takes it this cycle            (sb_send_accepted)
 *     done      - DATA_LAT cycles later memory finishes writing
 *                 it, and the SB may free the entry            (sb_write_done)
 *
 *   The data port takes one request per cycle, so a load's read and an SB store
 *   compete for it (lecture 7, "resource needed twice in one cycle"):
 *     - a load that found no SB match sends its read first;
 *     - otherwise the SB sends its oldest unsent store.
 *   The port is pipelined, so a load waiting for its word does not block it and
 *   the SB keeps draining behind the read.
 *
 *   data_ready_o tells the hazard unit that the access in MEM is finished:
 *     - a store, once the SB takes it (the SB is not full);
 *     - a load, once the SB forwards it or its read returns (dmem_rvalid).
 *   Otherwise MEM waits: a full SB, a partial SB match, or a read in flight.
 *
 *   Built with -DNO_STORE_BUFFER (the baseline for the measurements) there is no
 *   SB: the store in MEM sends its own write and waits until it is done.
 *
 * Inputs:
 *   1) clk, rst         - Clock and asynchronous active-high reset
 *   2) pc_i             - Instruction address (IF stage)
 *   3) addr_i           - Data address (MEM stage)
 *   4) data_i           - Store data (MEM stage)
 *   5) funct3_i         - Access size and sign: byte, halfword or word
 *   6) memren_i         - The instruction in MEM is a load
 *   7) memwren_i        - The instruction in MEM is a store
 *   8) insnen_i         - Instruction read enable
 *   9) insn_taken_i     - The core moved the PC (starts a new fetch)
 *
 * Outputs:
 *   1) insn_ready_o     - The instruction for pc_i is ready
 *   2) insn_o           - Fetched instruction
 *   3) data_ready_o     - The load or store in MEM is finished
 *   4) data_o           - Loaded data, shifted and sign- or zero-extended
 *   5) sb_empty_o       - Every store has been written to memory (a FENCE may go on)
 *
 * TODO: start a load's read in parallel with the SB search (lec10 "in parallel")
 *       and drop the word when the SB forwards, to save one cycle per read.
 */

`include "constants.svh"

module memory #(
    parameter int AWIDTH = XLEN,                               // address width
    parameter int DWIDTH = XLEN,                               // data width
    parameter int OWIDTH = 2,                                // width of the byte offset in a word
    parameter logic [AWIDTH-1:0] BASE_ADDR = MEM_BASE_ADDR,  // address of the first byte of memory
    parameter int SB_ENTRIES = SB_DEPTH,                     // number of store buffer entries
    parameter int FETCH_LAT  = FETCH_LATENCY,                // cycles from a new PC to its instruction
    parameter int DATA_LAT   = DATA_LATENCY                  // cycles from a data request to its result
) (
    input  logic              clk,            // clock
    input  logic              rst,            // asynchronous active-high reset
    input  logic [AWIDTH-1:0] pc_i,           // instruction address
    input  logic [AWIDTH-1:0] addr_i,         // data address
    input  logic [DWIDTH-1:0] data_i,         // data to write to memory
    input  logic [FUNCT3_W-1:0]        funct3_i,       // access size and sign
    input  logic              memren_i,       // the instruction in MEM is a load
    input  logic              memwren_i,      // the instruction in MEM is a store
    input  logic              insnen_i,       // instruction read enable
    input  logic              insn_taken_i,   // 1 = start a new fetch
    output logic              insn_ready_o,   // 1 = the instruction for pc_i is ready
    output logic [DWIDTH-1:0] insn_o,         // fetched instruction
    output logic              data_ready_o,   // 1 = the load or store in MEM is finished
    output logic [DWIDTH-1:0] data_o,         // loaded data, formatted
    output logic              sb_empty_o      // 1 = every store has been written to memory
);

    localparam int BYTES = DWIDTH / 8;   // bytes per word

    // memory_controller outputs
    logic [AWIDTH-1:0] mem_address;       // word-aligned, base-relative address of the MEM access
    logic [DWIDTH-1:0] store_value;       // store data placed on its byte lanes
    logic [BYTES-1:0]  store_be;          // byte enables of the store in MEM
    logic              access_ok;         // in bounds and naturally aligned for this size
    logic              load_access;       // allowed to search the SB or request a read
    logic              store_access;      // allowed to allocate or write
    // Load path
    logic [OWIDTH-1:0] mem_offset;        // byte offset of the access within its word
    logic [BYTES-1:0]  load_be;           // bytes of the word the load in MEM reads
    logic [DWIDTH-1:0] load_word;         // word given to the load formatter
    // Store buffer
    logic              sb_forward;        // the SB forwards the load
    logic              sb_partial;        // the SB only partly covers the load: interlock
    logic [DWIDTH-1:0] sb_value;          // forwarded word, on its byte lanes
    logic              sb_full;           // the SB has no free entry
    logic              sb_send_valid;     // send: the SB offers its oldest unsent store
    logic [AWIDTH-1:0] sb_send_address;   // address of that store
    logic [DWIDTH-1:0] sb_send_value;     // value of that store, on its byte lanes
    logic [BYTES-1:0]  sb_send_be;        // byte enables of that store
    logic              sb_send_accepted;  // accepted: the data port took that store this cycle
    logic              sb_write_done;     // done: memory finished the oldest sent write
    logic              store_done;        // the store in MEM is finished
    // Data port
    logic              load_read_sent;    // the load in MEM has sent its read and waits for the word
    logic              load_needs_read;   // the load found no SB match and has not sent its read
    logic              port_load;         // the data port carries the load's read this cycle
    logic              port_store;        // the data port carries the SB's store this cycle
    logic              dmem_req_valid;    // a request on the data port this cycle
    logic              dmem_req_ready;    // memory takes a request this cycle
    logic              dmem_req_write;    // 1 = the request is a write
    logic [AWIDTH-1:0] dmem_req_addr;     // address of the request
    logic              dmem_rvalid;       // a read finished this cycle
    logic [DWIDTH-1:0] dmem_rdata;        // the word of that read
    logic              dmem_wdone;        // a write finished this cycle
    logic              mem_idle;          // no request is in the memory pipeline (drain check)

    // Bytes a load reads: one, two or four, starting at the byte offset.
    function automatic logic [BYTES-1:0] load_byte_enables(input logic [FUNCT3_W-1:0] funct3,
                                                           input logic [OWIDTH-1:0] offset);
        case (funct3)
            `F3_LB, `F3_LBU: return BYTES'({1{1'b1}}) << offset;   // one byte
            `F3_LH, `F3_LHU: return BYTES'({2{1'b1}}) << offset;   // two bytes
            default:         return {BYTES{1'b1}} << offset;       // whole word
        endcase
    endfunction

    // This core has no exception handler. An unmapped or misaligned load reads
    // zero and a store has no effect, even when the same tag is present in the SB.
    // The aligned word address is unsigned and base-relative, so underflow is out of range.
    // Admit memory operations only when the address and size are valid.
    assign access_ok = (mem_address < AWIDTH'(RAM_BYTES)) &&
                       ((funct3_i[1:0] == 2'b00) ||
                        ((funct3_i[1:0] == 2'b01) && !mem_offset[0]) ||
                        ((funct3_i == `F3_LW) && (mem_offset == '0)));
    assign load_access  = memren_i && access_ok;
    assign store_access = memwren_i && access_ok;

    memory_controller #(
        .AWIDTH(AWIDTH),
        .DWIDTH(DWIDTH),
        .OWIDTH(OWIDTH),
        .BASE_ADDR(BASE_ADDR)
    ) mem_con (
        .rst(rst),
        .addr_i(addr_i),
        .data_i(data_i),
        .mem_data_i(load_word),
        .funct3_i(funct3_i),
        .memren_i(load_access),
        .memwren_i(store_access),
        .waddr_o(mem_address),
        .wdata_o(store_value),
        .rdata_o(data_o),
        .byteen_o(store_be)
    );

    //---------- Load path ----------//
    assign mem_offset = OWIDTH'(addr_i - BASE_ADDR);
    assign load_be    = load_byte_enables(funct3_i, mem_offset);
    // A forwarded word goes through the same formatter as a word read from memory.
    assign load_word  = sb_forward ? sb_value : dmem_rdata;

`ifndef NO_STORE_BUFFER
    //---------- Store buffer ----------//
    store_buffer #(
        .AWIDTH(AWIDTH),
        .DWIDTH(DWIDTH),
        .DEPTH(SB_ENTRIES)
    ) sb (
        .clk(clk),
        .rst(rst),
        .st_valid_i(store_access),
        .st_address_i(mem_address),
        .st_value_i(store_value),
        .st_be_i(store_be),
        .ld_valid_i(load_access),
        .ld_address_i(mem_address),
        .ld_be_i(load_be),
        .ld_forward_o(sb_forward),
        .ld_value_o(sb_value),
        .ld_partial_o(sb_partial),
        .send_valid_o(sb_send_valid),
        .send_address_o(sb_send_address),
        .send_value_o(sb_send_value),
        .send_be_o(sb_send_be),
        .send_accepted_i(sb_send_accepted),
        .write_done_i(sb_write_done),
        .full_o(sb_full),
        .empty_o(sb_empty_o)
    );

    assign sb_write_done = dmem_wdone;              // memory finishes writes in the order sent
    assign store_done    = store_access && !sb_full;   // a store is finished once the SB takes it
`else
    //---------- Baseline without an SB: each store waits for its own write ----------//
    logic store_sent;   // the store in MEM has sent its write and waits for it to finish

    always_ff @(posedge clk or posedge rst) begin : baseline_store
        if (rst)                   store_sent <= 1'b0;
        else if (dmem_wdone)       store_sent <= 1'b0;
        else if (sb_send_accepted) store_sent <= 1'b1;
    end

    assign sb_forward      = 1'b0;
    assign sb_partial      = 1'b0;
    assign sb_value        = '0;
    assign sb_full         = 1'b0;
    assign sb_send_valid   = store_access && !store_sent;
    assign sb_send_address = mem_address;
    assign sb_send_value   = store_value;
    assign sb_send_be      = store_be;
    assign sb_write_done   = dmem_wdone;
    assign store_done      = store_access && store_sent && dmem_wdone;
    assign sb_empty_o      = 1'b1;
`endif

    //---------- Data port: one request per cycle, a load's read first ----------//
    // Choose one data-port request, giving a pending load priority.
    assign load_needs_read  = load_access && !sb_forward && !sb_partial && !load_read_sent;
    assign port_load        = load_needs_read;
    assign port_store       = sb_send_valid && !port_load;
    assign dmem_req_valid   = port_load || port_store;
    assign dmem_req_write   = port_store;
    assign dmem_req_addr    = port_store ? sb_send_address : mem_address;
    assign sb_send_accepted = port_store && dmem_req_ready;

    // A load's read is in flight from the cycle memory takes it until its word returns.
    always_ff @(posedge clk or posedge rst) begin : load_read_tracker
        if (rst)                              load_read_sent <= 1'b0;
        else if (dmem_rvalid)                 load_read_sent <= 1'b0;
        else if (port_load && dmem_req_ready) load_read_sent <= 1'b1;
    end

    //---------- MEM completion for the hazard unit ----------//
    assign data_ready_o = ((memren_i || memwren_i) && !access_ok) || store_done
                       || (load_access && (sb_forward || (load_read_sent && dmem_rvalid)));

    main_memory #(
        .AWIDTH(AWIDTH),
        .DWIDTH(DWIDTH),
        .BASE_ADDR(BASE_ADDR),
        .FETCH_LAT(FETCH_LAT),
        .DATA_LAT(DATA_LAT)
    ) ram (
        .clk(clk),
        .rst(rst),
        .pc_i(pc_i),
        .insnen_i(insnen_i),
        .insn_taken_i(insn_taken_i),
        .insn_ready_o(insn_ready_o),
        .insn_o(insn_o),
        .dmem_req_valid_i(dmem_req_valid),
        .dmem_req_write_i(dmem_req_write),
        .dmem_req_addr_i(dmem_req_addr),
        .dmem_req_wdata_i(sb_send_value),
        .dmem_req_be_i(sb_send_be),
        .dmem_req_ready_o(dmem_req_ready),
        .dmem_rvalid_o(dmem_rvalid),
        .dmem_rdata_o(dmem_rdata),
        .dmem_wdone_o(dmem_wdone),
        .dmem_idle_o(mem_idle)
    );

`ifndef SYNTHESIS
    // Only one read is ever in flight: the one the load in MEM is waiting for.
    a_rvalid_has_load: assert property (@(posedge clk) disable iff (rst)
                                        dmem_rvalid |-> (memren_i && load_read_sent));
    // MEM holds one instruction, so a load and a store never wait together.
    a_one_access: assert property (@(posedge clk) disable iff (rst) !(memren_i && memwren_i));
`endif

endmodule : memory
