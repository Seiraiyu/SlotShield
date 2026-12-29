// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsNttCtrl: SsNttCore's controller (design 1629, CT1). It has no data ports: its inputs are
// i_start and the public op (i_inv) and source bank (i_src), so no transition, address or count can
// depend on a coefficient. Seven layers L = 0..6 of N_WORD/2 + RD_LAT + BF_LAT cycles (73 at the
// default RD_LAT, 75 in the engine): count c = 0..63 reads words w (c with a 0 inserted at bit k)
// and w + 2^k, k = 6 - L (NTT) or L (INTT), with twiddle 2^L + (c >> k) (NTT) or 128 / 2^L - 1 - (c
// >> k) (INTT) (plan 3.B decision 2); the results are written RD_LAT + BF_LAT cycles later, to the
// other bank. Layer L reads bank src ^ L[0]. o_done is high 7 layers + 1 cycles
// (ssPolyPkg::NTT_CYCLES = 512 at the default RD_LAT; 526 in the engine) after the cycle in which
// i_start was high. o_rd_addr_a/_b are registered: computed a cycle ahead from the counters (plan
// 5.B Task 20, contingency D, after Libero build 928).
`default_nettype none
module SsNttCtrl #(
  parameter int unsigned RD_LAT = ssPolyPkg::RD_LAT   // address to data at the unit: 2 in ss 3, 4 in the engine
) (
  input  var logic                i_clk,
  input  var logic                i_rst_n,
  input  var logic                i_start,
  input  var logic                i_inv,
  input  var logic                i_src,
  output var logic                o_busy,
  output var logic                o_done,
  output var ssPolyPkg::bf_mode_e o_mode,
  output var logic                o_rd_y,        // this layer reads bank Y and writes bank X
  output var logic [6:0]          o_rd_addr_a,
  output var logic [6:0]          o_rd_addr_b,
  output var logic [6:0]          o_zeta_idx,
  output var logic                o_wr_en,
  output var logic [6:0]          o_wr_addr_a,
  output var logic [6:0]          o_wr_addr_b
);
  import ssPolyPkg::*;

  localparam int unsigned LAYER = N_WORD / 2 + RD_LAT + BF_LAT;   // a layer: 64 reads, then drain (73 at RD_LAT 2)
  localparam bit [6:0]    D     = 7'(RD_LAT + BF_LAT);            // read count to write count: 9 at RD_LAT 2
  localparam bit [6:0]    LAST  = 7'(LAYER - 1);                  // a layer's final count: 72 at RD_LAT 2

  logic       inv_q, src_q;
  logic [2:0] layer_q;
  logic [6:0] cnt_q;
  logic [2:0] k;          // the half-distance in words is 2^k
  logic [6:0] cw;
  logic [5:0] c_rd, c_wr;
  logic       inv_nx;                 // next cycle's inv_q, layer_q, cnt_q and k (public)
  logic [2:0] layer_nx, k_nx;
  logic [6:0] cnt_nx;
  logic [6:0] rd_a_q, rd_b_q;         // the read addresses, computed a cycle ahead (plan 5.B Task 20, D)

  // c with a 0 inserted at bit k: the low word of the c-th butterfly pair.
  function automatic logic [6:0] f_word(input logic [5:0] c, input logic [2:0] kk);
    logic [5:0] m;
    m = 6'((7'd1 << kk) - 7'd1);
    return {1'b0, c & m} | ({1'b0, c & ~m} << 1);
  endfunction

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      o_busy  <= 1'b0;
      o_done  <= 1'b0;
      inv_q   <= 1'b0;
      src_q   <= 1'b0;
      layer_q <= '0;
      cnt_q   <= '0;
    end else if (!o_busy) begin
      o_busy  <= i_start;
      o_done  <= 1'b0;
      layer_q <= '0;
      cnt_q   <= '0;
      if (i_start) begin
        inv_q <= i_inv;
        src_q <= i_src;
      end else begin
        inv_q <= inv_q;
        src_q <= src_q;
      end
    end else if (cnt_q == LAST) begin
      o_busy  <= (layer_q != 3'd6);
      o_done  <= (layer_q == 3'd6);
      inv_q   <= inv_q;
      src_q   <= src_q;
      layer_q <= layer_q + 3'd1;
      cnt_q   <= '0;
    end else begin
      o_busy  <= 1'b1;
      o_done  <= 1'b0;
      inv_q   <= inv_q;
      src_q   <= src_q;
      layer_q <= layer_q;
      cnt_q   <= cnt_q + 7'd1;
    end
  end

  always_comb begin
    k           = inv_q ? layer_q : 3'd6 - layer_q;
    c_rd        = cnt_q[5:0];
    cw          = cnt_q - D;
    c_wr        = cw[5:0];
    o_rd_addr_a = rd_a_q;
    o_rd_addr_b = rd_b_q;
    o_zeta_idx  = inv_q ? 7'((8'd128 >> layer_q) - 8'd1) - 7'(c_rd >> k) : 7'(7'd1 << layer_q) + 7'(c_rd >> k);
    o_wr_en     = o_busy && (cnt_q >= D);
    o_wr_addr_a = f_word(c_wr, k);
    o_wr_addr_b = f_word(c_wr, k) | (7'd1 << k);
    o_rd_y      = src_q ^ layer_q[0];
    o_mode      = !inv_q ? BF_CT : ((layer_q == 3'd6) ? BF_GS_LAST : BF_GS);
    if (!o_busy) begin
      cnt_nx   = '0;
      layer_nx = '0;
      if (i_start) begin
        inv_nx = i_inv;
      end else begin
        inv_nx = inv_q;
      end
    end else if (cnt_q == LAST) begin
      cnt_nx   = '0;
      layer_nx = layer_q + 3'd1;
      inv_nx   = inv_q;
    end else begin
      cnt_nx   = cnt_q + 7'd1;
      layer_nx = layer_q;
      inv_nx   = inv_q;
    end
    k_nx = inv_nx ? layer_nx : 3'd6 - layer_nx;
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      rd_a_q <= 7'd0;                   // f_word(0, 6): the reset state's address
      rd_b_q <= 7'd64;
    end else begin
      rd_a_q <= f_word(cnt_nx[5:0], k_nx);
      rd_b_q <= f_word(cnt_nx[5:0], k_nx) | (7'd1 << k_nx);
    end
  end
endmodule
`default_nettype wire
