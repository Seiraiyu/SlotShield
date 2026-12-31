// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_axis_if: one 64-bit AXI4-Stream port of SsMlkemTop (ss 4's stream pair; plan 5.B). Drivers
// and monitors work at negedges (env 1.B's rule). The registered signals say what happened at the
// posedge just before:
//   fire, fire_data, fire_last  a beat was transferred (tvalid && tready), which, and was it the last
//   stall                       a beat was offered but not taken; the latency check subtracts these
//   clr_q                       the soft reset was high (monitors drop a part-seen packet)
// clr (the soft reset, SsDmaTop's o_clr) and tdata_b (the lockstep twin's data, ss_mlkem_ni_tb) are
// driven by the request driver; bp_pct (response back-pressure, percent of cycles tready is low) is
// read by the bench top. ni_cycles and ni_errors are the lockstep comparison's counters. wipe_done
// and wipe_owed are an engine's ss_mlkem_wipe_check counts, set by the bench top: req_if carries
// the engine's (engine A's in ss_mlkem_ni_tb), rsp_if twin B's (0 and 0 in ss_mlkem_uvm_tb).
// role_writes is the same engine's ss_mlkem_role_check count, carried the same way: how many cycles
// with a slot write the checker looked at, so a test can tell a clean run from a blind checker. overlaps
// counts the cycles with two or more units busy, and doing says what the engine is doing now
// (ss_mlkem_checks.svh), so the reset test can say what its resets hit. eng_writes is role_writes for each engine
// of a cluster, and eng_resets how often an engine was reset alone (ss_mlkem_sys_tb; 0 in the others).
interface ss_mlkem_axis_if (input logic clk, input logic rst_n);
  logic        tvalid;
  logic        tready;
  logic [63:0] tdata;
  logic        tlast;
  logic        clr;
  logic [63:0] tdata_b;
  int unsigned bp_pct = 25;
  longint unsigned ni_cycles;
  int unsigned     ni_errors;
  int unsigned     wipe_done = 0;
  int unsigned     wipe_owed = 0;
  int unsigned     role_writes = 0;
  int unsigned     overlaps = 0;
  int unsigned     eng_writes [8] = '{default: 0};
  int unsigned     eng_resets = 0;
  logic [5:0]      doing = '0;
  logic        fire;
  logic [63:0] fire_data;
  logic        fire_last;
  logic        stall;
  logic        clr_q;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      fire      <= 1'b0;
      fire_data <= '0;
      fire_last <= 1'b0;
      stall     <= 1'b0;
      clr_q     <= 1'b0;
    end else begin
      fire      <= tvalid && tready;
      fire_data <= tdata;
      fire_last <= tlast;
      stall     <= tvalid && !tready;
      clr_q     <= clr;
    end
  end
endinterface
