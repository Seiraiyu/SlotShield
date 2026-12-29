// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemPolyFile: the engine's N_SLOTS (10) polynomial slots, each an ss 3 SsPolyBank2, and the port
// muxes between them and the unit running now (design 1738, "Components"; plan 5.B decision 4). The
// micro-op names up to three slots, each by a role:
//   F  slot a: the source (NTT/INTT's first bank, basemul and elem's f, ENCODE's input)
//   G  slot b: the second operand (basemul and elem's g)
//   D  slot d: the result (NTT/INTT's second bank, basemul's accumulator and result, elem, CBD,
//      SampleNTT and DECODE's output)
// Each role has both read ports and both write ports of its slot. The engine drives a role's signals
// from the running unit and zero otherwise, and the program generator guarantees the slots that one
// micro-op names are different, so each slot's ports are the OR of the roles that select it.
// A role's select is the low four bits of its operand's address even when that operand is a buffer
// or a seed, so an idle role can select the slot being written; it must then drive zero. The bench's
// ss_mlkem_role_check checks this on every port, every cycle.
// Write addresses, enables and write data are combinational. Each slot's read addresses are registered
// after the role OR (Libero build 929: kind decode, role mux and slot OR in front of the RAM failed
// 5.0 ns), and the read data is registered once after the OR (build 902), so units see read data
// ssMlkemPkg::ENG_RD_LAT (4) edges after their address and are instantiated with that latency.
// WIPE writes zero through port a of every slot at once (128 cycles). Slot numbers, addresses and
// enables are public; data is secret and selected by masks only.
`default_nettype none
module SsMlkemPolyFile (
  input  var logic        i_clk,
  input  var logic [3:0]  i_sel_f,
  input  var logic [3:0]  i_sel_g,
  input  var logic [3:0]  i_sel_d,
  input  var logic        i_wipe_en,
  input  var logic [6:0]  i_wipe_addr,
  // role F
  input  var logic [6:0]  i_f_rd_addr_a,
  input  var logic [6:0]  i_f_rd_addr_b,
  output var logic [23:0] o_f_rd_data_a_sec,
  output var logic [23:0] o_f_rd_data_b_sec,
  input  var logic        i_f_wr_en,
  input  var logic [6:0]  i_f_wr_addr_a,
  input  var logic [6:0]  i_f_wr_addr_b,
  input  var logic [23:0] i_f_wr_data_a_sec,
  input  var logic [23:0] i_f_wr_data_b_sec,
  // role G (read only)
  input  var logic [6:0]  i_g_rd_addr_a,
  output var logic [23:0] o_g_rd_data_a_sec,
  // role D
  input  var logic [6:0]  i_d_rd_addr_a,
  input  var logic [6:0]  i_d_rd_addr_b,
  output var logic [23:0] o_d_rd_data_a_sec,
  output var logic [23:0] o_d_rd_data_b_sec,
  input  var logic        i_d_wr_en_a,
  input  var logic        i_d_wr_en_b,
  input  var logic [6:0]  i_d_wr_addr_a,
  input  var logic [6:0]  i_d_wr_addr_b,
  input  var logic [23:0] i_d_wr_data_a_sec,
  input  var logic [23:0] i_d_wr_data_b_sec
);
  import ssMlkemPkg::*;

  logic [23:0] rd_a_sec [N_SLOTS];
  logic [23:0] rd_b_sec [N_SLOTS];
  logic [23:0] f_a_sec [N_SLOTS];   // each slot's read data, masked by "role F selects it"
  logic [23:0] f_b_sec [N_SLOTS];
  logic [23:0] g_a_sec [N_SLOTS];
  logic [23:0] d_a_sec [N_SLOTS];
  logic [23:0] d_b_sec [N_SLOTS];

  generate
    for (genvar gs = 0; gs < N_SLOTS; gs++) begin: l_slot
      logic        hf, hg, hd;
      logic [6:0]  ra_c, rb_c, wa_a, wa_b;
      logic [6:0]  ra, rb;             // the slot's read addresses, registered (plan 5.B Task 20, E)
      logic        we_a, we_b;
      logic [23:0] wd_a_sec, wd_b_sec;
      always_comb begin
        hf       = (i_sel_f == 4'(gs));
        hg       = (i_sel_g == 4'(gs));
        hd       = (i_sel_d == 4'(gs));
        ra_c     = (i_f_rd_addr_a & {7{hf}}) | (i_g_rd_addr_a & {7{hg}}) | (i_d_rd_addr_a & {7{hd}});
        rb_c     = (i_f_rd_addr_b & {7{hf}}) | (i_d_rd_addr_b & {7{hd}});
        we_a     = i_wipe_en || (i_f_wr_en && hf) || (i_d_wr_en_a && hd);
        we_b     = !i_wipe_en && ((i_f_wr_en && hf) || (i_d_wr_en_b && hd));
        wa_a     = i_wipe_en ? i_wipe_addr : ((i_f_wr_addr_a & {7{hf}}) | (i_d_wr_addr_a & {7{hd}}));
        wa_b     = (i_f_wr_addr_b & {7{hf}}) | (i_d_wr_addr_b & {7{hd}});
        wd_a_sec = ((i_f_wr_data_a_sec & {24{hf}}) | (i_d_wr_data_a_sec & {24{hd}})) & {24{!i_wipe_en}};
        wd_b_sec = (i_f_wr_data_b_sec & {24{hf}}) | (i_d_wr_data_b_sec & {24{hd}});
        f_a_sec[gs] = rd_a_sec[gs] & {24{hf}};
        f_b_sec[gs] = rd_b_sec[gs] & {24{hf}};
        g_a_sec[gs] = rd_a_sec[gs] & {24{hg}};
        d_a_sec[gs] = rd_a_sec[gs] & {24{hd}};
        d_b_sec[gs] = rd_b_sec[gs] & {24{hd}};
      end
      always_ff @(posedge i_clk) begin
        ra <= ra_c;
        rb <= rb_c;
      end
      SsPolyBank2 u_bank (
        .i_clk(i_clk), .i_rd_addr_a(ra), .i_rd_addr_b(rb),
        .o_rd_data_a_sec(rd_a_sec[gs]), .o_rd_data_b_sec(rd_b_sec[gs]),
        .i_wr_en_a(we_a), .i_wr_addr_a(wa_a), .i_wr_data_a_sec(wd_a_sec),
        .i_wr_en_b(we_b), .i_wr_addr_b(wa_b), .i_wr_data_b_sec(wd_b_sec)
      );
    end
  endgenerate

  // The OR over slots of the masked read data: the selected slot's data, or zero. At most one
  // slot holds each role, so the OR is that slot's data. The loop count is a constant.
  function automatic logic [23:0] f_or_slots(input logic [23:0] v [N_SLOTS]);
    f_or_slots = '0;
    for (int unsigned s = 0; s < N_SLOTS; s++) f_or_slots = f_or_slots | v[s];
  endfunction

  // The role read data, registered once (plan 5.B Task 19, after build 902): the slot RAM's output
  // register, the bank half-select, the role mask and the ten-way OR fill a 5 ns cycle on their own,
  // so the running unit's first stage gets the next cycle. Unconditional: no enable, no reset, no
  // condition, every cycle; a unit sees read data ENG_RD_LAT (4) edges after its address.
  always_ff @(posedge i_clk) begin
    o_f_rd_data_a_sec <= f_or_slots(f_a_sec);
    o_f_rd_data_b_sec <= f_or_slots(f_b_sec);
    o_g_rd_data_a_sec <= f_or_slots(g_a_sec);
    o_d_rd_data_a_sec <= f_or_slots(d_a_sec);
    o_d_rd_data_b_sec <= f_or_slots(d_b_sec);
  end
endmodule
`default_nettype wire
