// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPcieUser, the cluster probe's (ss 7.A): N_ENG of today's engines between the DMA's two streams.
// THROWAWAY: it measures area and Fmax, is never programmed, and plan 7.D deletes it.
// Packets go to the engines in turn, and the answers come back in the same turn, so they stay in order.
// What it has in common with 7.D's movers is the wiring: a 64-bit stream from one register to every
// engine, a 64-bit answer from every engine into one mux, and a separate reset for each engine, from its
// own deadline counter. README.md lists what it leaves out.
// The turns, counters and resets see handshakes only; data is _sec.
`default_nettype none
module SsPcieUser #(
  parameter int unsigned N_ENG = 9
) (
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
  localparam bit [3:0] LAST_ENG = 4'(N_ENG - 1);

  logic           in_v, in_r, in_last, mx_v, mx_r, mx_last;
  logic [63:0]    in_sec;
  logic [3:0]     wr_q, rd_q;                 // the engine that takes the next packet; that answers next
  logic [N_ENG:0] rdy_or, vld_or, last_or;    // OR chains over the engines
  logic [63:0]    data_or_sec [N_ENG+1];

  SsProbeReg u_in (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr(i_clr),
    .i_valid(i_tvalid), .o_ready(o_tready), .i_data_sec(i_tdata_sec), .i_last(i_tlast),
    .o_valid(in_v), .i_ready(in_r), .o_data_sec(in_sec), .o_last(in_last)
  );

  assign rdy_or[0]      = 1'b0;
  assign vld_or[0]      = 1'b0;
  assign last_or[0]     = 1'b0;
  assign data_or_sec[0] = 64'd0;
  assign in_r           = rdy_or[N_ENG];
  assign mx_v           = vld_or[N_ENG];
  assign mx_last        = last_or[N_ENG];

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      wr_q <= '0;
      rd_q <= '0;
    end else if (i_clr) begin
      wr_q <= '0;
      rd_q <= '0;
    end else begin
      if (in_v && in_r && in_last) begin
        wr_q <= (wr_q == LAST_ENG) ? 4'd0 : (wr_q + 4'd1);
      end else begin
        wr_q <= wr_q;
      end
      if (mx_v && mx_r && mx_last) begin
        rd_q <= (rd_q == LAST_ENG) ? 4'd0 : (rd_q + 4'd1);
      end else begin
        rd_q <= rd_q;
      end
    end
  end

  generate
    for (genvar gi = 0; gi < N_ENG; gi++) begin: l_eng
      logic        sel_wr, sel_rd, clr, a_r, b_v, b_r, b_last, c_v, c_r, c_last, d_v, d_last;
      logic [63:0] b_sec, c_sec, d_sec;
      logic [1:0]  open_q;    // packets in the engine whose answers haven't left it
      logic [15:0] late_q;    // cycles the engine has owed an answer without offering one

      assign sel_wr = (wr_q == gi);
      assign sel_rd = (rd_q == gi);
      assign clr    = i_clr || late_q[15];

      SsProbeReg u_to (
        .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr(clr),
        .i_valid(in_v && sel_wr), .o_ready(a_r), .i_data_sec(in_sec), .i_last(in_last),
        .o_valid(b_v), .i_ready(b_r), .o_data_sec(b_sec), .o_last(b_last)
      );
      SsMlkemTop u_mlkem (
        .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr(clr),
        .i_tvalid(b_v), .o_tready(b_r), .i_tdata_sec(b_sec), .i_tlast(b_last),
        .o_tvalid(c_v), .i_tready(c_r), .o_tdata_sec(c_sec), .o_tlast(c_last)
      );
      SsProbeReg u_from (
        .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr(clr),
        .i_valid(c_v), .o_ready(c_r), .i_data_sec(c_sec), .i_last(c_last),
        .o_valid(d_v), .i_ready(mx_r && sel_rd), .o_data_sec(d_sec), .o_last(d_last)
      );

      assign rdy_or[gi+1]      = rdy_or[gi] || (a_r && sel_wr);
      assign vld_or[gi+1]      = vld_or[gi] || (d_v && sel_rd);
      assign last_or[gi+1]     = last_or[gi] || (d_last && sel_rd);
      assign data_or_sec[gi+1] = data_or_sec[gi] | (d_sec & {64{sel_rd}});

      always_ff @(posedge i_clk, negedge i_rst_n) begin
        if (!i_rst_n) begin
          open_q <= '0;
          late_q <= '0;
        end else if (clr) begin
          open_q <= '0;
          late_q <= '0;
        end else begin
          open_q <= open_q + {1'b0, b_v && b_r && b_last} - {1'b0, c_v && c_r && c_last};
          late_q <= ((open_q == 2'd0) || c_v) ? 16'd0 : (late_q + 16'd1);
        end
      end
    end
  endgenerate

  SsProbeReg u_out (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr(i_clr),
    .i_valid(mx_v), .o_ready(mx_r), .i_data_sec(data_or_sec[N_ENG]), .i_last(mx_last),
    .o_valid(o_tvalid), .i_ready(i_tready), .o_data_sec(o_tdata_sec), .o_last(o_tlast)
  );
endmodule
`default_nettype wire
