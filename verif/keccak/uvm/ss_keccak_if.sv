// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_keccak_if: SsKeccakCore's ports for the UVM KAT env (design 1630, "The UVM KAT environment";
// plan ss 2.C Task 4). The driver writes the bench-side signals at negedges. The monitors read the
// registered signals at negedges; each says what happened at the posedge just before:
//   cmd_fire                 a command was taken (cmd_valid && cmd_ready)
//   in_fire, in_fire_*       a message word was taken, and its data, last flag and byte count
//   out_fire, out_fire_data  an output word was taken, and its data
//   in_stall                 the core wanted a word and the bench offered none (in_ready && !in_valid)
//   out_stall                a word was offered and the bench held it (out_valid && !out_ready && !stop)
//   stop_q                   the bench pulsed i_stop: the job is over
// The two stall signals are the cycles the bench caused, which the latency check subtracts
// (plan ss 1.B decision 3's rule, as 2.B's plain bench does).
// Protocol checks count into the result contract through ss_tb_pkg::check (RyuSimAlt #888: every
// assertion has an action block).
interface ss_keccak_if (input logic clk, input logic rst_n);
  logic        cmd_valid;
  logic        cmd_ready;
  logic [1:0]  cmd_mode;
  logic        in_valid;
  logic        in_ready;
  logic [63:0] in_data;
  logic        in_last;
  logic [3:0]  in_bytes;
  logic        out_valid;
  logic        out_ready;
  logic [63:0] out_data;
  logic        stop;

  logic        cmd_fire;
  logic [1:0]  cmd_fire_mode;
  logic        in_fire;
  logic [63:0] in_fire_data;
  logic        in_fire_last;
  logic [3:0]  in_fire_bytes;
  logic        out_fire;
  logic [63:0] out_fire_data;
  logic        in_stall;
  logic        out_stall;
  logic        stop_q;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cmd_fire      <= 1'b0;
      cmd_fire_mode <= '0;
      in_fire       <= 1'b0;
      in_fire_data  <= '0;
      in_fire_last  <= 1'b0;
      in_fire_bytes <= '0;
      out_fire      <= 1'b0;
      out_fire_data <= '0;
      in_stall      <= 1'b0;
      out_stall     <= 1'b0;
      stop_q        <= 1'b0;
    end else begin
      cmd_fire      <= cmd_valid && cmd_ready;
      cmd_fire_mode <= cmd_mode;
      in_fire       <= in_valid && in_ready;
      in_fire_data  <= in_data;
      in_fire_last  <= in_last;
      in_fire_bytes <= in_bytes;
      out_fire      <= out_valid && out_ready;
      out_fire_data <= out_data;
      in_stall      <= in_ready && !in_valid;
      out_stall     <= out_valid && !out_ready && !stop;
      stop_q        <= stop;
    end
  end

  // The core's side (design 1630 K2).
  a_out_held: assert property (@(posedge clk) disable iff (!rst_n)
                               (out_valid && !out_ready && !stop) |=> (out_valid && $stable(out_data)))
    else ss_tb_pkg::check(1'b0, "a_out_held: a beat was withdrawn or changed before it was taken", `__FILE__, `__LINE__);
  a_ready_excl: assert property (@(posedge clk) disable iff (!rst_n) !(in_ready && cmd_ready))
    else ss_tb_pkg::check(1'b0, "a_ready_excl: o_in_ready and o_cmd_ready both high", `__FILE__, `__LINE__);
  a_cmd_idle: assert property (@(posedge clk) disable iff (!rst_n) !(cmd_ready && (out_valid || in_ready)))
    else ss_tb_pkg::check(1'b0, "a_cmd_idle: o_cmd_ready while absorbing or squeezing", `__FILE__, `__LINE__);
  // The bench's side: the agent must keep the core's contract, or a DUT pass means nothing.
  // An abort may drop a word not yet taken, in the cycle it raises i_stop.
  a_in_held: assert property (@(posedge clk) disable iff (!rst_n)
                              (in_valid && !in_ready && !stop) |=> (stop || (in_valid && $stable(in_data) && $stable(in_last))))
    else ss_tb_pkg::check(1'b0, "a_in_held: the bench withdrew or changed a word before it was taken", `__FILE__, `__LINE__);
  a_bytes_ok: assert property (@(posedge clk) disable iff (!rst_n)
                               !(in_valid && (in_bytes > 4'd8 || (!in_last && in_bytes != 4'd8))))
    else ss_tb_pkg::check(1'b0, "a_bytes_ok: i_in_bytes above 8, or below 8 on a word that is not the last", `__FILE__, `__LINE__);
  a_stop_quiet: assert property (@(posedge clk) disable iff (!rst_n)
                                 !(stop && ((in_valid && in_ready) || (out_valid && out_ready) || cmd_valid)))
    else ss_tb_pkg::check(1'b0, "a_stop_quiet: a transfer in the same cycle as i_stop", `__FILE__, `__LINE__);
endinterface
