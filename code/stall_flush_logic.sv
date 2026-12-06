
/*
 * Module: stall_flush_logic
 *
 * Description:
 * Hazard unit for the five-stage in-order RV32I pipeline.
 *
 * Pipeline registers:
 * F/D = Fetch/Decode
 * D/X = Decode/Execute
 * X/M = Execute/Memory
 * M/W = Memory/Writeback
 *
 * Stall table:
 *
 * Stall          Condition                         PC    F/D    D/X    X/M    M/W
 * ------------------------------------------------------------------------------
 * Full SB        X/M STORE, SB full, no merge      Hold  Hold   Hold   Hold   NOP
 * Partial match  X/M LOAD, SB partial match        Hold  Hold   Hold   Hold   NOP
 * Load read      X/M LOAD, data not ready          Hold  Hold   Hold   Hold   NOP
 * FENCE          F/D FENCE and older store exists  Hold  Hold   NOP    -      -
 * Fetch wait     Instruction not ready             Hold  NOP    -      -      -
 * RAW            Source depends on older result    Hold  Hold   NOP    -      -
 *
 * The first three conditions use the existing m_data_ready signal.
 *
 * FENCE waits until:
 *   1. No older store remains in D/X.
 *   2. No older store remains in X/M.
 *   3. The store buffer is empty.
 *
 * An older branch or jump redirect in D/X takes priority over
 * a FENCE in F/D because the FENCE is then on the wrong path.
 *
 * "Hold" means disable a pipeline register.
 * "NOP" means insert a no-operation instruction.
 *
 * TODO: Add EX/MEM and MEM/WB data forwarding paths to remove RAW stalls.
 * TODO: Support FENCE.I instruction-cache synchronization when I$ is added.
 */

`include "constants.svh"

module stall_flush_logic (

    // IF stage: instruction fetch status
    input  logic       insn_ready_i,       // IF has the instruction at the current PC

    // F/D stage: source registers of the instruction in decode
    input  logic [REG_IDX_W-1:0] id_rs1_i, // first source index in decode
    input  logic [REG_IDX_W-1:0] id_rs2_i, // second source index in decode
    input  logic       id_rs1_valid_i,     // decode actually consumes rs1
    input  logic       id_rs2_valid_i,     // decode actually consumes rs2
    input  logic       c_is_fence_i,       // decode holds a data FENCE

    // D/X stage: instruction currently in execute
    input  logic [REG_IDX_W-1:0] d_x_rd_i, // destination of the instruction in EX
    input  logic       d_x_regwren_i,      // EX will write its destination
    input  logic       d_x_memwren_i,      // EX holds an older store
    input  logic       d_x_brtaken_i,      // EX resolved a taken conditional branch
    input  logic       d_x_is_jump_i,      // EX resolved an unconditional jump

    // X/M stage: instruction currently in memory
    input  logic [REG_IDX_W-1:0] x_m_rd_i, // destination of the instruction in MEM
    input  logic       x_m_regwren_i,      // MEM will write its destination
    input  logic       x_m_memren_i,       // MEM holds a load
    input  logic       x_m_memwren_i,      // MEM holds a store
    input  logic       m_data_ready_i,     // the memory operation may advance

    // Store buffer status
    input  logic       m_sb_empty_i,       // every buffered store has finished writing

    // Program counter control
    output logic       pc_en_o,            // advance or redirect the PC

    // F/D pipeline register controls
    output logic       f_d_stall_o,        // retain the decoded instruction
    output logic       f_d_flush_o,        // discard the wrong-path fetch
    output logic       f_d_bubble_o,       // insert a NOP for an unavailable fetch

    // D/X pipeline register controls
    output logic       d_x_stall_o,        // hold EX during a memory wait
    output logic       d_x_flush_o,        // insert a bubble into EX

    // X/M pipeline register controls
    output logic       x_m_stall_o,        // hold the current memory operation
    output logic       x_m_flush_o,        // always low because redirects resolve in EX

    // M/W pipeline register control
    output logic       m_w_flush_o         // insert a bubble into WB
);

    // Internal hazard conditions
    logic d_x_hazard;   // decode depends on an EX destination
    logic x_m_hazard;   // decode depends on a MEM destination
    logic data_hazard;   // a source value has not reached WB
    logic control_hazard;   // EX redirects the PC
    logic mem_wait;   // MEM must hold its current access
    logic fetch_wait;   // IF is waiting for the instruction at the current PC
    logic fence_wait;   // a correct-path FENCE waits for an older store

    // RAW hazard: F/D reads a register written by D/X.
    assign d_x_hazard =
        d_x_regwren_i &&
        (d_x_rd_i != REG_X0) &&
        ((id_rs1_valid_i && (id_rs1_i == d_x_rd_i)) ||
         (id_rs2_valid_i && (id_rs2_i == d_x_rd_i)));

    // RAW hazard: F/D reads a register written by X/M.
    assign x_m_hazard =
        x_m_regwren_i &&
        (x_m_rd_i != REG_X0) &&
        ((id_rs1_valid_i && (id_rs1_i == x_m_rd_i)) ||
         (id_rs2_valid_i && (id_rs2_i == x_m_rd_i)));

    // Combine the unresolved register dependencies.
    assign data_hazard = d_x_hazard || x_m_hazard;

    // Older branch or jump resolved in D/X redirects execution.
    assign control_hazard = d_x_brtaken_i || d_x_is_jump_i;

    // Full SB, partial match and unfinished load read use m_data_ready.
    assign mem_wait =
        (x_m_memren_i || x_m_memwren_i) && !m_data_ready_i;

    // FENCE waits for older stores in D/X, X/M and the store buffer.
    assign fence_wait =
        c_is_fence_i &&
        (d_x_memwren_i || x_m_memwren_i || !m_sb_empty_i) &&
        !control_hazard;

    // Fetch waits when the instruction at the current PC is unavailable.
    assign fetch_wait = !insn_ready_i && !control_hazard;

    // PC moves on redirect, otherwise it waits for unresolved hazards.
    assign pc_en_o =
        !mem_wait &&
        (control_hazard ||
         !(fence_wait || data_hazard || fetch_wait));

    // Hold F/D during memory waits, FENCE waits or RAW hazards.
    // A redirect takes priority over a wrong-path FENCE or RAW hazard.
    assign f_d_stall_o =
        mem_wait ||
        (!control_hazard && (fence_wait || data_hazard));

    // Flush F/D after an older branch or jump redirect.
    assign f_d_flush_o = !mem_wait && control_hazard;

    // Insert a bubble in F/D when fetch is waiting and no other hazard applies.
    assign f_d_bubble_o =
        !mem_wait &&
        !control_hazard &&
        fetch_wait &&
        !data_hazard &&
        !fence_wait;

    // Hold D/X while an X/M memory operation is unfinished.
    assign d_x_stall_o = mem_wait;

    // Insert a NOP into D/X for a redirect, RAW hazard or FENCE wait.
    assign d_x_flush_o =
        !mem_wait &&
        (control_hazard || data_hazard || fence_wait);

    // Hold X/M while the current memory operation is unfinished.
    assign x_m_stall_o = mem_wait;

    // Branches resolve in EX, so this hazard unit never flushes X/M.
    assign x_m_flush_o = 1'b0;

    // Insert a bubble into M/W while memory is waiting.
    assign m_w_flush_o = mem_wait;

endmodule
