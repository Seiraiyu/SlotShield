// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemPolyFile: the engine's N_SLOTS (12) polynomial slots, each an ss 3 SsPolyBank2, and the ports
// between them and the five units that use polynomials (design 1828, "The overlapped engine"; plan 7.B).
// Several units run at once, so each has its own ports here, and each slot has at most one owner.
//
// Ownership. A micro-op names up to three slots: a, b and d. Each (unit, operand) pair is a CLIENT:
//   NTX NTY  the transform's banks, slot a and slot d: two read and two write ports each
//   BMF BMG BMD  basemul's f, g and its accumulator and result     ELF ELG ELD  the same for SsPolyElem
//   HID      CBD's and SAMPLE's result      CDF CDD  ENCODE's source, DECODE's result
// own_q[client] is one-hot over the slots, or zero. It is loaded from the micro-op at the unit's start,
// held while the unit is busy and cleared two cycles after its done. A client whose micro-op has no such
// operand (HASH's d, DECODE's a, COMP's g) owns nothing, whatever address those bits hold. The generator
// proves that no two clients ever own one slot, and ss_mlkem_role_check checks it on every cycle. So each
// slot port is the OR of its clients' signals, masked by ownership, and a unit's leftover address or data
// can't reach a slot it doesn't own.
//
// Timing, as before the overlap: each slot's read address is registered after the OR, and each client's
// read data is registered after the OR over slots, so a unit sees read data ENG_RD_LAT (4) edges after its
// address. Writes are combinational. WIPE writes zero through port a of every slot at once (128 cycles).
// Slot numbers, addresses and enables are public. Data is secret and selected by masks only.
`default_nettype none
module SsMlkemPolyFile (
  input  var logic              i_clk,
  input  var logic              i_rst_n,
  input  var ssMlkemPkg::uop_t  i_uop,        // valid with i_start
  input  var logic [5:0]        i_start,      // SsMlkemSeq's, by ssMlkemPkg::unit_e
  input  var logic [5:0]        i_busy,
  input  var logic              i_wipe_en,
  input  var logic [6:0]        i_wipe_addr,
  // SsNttCore: X is slot a, Y slot d
  input  var logic [6:0]        i_nt_ra,
  input  var logic [6:0]        i_nt_rb,
  output var logic [23:0]       o_nt_xa_sec,
  output var logic [23:0]       o_nt_xb_sec,
  output var logic [23:0]       o_nt_ya_sec,
  output var logic [23:0]       o_nt_yb_sec,
  input  var logic              i_nt_xwe,
  input  var logic              i_nt_ywe,
  input  var logic [6:0]        i_nt_wa,
  input  var logic [6:0]        i_nt_wb,
  input  var logic [23:0]       i_nt_wda_sec,
  input  var logic [23:0]       i_nt_wdb_sec,
  // SsPolyBasemul
  input  var logic [6:0]        i_bm_ra,
  output var logic [23:0]       o_bm_f_sec,
  output var logic [23:0]       o_bm_g_sec,
  output var logic [23:0]       o_bm_a_sec,
  input  var logic              i_bm_we,
  input  var logic [6:0]        i_bm_wa,
  input  var logic [23:0]       i_bm_wd_sec,
  // SsPolyElem
  input  var logic [6:0]        i_el_ra,
  output var logic [23:0]       o_el_f_sec,
  output var logic [23:0]       o_el_g_sec,
  input  var logic              i_el_we,
  input  var logic [6:0]        i_el_wa,
  input  var logic [23:0]       i_el_wd_sec,
  // SsMlkemHashIo (CBD, SAMPLE)
  input  var logic              i_hi_we,
  input  var logic [6:0]        i_hi_wa,
  input  var logic [23:0]       i_hi_wd_sec,
  // SsMlkemCodec
  input  var logic [6:0]        i_cd_ra,
  output var logic [23:0]       o_cd_f_sec,
  input  var logic              i_cd_we,
  input  var logic [6:0]        i_cd_wa,
  input  var logic [23:0]       i_cd_wd_sec
);
  import ssMlkemPkg::*;

  localparam int unsigned N_CL = 11;
  localparam int unsigned NTX = 0;
  localparam int unsigned NTY = 1;
  localparam int unsigned BMF = 2;
  localparam int unsigned BMG = 3;
  localparam int unsigned BMD = 4;
  localparam int unsigned ELF = 5;
  localparam int unsigned ELG = 6;
  localparam int unsigned ELD = 7;
  localparam int unsigned HID = 8;
  localparam int unsigned CDF = 9;
  localparam int unsigned CDD = 10;
  localparam unit_e CL_UNIT [N_CL] = '{
    UN_NTT, UN_NTT, UN_BM, UN_BM, UN_BM, UN_EL, UN_EL, UN_EL, UN_HIO, UN_COD, UN_COD};   // each client's unit
  localparam int unsigned N_RD = 10;   // the read-data outputs, in o_* port order

  typedef logic [N_SLOTS-1:0] slots_t;
  slots_t      own_q [N_CL];
  slots_t      sel_a, sel_b, sel_d;        // the micro-op's operands, one-hot
  slots_t      ld [N_CL];                  // what each client owns if its unit starts now
  logic        el2;                        // ADD, SUB: the only SsPolyElem ops with a g
  logic [23:0] rd_a_sec [N_SLOTS];
  logic [23:0] rd_b_sec [N_SLOTS];
  logic [23:0] out_sec [N_RD];

  function automatic slots_t f_onehot(input logic [8:0] a);
    for (int unsigned s = 0; s < N_SLOTS; s++) f_onehot[s] = (a[3:0] == 4'(s));
  endfunction

  always_comb begin
    sel_a = f_onehot(i_uop.a_addr);
    sel_b = f_onehot(i_uop.b_addr);
    sel_d = f_onehot(i_uop.d_addr);
    el2   = (i_uop.op == 4'(P_ADD)) || (i_uop.op == 4'(P_SUB));
    ld[NTX] = sel_a;
    ld[NTY] = sel_d;
    ld[BMF] = sel_a;
    ld[BMG] = sel_b;
    ld[BMD] = sel_d;
    ld[ELF] = sel_a;
    ld[ELG] = sel_b & {N_SLOTS{el2}};
    ld[ELD] = sel_d;
    ld[HID] = sel_d & {N_SLOTS{i_uop.kind != U_HASH}};
    ld[CDF] = sel_a & {N_SLOTS{i_uop.kind == U_ENCODE}};
    ld[CDD] = sel_d & {N_SLOTS{i_uop.kind == U_DECODE}};
  end

  // Valid from the cycle after the start, which is the first cycle a unit drives an address in, to the
  // cycle after the done. A unit's next start is two cycles after its done, so a load never cuts one short.
  generate
    for (genvar gc = 0; gc < N_CL; gc++) begin: l_own
      always_ff @(posedge i_clk, negedge i_rst_n) begin
        if (!i_rst_n) begin
          own_q[gc] <= '0;
        end else if (i_start[CL_UNIT[gc]]) begin
          own_q[gc] <= ld[gc];
        end else begin
          own_q[gc] <= own_q[gc] & {N_SLOTS{i_busy[CL_UNIT[gc]]}};
        end
      end
    end
  endgenerate

  generate
    for (genvar gs = 0; gs < N_SLOTS; gs++) begin: l_slot
      logic        nt, nx, ny;          // the transform owns this slot; as its X; as its Y
      logic        bm, el;              // basemul or elem reads it, as any operand
      logic        nw, bw, ew, hw, cw;  // this cycle's write is this unit's
      logic [6:0]  ra_q, rb_q;
      logic        we_a, we_b;
      logic [6:0]  wa_a, wa_b;
      logic [23:0] wd_a_sec, wd_b_sec;
      always_comb begin
        nx   = own_q[NTX][gs];
        ny   = own_q[NTY][gs];
        nt   = nx || ny;
        bm   = own_q[BMF][gs] || own_q[BMG][gs] || own_q[BMD][gs];
        el   = own_q[ELF][gs] || own_q[ELG][gs];
        nw   = (i_nt_xwe && nx) || (i_nt_ywe && ny);
        bw   = i_bm_we && own_q[BMD][gs];
        ew   = i_el_we && own_q[ELD][gs];
        hw   = i_hi_we && own_q[HID][gs];
        cw   = i_cd_we && own_q[CDD][gs];
        we_a = i_wipe_en || nw || bw || ew || hw || cw;
        we_b = nw;
        wa_a = (i_wipe_addr & {7{i_wipe_en}}) | (i_nt_wa & {7{nw}}) | (i_bm_wa & {7{bw}}) | (i_el_wa & {7{ew}})
          | (i_hi_wa & {7{hw}}) | (i_cd_wa & {7{cw}});
        wa_b = i_nt_wb;
        wd_a_sec = (i_nt_wda_sec & {24{nw}}) | (i_bm_wd_sec & {24{bw}}) | (i_el_wd_sec & {24{ew}})
          | (i_hi_wd_sec & {24{hw}}) | (i_cd_wd_sec & {24{cw}});
        wd_b_sec = i_nt_wdb_sec;
      end
      always_ff @(posedge i_clk) begin
        ra_q <= (i_nt_ra & {7{nt}}) | (i_bm_ra & {7{bm}}) | (i_el_ra & {7{el}}) | (i_cd_ra & {7{own_q[CDF][gs]}});
        rb_q <= i_nt_rb & {7{nt}};
      end
      SsPolyBank2 u_bank (
        .i_clk(i_clk), .i_rd_addr_a(ra_q), .i_rd_addr_b(rb_q),
        .o_rd_data_a_sec(rd_a_sec[gs]), .o_rd_data_b_sec(rd_b_sec[gs]),
        .i_wr_en_a(we_a), .i_wr_addr_a(wa_a), .i_wr_data_a_sec(wd_a_sec),
        .i_wr_en_b(we_b), .i_wr_addr_b(wa_b), .i_wr_data_b_sec(wd_b_sec)
      );
    end
  endgenerate

  // The OR over slots of the read data, each masked by ownership: the owned slot's data, or zero.
  function automatic logic [23:0] f_or_slots(input logic [23:0] v [N_SLOTS], input slots_t own);
    f_or_slots = '0;
    for (int unsigned s = 0; s < N_SLOTS; s++) f_or_slots = f_or_slots | (v[s] & {24{own[s]}});
  endfunction

  // Registered once, unconditionally: the slot RAM's output register, the half-select, the mask and the OR
  // fill a cycle on their own (Libero build 902), so each unit's first stage gets the next one.
  always_ff @(posedge i_clk) begin
    out_sec[0] <= f_or_slots(rd_a_sec, own_q[NTX]);
    out_sec[1] <= f_or_slots(rd_b_sec, own_q[NTX]);
    out_sec[2] <= f_or_slots(rd_a_sec, own_q[NTY]);
    out_sec[3] <= f_or_slots(rd_b_sec, own_q[NTY]);
    out_sec[4] <= f_or_slots(rd_a_sec, own_q[BMF]);
    out_sec[5] <= f_or_slots(rd_a_sec, own_q[BMG]);
    out_sec[6] <= f_or_slots(rd_a_sec, own_q[BMD]);
    out_sec[7] <= f_or_slots(rd_a_sec, own_q[ELF]);
    out_sec[8] <= f_or_slots(rd_a_sec, own_q[ELG]);
    out_sec[9] <= f_or_slots(rd_a_sec, own_q[CDF]);
  end
  assign o_nt_xa_sec = out_sec[0];
  assign o_nt_xb_sec = out_sec[1];
  assign o_nt_ya_sec = out_sec[2];
  assign o_nt_yb_sec = out_sec[3];
  assign o_bm_f_sec  = out_sec[4];
  assign o_bm_g_sec  = out_sec[5];
  assign o_bm_a_sec  = out_sec[6];
  assign o_el_f_sec  = out_sec[7];
  assign o_el_g_sec  = out_sec[8];
  assign o_cd_f_sec  = out_sec[9];
endmodule
`default_nettype wire
