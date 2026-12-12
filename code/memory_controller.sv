/*
 * Module: memory_controller
 *
 * Description: Byte-addressable memory controller between the MEM stage and
 *              data memory.
 *   - Address: subtracts the base address and clears the byte offset, giving
 *     the word-aligned, base-relative address that memory and the SB use.
 *   - Stores: places the store data on its byte lanes (sb, sh, sw) and sets the
 *     matching byte enables.
 *   - Loads: shifts the word down by the byte offset and sign- or zero-extends
 *     a byte or halfword (lb, lbu, lh, lhu, lw).
 *   memory validates range and natural alignment before enabling either access.
 *
 * Inputs:
 *   1) rst         - Reset: load data reads as zero
 *   2) addr_i      - Byte address of the load or store
 *   3) data_i      - Store data, from rs2
 *   4) mem_data_i  - Word read from memory or forwarded by the SB
 *   5) funct3_i    - Access size and sign
 *   6) memren_i    - The instruction in MEM is a load
 *   7) memwren_i   - The instruction in MEM is a store
 *
 * Outputs:
 *   1) waddr_o     - Word-aligned, base-relative byte address
 *   2) wdata_o     - Store data on its byte lanes (zero when not a store)
 *   3) rdata_o     - Loaded data, shifted and extended (zero when not a load)
 *   4) byteen_o    - Byte enables of the store (zero when not a store)
 */

`include "constants.svh"

module memory_controller #(
    parameter int AWIDTH = XLEN,                               // address width
    parameter int DWIDTH = XLEN,                               // data width
    parameter int OWIDTH = 2,                                // width of the byte offset in a word
    parameter logic [AWIDTH-1:0] BASE_ADDR = MEM_BASE_ADDR   // address of the first byte of memory
) (
    input  logic                  rst,          // reset: load data reads as zero
    input  logic [AWIDTH-1:0]     addr_i,       // byte address of the access
    input  logic [DWIDTH-1:0]     data_i,       // store data
    input  logic [DWIDTH-1:0]     mem_data_i,   // word from memory or from the SB
    input  logic [FUNCT3_W-1:0]            funct3_i,     // access size and sign
    input  logic                  memren_i,     // the access is a load
    input  logic                  memwren_i,    // the access is a store
    output logic [AWIDTH-1:0]     waddr_o,      // word-aligned, base-relative address
    output logic [DWIDTH-1:0]     wdata_o,      // store data on its byte lanes
    output logic [DWIDTH-1:0]     rdata_o,      // loaded data, shifted and extended
    output logic [(DWIDTH/8)-1:0] byteen_o      // byte enables of the store
);

    localparam int BYTES = DWIDTH / 8;   // bytes per word

    logic [AWIDTH-1:0] address;          // base-relative byte address
    logic [OWIDTH-1:0] byte_offset;      // byte within the word
    logic [DWIDTH-1:0] shifted_data;     // loaded word shifted down to byte 0 (zero when not a load)
    logic [DWIDTH-1:0] store_data;       // store data repeated across the lanes of its size
    logic [BYTES-1:0]  store_size_be;    // byte enables of the store size, before the offset

    //---------- Address ----------//
    assign address     = addr_i - BASE_ADDR;
    assign waddr_o     = {address[AWIDTH-1:OWIDTH], {OWIDTH{1'b0}}};
    assign byte_offset = address[OWIDTH-1:0];

    //---------- Loads: shift, then sign- or zero-extend ----------//
    // Move the selected load bytes to the low end of the word.
    assign shifted_data = (memren_i && !rst) ? (mem_data_i >> (byte_offset * 8)) : '0;

    // Extend a loaded byte or half word according to its signed or unsigned instruction.
    always_comb begin : load_format
        case (funct3_i)
            `F3_LB  : rdata_o = {{(DWIDTH-8){shifted_data[7]}},   shifted_data[7:0]};
            `F3_LBU : rdata_o = {{(DWIDTH-8){1'b0}},              shifted_data[7:0]};
            `F3_LH  : rdata_o = {{(DWIDTH-16){shifted_data[15]}}, shifted_data[15:0]};
            `F3_LHU : rdata_o = {{(DWIDTH-16){1'b0}},             shifted_data[15:0]};
            `F3_LW  : rdata_o = shifted_data;
            default : rdata_o = '0;
        endcase
    end

    //---------- Stores: place the data on its byte lanes ----------//
    always_comb begin : store_lanes
        case (funct3_i)
            // Prepare store data and an initial mask for the requested size.
            `F3_SB  : begin store_data = {(DWIDTH/8){data_i[7:0]}};   store_size_be = BYTES'(1); end
            `F3_SH  : begin store_data = {(DWIDTH/16){data_i[15:0]}}; store_size_be = BYTES'(3); end
            `F3_SW  : begin store_data = data_i;                      store_size_be = '1;        end
            default : begin store_data = '0;                          store_size_be = '0;        end
        endcase
    end

    // Drive store data and shift its byte mask to the addressed lane.
    assign wdata_o  = memwren_i ? store_data : '0;
    assign byteen_o = memwren_i ? (store_size_be << byte_offset) : '0;

endmodule : memory_controller
