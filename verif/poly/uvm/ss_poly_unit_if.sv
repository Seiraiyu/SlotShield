// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_unit_if: one ss 3 polynomial unit as the UVM poly KAT env sees it (design 1629, "UVM
// KAT-green"; plan ss 3.C Task 13). The bench top wires each unit and its banks to one of these,
// exactly as the unit's plain bench does: frontdoor only, through the banks' own ports.
//   driver   (negedges) ld_*: write word ld_addr of the input banks F, G, A (NTT: F is bank X);
//            start/op: one cycle; xof_*: the sampler's byte stream; rb_*: read the result bank
//   unit     busy, done, xof_ready; wr_res, wr_src: a write to the result bank, to the source bank
//            (NTT only); rb_data: the result bank's read data, RD_LAT edges after rb_addr
//   *_fire   registered: what happened at the posedge just before. Monitors sample these at
//            negedges, as ss_stream_if's are (env 1.B's rule).
interface ss_poly_unit_if (input logic clk, input logic rst_n);
  localparam int unsigned RD_LAT = ssPolyPkg::RD_LAT;

  logic        ld_en;
  logic [6:0]  ld_addr;
  logic [23:0] ld_f, ld_g, ld_a;
  logic        start;
  logic [3:0]  op;
  logic        xof_valid;
  logic [63:0] xof_data;
  logic        rb_en;
  logic [6:0]  rb_addr;

  logic        busy, done, xof_ready;
  logic        wr_res, wr_src;
  logic [23:0] rb_data;

  logic        ld_fire;
  logic [6:0]  ld_fire_addr;
  logic [23:0] ld_fire_f, ld_fire_g, ld_fire_a;
  logic        start_fire;
  logic [3:0]  start_fire_op;
  logic        xof_fire;
  logic [63:0] xof_fire_data;
  logic        rb_fire [RD_LAT];       // [RD_LAT-1]: rb_data now holds word rb_fire_addr[RD_LAT-1]
  logic [6:0]  rb_fire_addr [RD_LAT];

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ld_fire    <= 1'b0;
      start_fire <= 1'b0;
      xof_fire   <= 1'b0;
      for (int i = 0; i < RD_LAT; i++) rb_fire[i] <= 1'b0;
    end else begin
      ld_fire         <= ld_en;
      ld_fire_addr    <= ld_addr;
      ld_fire_f       <= ld_f;
      ld_fire_g       <= ld_g;
      ld_fire_a       <= ld_a;
      start_fire      <= start;
      start_fire_op   <= op;
      xof_fire        <= xof_valid && xof_ready;
      xof_fire_data   <= xof_data;
      rb_fire[0]      <= rb_en;
      rb_fire_addr[0] <= rb_addr;
      for (int i = 1; i < RD_LAT; i++) begin
        rb_fire[i]      <= rb_fire[i-1];
        rb_fire_addr[i] <= rb_fire_addr[i-1];
      end
    end
  end

  // The control contract (design 1629, "Control interface"): never start a busy unit.
  a_no_start_busy: assert property (@(posedge clk) disable iff (!rst_n) !(start && busy))
    else $error("i_start raised while the unit is busy");
  // K2/K3: an offered beat stays, unchanged, until taken, while the unit is taking the stream.
  a_beat_held: assert property (@(posedge clk) disable iff (!rst_n || !busy)
                                (xof_valid && !xof_ready) |=> (xof_valid && $stable(xof_data)))
    else $error("XOF beat withdrawn or changed before it was taken");
endinterface
