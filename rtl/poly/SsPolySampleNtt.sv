// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPolySampleNtt: SampleNTT, FIPS 203 Algorithm 7, from a SHAKE128 stream (design 1629 "SampleNTT").
//
// PUBLIC DATA ONLY. VARIABLE TIME. The input is XOF(rho || j || i), and rho is public (the last 32
// bytes of ek, sent in the clear), so timing that depends on it reveals nothing secret. The accept
// test below is the one data-dependent decision in rtl/poly/ (constant-time rule CT5). Never
// connect a secret stream to this module. Signals here carry no _sec because none is secret.
//
// Each cycle it consumes one 3-byte group (d1 = b0 + 256*(b1 mod 16), d2 = floor(b1/16) + 16*b2)
// when the 16-byte buffer holds one, accepts each candidate below q, and writes a word whenever two
// accepted coefficients are paired. Beats (K1: byte i at [8i+7:8i]) are taken whenever at most 8
// bytes would remain. With no gaps in the stream, o_done is high (groups consumed) + SNTT_CYCLES_C
// (3) cycles after the cycle in which i_start was high.
`default_nettype none
module SsPolySampleNtt (
  input  var logic        i_clk,
  input  var logic        i_rst_n,
  input  var logic        i_start,
  output var logic        o_busy,
  output var logic        o_done,
  input  var logic        i_xof_valid,
  input  var logic [63:0] i_xof_data,
  output var logic        o_xof_ready,
  output var logic        o_wr_en,
  output var logic [6:0]  o_wr_addr,
  output var logic [23:0] o_wr_data
);
  import ssPolyPkg::*;

  logic [127:0] buf_q;     // up to 16 unconsumed bytes, the next at [7:0]; the rest is zero
  logic [4:0]   nb_q;      // bytes in buf_q
  logic [11:0]  hold_q;    // an accepted coefficient waiting for its pair
  logic         hold_v_q;
  logic [7:0]   w_q;       // words written, 0..128
  logic         fin;       // 256 coefficients: the last word is on the write port
  logic         can;       // a group is consumed this cycle
  logic         load;
  logic         a1, a2, emit;
  logic [4:0]   nb_mid;
  logic [11:0]  d1, d2;
  logic [127:0] buf_mid, buf_nxt;
  logic [23:0]  word;

  always_comb begin
    fin         = (w_q == 8'd128);
    can         = o_busy && !fin && (nb_q >= 5'd3);
    nb_mid      = can ? nb_q - 5'd3 : nb_q;
    o_xof_ready = o_busy && !fin && (nb_mid <= 5'd8);
    load        = o_xof_ready && i_xof_valid;
    buf_mid     = can ? {24'b0, buf_q[127:24]} : buf_q;
    buf_nxt     = load ? (buf_mid | ({64'b0, i_xof_data} << {nb_mid, 3'b000})) : buf_mid;
    d1          = {buf_q[11:8], buf_q[7:0]};
    d2          = {buf_q[23:16], buf_q[15:12]};
    a1          = can && ({1'b0, d1} < Q);
    a2          = can && ({1'b0, d2} < Q);
    // Pair in stream order: [hold], d1, d2. A word is written when two are ready.
    emit        = hold_v_q ? (a1 || a2) : (a1 && a2);
    word        = hold_v_q ? {(a1 ? d1 : d2), hold_q} : {d2, d1};
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      o_busy    <= 1'b0;
      o_done    <= 1'b0;
      buf_q     <= '0;
      nb_q      <= '0;
      hold_q    <= '0;
      hold_v_q  <= 1'b0;
      w_q       <= '0;
      o_wr_en   <= 1'b0;
      o_wr_addr <= '0;
      o_wr_data <= '0;
    end else if (!o_busy) begin
      o_busy    <= i_start;
      o_done    <= 1'b0;
      buf_q     <= '0;
      nb_q      <= '0;
      hold_q    <= '0;
      hold_v_q  <= 1'b0;
      w_q       <= '0;
      o_wr_en   <= 1'b0;
      o_wr_addr <= o_wr_addr;
      o_wr_data <= o_wr_data;
    end else if (fin) begin
      // The last word is on the write port this cycle: finish.
      o_busy    <= 1'b0;
      o_done    <= 1'b1;
      buf_q     <= buf_q;
      nb_q      <= nb_q;
      hold_q    <= hold_q;
      hold_v_q  <= hold_v_q;
      w_q       <= w_q;
      o_wr_en   <= 1'b0;
      o_wr_addr <= o_wr_addr;
      o_wr_data <= o_wr_data;
    end else begin
      o_busy    <= 1'b1;
      o_done    <= 1'b0;
      buf_q     <= buf_nxt;
      nb_q      <= nb_mid + (load ? 5'd8 : 5'd0);
      w_q       <= w_q + {7'b0, emit};
      o_wr_en   <= emit;
      o_wr_addr <= w_q[6:0];
      o_wr_data <= word;
      if (hold_v_q) begin
        hold_v_q <= (a1 == a2);             // neither: keep it; one: paired; both: d2 waits
        hold_q   <= (a1 && a2) ? d2 : hold_q;
      end else begin
        hold_v_q <= a1 ^ a2;                // exactly one accepted: it waits
        hold_q   <= a1 ? d1 : d2;
      end
    end
  end
endmodule
`default_nettype wire
