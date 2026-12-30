// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemLeakyWrap: VERIFICATION ONLY, NEVER PRODUCT RTL. SsMlkemTop with three faults a run can switch
// on (design 1738, "The dynamic backstop", layer 4; plan 5.B):
//   +leak  a timing leak: the first output word of a response (word 2) is held back one cycle when
//          bit 0 of its first secret byte is set. neg-mlkem-uvm-leak: the latency check must fail.
//   +flip  bit 0 of that word is inverted on every response. neg-mlkem-uvm-flip: the scoreboard must
//          fail.
//   +leak_nxt  a leak from one job into the next one's time: an answer's first beat is held back one
//          cycle when bit 0 of the PREVIOUS answer's word 2 was set. neg-mlkem-ni-leak and
//          neg-mlkem-uvm-leaknext: the lockstep comparison and the time line must fail.
// $test$plusargs matches a prefix ("leak" matches +leak_nxt), so +leak_nxt switches +leak off.
// With none it is SsMlkemTop exactly. It lives in verif/mlkem/, outside lint-sv's files, and
// nothing in rtl/ or fpga/ uses it.
`default_nettype none
module SsMlkemLeakyWrap (
  input  var logic        i_clk,
  input  var logic        i_rst_n,
  input  var logic        i_clr,
  input  var logic        i_tvalid,
  output var logic        o_tready,
  input  var logic [63:0] i_tdata_sec,
  input  var logic        i_tlast,
  output var logic        o_tvalid,
  input  var logic        i_tready,
  output var logic [63:0] o_tdata_sec,
  output var logic        o_tlast
);
  bit          leak_on, flip_on, next_on;
  logic        t_valid, t_ready, held_q, hold;
  logic        prev_sec_q, this_sec_q;   // bit 0 of word 2: the last answer's, this one's
  logic [63:0] t_data_sec;
  logic [8:0]  beat_q;     // the response beat now offered

  initial begin
    next_on = $test$plusargs("leak_nxt");
    leak_on = $test$plusargs("leak") && !next_on;
    flip_on = $test$plusargs("flip");
  end

  SsMlkemTop u_top (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr(i_clr),
    .i_tvalid(i_tvalid), .o_tready(o_tready), .i_tdata_sec(i_tdata_sec), .i_tlast(i_tlast),
    .o_tvalid(t_valid), .i_tready(t_ready), .o_tdata_sec(t_data_sec), .o_tlast(o_tlast)
  );

  assign hold        = t_valid && !held_q                                                       // THE LEAKS
                    && ((leak_on && (beat_q == 9'd2) && t_data_sec[0]) || (next_on && (beat_q == 9'd0) && prev_sec_q));
  assign o_tvalid    = t_valid && !hold;
  assign t_ready     = i_tready && !hold;
  assign o_tdata_sec = t_data_sec ^ {63'b0, flip_on && (beat_q == 9'd2)};

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      beat_q     <= '0;
      held_q     <= 1'b0;
      this_sec_q <= 1'b0;
      prev_sec_q <= 1'b0;
    end else if (i_clr) begin
      beat_q     <= '0;
      held_q     <= 1'b0;
      this_sec_q <= 1'b0;
      prev_sec_q <= 1'b0;
    end else if (o_tvalid && i_tready) begin
      beat_q     <= o_tlast ? 9'd0 : beat_q + 9'd1;
      held_q     <= o_tlast ? 1'b0 : held_q;
      this_sec_q <= (beat_q == 9'd2) ? t_data_sec[0] : this_sec_q;
      prev_sec_q <= o_tlast ? this_sec_q : prev_sec_q;
    end else begin
      held_q     <= held_q || hold;
    end
  end
endmodule
`default_nettype wire
