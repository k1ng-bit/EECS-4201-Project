/*
 * Module: main_memory
 *
 * Description: Byte-addressable main memory with an instruction port and a
 *              pipelined data port (milestone feedback).
 *
 *   Instruction port: the word at pc_i is ready FETCH_LAT cycles after the core
 *   moves the PC (insn_taken_i). With FETCH_LAT = 1 it arrives on the next edge.
 *
 *   Data port: takes one request per cycle, a read or a write, and finishes each
 *   one DATA_LAT cycles later, in the order taken:
 *     cycle c             dmem_req_valid_i and dmem_req_ready_o: memory takes it
 *     cycle c + DATA_LAT  the request is in the last stage:
 *                           a read returns its word (dmem_rvalid_o, dmem_rdata_o);
 *                           a write finishes (dmem_wdone_o) and updates the array
 *                           on the edge that ends the cycle.
 *   Every request touches the array in the last stage and no request passes
 *   another, so a read always sees every write taken before it.
 *
 * Inputs:
 *   1) clk, rst          - Clock and asynchronous active-high reset
 *   2) pc_i              - Instruction address
 *   3) insnen_i          - Instruction read enable
 *   4) insn_taken_i      - The core moved the PC this cycle: start a new fetch
 *   5) dmem_req_valid_i  - A data request this cycle
 *   6) dmem_req_write_i  - 1 = write, 0 = read
 *   7) dmem_req_addr_i   - Word-aligned, base-relative byte address
 *   8) dmem_req_wdata_i  - Write data on its byte lanes
 *   9) dmem_req_be_i     - Byte enables of a write
 *
 * Outputs:
 *   1) insn_ready_o      - The instruction at pc_i has arrived
 *   2) insn_o            - The instruction
 *   3) dmem_req_ready_o  - Memory takes a request this cycle (0 only during reset)
 *   4) dmem_rvalid_o     - A read finished this cycle
 *   5) dmem_rdata_o      - The word of that read
 *   6) dmem_wdone_o      - A write finished this cycle
 *   7) dmem_idle_o       - No request is in the pipeline
 *
 * TODO: pipeline the instruction port as well, so a fetch can start every cycle
 *       (today the next fetch starts only when the PC moves, so CPI is at least 2).
 * TODO: map the array to an SRAM macro in synthesis instead of flip-flops.
 */

`include "constants.svh"

module main_memory #(
    parameter int AWIDTH = 32,                          // address width
    parameter int DWIDTH = 32,                          // data width
    parameter int LINECOUNT = 1000,                     // words read from the program image
    parameter logic [AWIDTH-1:0] BASE_ADDR = MEM_BASE_ADDR, // address of the first byte of memory
    parameter int FETCH_LAT = FETCH_LATENCY,            // cycles from a new PC to its instruction
    parameter int DATA_LAT  = DATA_LATENCY              // cycles from a data request to its result
) (
    input  logic                    clk,               // clock
    input  logic                    rst,               // asynchronous active-high reset
    // Instruction port
    input  logic [AWIDTH-1:0]       pc_i,              // instruction address
    input  logic                    insnen_i,          // instruction read enable
    input  logic                    insn_taken_i,      // the PC moved this cycle: start a new fetch
    output logic                    insn_ready_o,      // the instruction at pc_i has arrived
    output logic [DWIDTH-1:0]       insn_o,            // the instruction
    // Data port: request
    input  logic                    dmem_req_valid_i,  // a data request this cycle
    input  logic                    dmem_req_write_i,  // 1 = write, 0 = read
    input  logic [AWIDTH-1:0]       dmem_req_addr_i,   // word-aligned, base-relative byte address
    input  logic [DWIDTH-1:0]       dmem_req_wdata_i,  // write data on its byte lanes
    input  logic [(DWIDTH/8)-1:0]   dmem_req_be_i,     // byte enables of a write
    output logic                    dmem_req_ready_o,  // memory takes a request this cycle
    // Data port: results
    output logic                    dmem_rvalid_o,     // a read finished this cycle
    output logic [DWIDTH-1:0]       dmem_rdata_o,      // the word of that read
    output logic                    dmem_wdone_o,      // a write finished this cycle
    output logic                    dmem_idle_o        // no request is in the pipeline
);

    localparam int BYTES = DWIDTH / 8;   // bytes per word
`ifdef SYNTHESIS
    localparam int MEM_BYTES = 1024;     // a small array keeps synthesis fast
`else
    localparam int MEM_BYTES = `MEM_DEPTH;
`endif
    localparam int MEM_WORDS = MEM_BYTES / BYTES;   // words in the array

    // One data request on its way through the pipeline.
    typedef struct packed {
        logic              valid;   // a request is in this stage
        logic              write;   // 1 = write, 0 = read
        logic [AWIDTH-1:0] addr;    // word-aligned, base-relative byte address
        logic [DWIDTH-1:0] wdata;   // write data on its byte lanes
        logic [BYTES-1:0]  be;      // byte enables of a write
    } dmem_req_t;

    logic [DWIDTH-1:0] main_memory [0:MEM_WORDS-1];   // the memory array, one word per entry

`ifndef SYNTHESIS
    logic [DWIDTH-1:0] temp_memory [0:LINECOUNT-1];   // program image, read from MEM_PATH

    // Loads the program image into the array (simulation only).
    initial begin
        string mem_path;
        if ($value$plusargs("MEM_PATH=%s", mem_path))
            $readmemh(mem_path, temp_memory);
`ifdef MEM_PATH
        else if (`MEM_PATH != "")
            $readmemh(`MEM_PATH, temp_memory);
`endif
        else
            $fatal(1, "MEM_PATH not provided");
        for (int i = 0; i < MEM_WORDS; i++)
            main_memory[i] = (i < LINECOUNT) ? temp_memory[i] : '0;
        $display("MEMORY: Loaded program");
    end
`endif

    //---------- Instruction port ----------//
    int                f_wait_cnt;    // cycles since the PC moved, stops at FETCH_LAT
    logic [AWIDTH-1:0] pc_word;       // word index of pc_i
    logic              pc_in_range;   // pc_i lies inside memory

    // Fetch waiter: counts the cycles since the core moved the PC.
    always_ff @(posedge clk or posedge rst) begin : fetch_waiter
        if (rst)                          f_wait_cnt <= 0;
        else if (insn_taken_i)            f_wait_cnt <= 0;
        else if (f_wait_cnt != FETCH_LAT) f_wait_cnt <= f_wait_cnt + 1;
    end

    assign insn_ready_o = (f_wait_cnt == FETCH_LAT);
    assign pc_word      = (pc_i - BASE_ADDR) >> 2;
    assign pc_in_range  = (pc_i >= BASE_ADDR) && (pc_i + 32'd3 < BASE_ADDR + MEM_BYTES);

    // Instruction read: the word at pc_i, or INSN_OUT_OF_RANGE outside memory.
    always_ff @(posedge clk or posedge rst) begin : insn_read
        if (rst) insn_o <= '0;
        else     insn_o <= !insnen_i   ? '0
                         : pc_in_range ? main_memory[pc_word]
                         :               INSN_OUT_OF_RANGE;
    end

`ifndef SYNTHESIS
    // Reports a fetch outside memory (simulation only).
    always_ff @(posedge clk) begin : insn_range_report
        if (!rst && insnen_i && !pc_in_range)
            $display("IMEMORY: OOB read @0x%08h (mapped 0x%08h)", pc_i, pc_word);
    end
`endif

    //---------- Data port: DATA_LAT pipeline stages ----------//
    dmem_req_t         dmem_pipe [DATA_LAT];   // stage k holds a request taken k + 1 cycles ago
    dmem_req_t         dmem_in;                // the request taken this cycle
    dmem_req_t         dmem_last;              // the request in the last stage
    logic [DATA_LAT-1:0] stage_valid;          // valid bit of each stage
    logic [AWIDTH-1:0] last_word;              // word index of the request in the last stage
    logic              last_in_range;          // that word lies inside memory

    assign dmem_req_ready_o = !rst;
    assign dmem_in   = '{valid: dmem_req_valid_i && dmem_req_ready_o, write: dmem_req_write_i,
                         addr: dmem_req_addr_i, wdata: dmem_req_wdata_i, be: dmem_req_be_i};
    assign dmem_last = dmem_pipe[DATA_LAT-1];

    // Each cycle every request moves one stage on; a new request enters stage 0.
    always_ff @(posedge clk or posedge rst) begin : dmem_pipeline
        if (rst) begin
            for (int k = 0; k < DATA_LAT; k++) dmem_pipe[k] <= '0;
        end else begin
            dmem_pipe[0] <= dmem_in;
            for (int k = 1; k < DATA_LAT; k++) dmem_pipe[k] <= dmem_pipe[k-1];
        end
    end

    for (genvar k = 0; k < DATA_LAT; k++) begin : g_stage_valid
        assign stage_valid[k] = dmem_pipe[k].valid;
    end

    //---------- Data port: the last stage ----------//
    assign dmem_idle_o   = (stage_valid == '0);
    assign last_word     = dmem_last.addr >> 2;
    assign last_in_range = (last_word < AWIDTH'(MEM_WORDS));
    assign dmem_rvalid_o = dmem_last.valid && !dmem_last.write;
    assign dmem_rdata_o  = last_in_range ? main_memory[last_word] : '0;
    assign dmem_wdone_o  = dmem_last.valid && dmem_last.write;

    // Array write: a finishing write updates its enabled bytes. The array itself has
    // no reset, because it holds the loaded program (an open question for the final
    // meeting); during reset no request is valid, so nothing is written.
    always_ff @(posedge clk) begin : dmem_array_write
        if (dmem_wdone_o && last_in_range)
            for (int b = 0; b < BYTES; b++)
                if (dmem_last.be[b]) main_memory[last_word][b*8 +: 8] <= dmem_last.wdata[b*8 +: 8];
    end

`ifndef SYNTHESIS
    // The pipeline needs at least one stage, and a fetch at least one cycle.
    initial assert ((DATA_LAT >= 1) && (FETCH_LAT >= 1))
        else $fatal(1, "main_memory: FETCH_LAT and DATA_LAT must be at least 1");
`endif

endmodule : main_memory
