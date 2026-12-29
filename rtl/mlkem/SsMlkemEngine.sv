// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemEngine: one ML-KEM-768 engine (design 1738, "Architecture"; plan 5.B). The sequencer steps
// through the program; each micro-op starts one unit, chosen by its kind (and, for POLY, its op):
//   POLY NTT/INTT -> SsNttCore      POLY BM/BMACC -> SsPolyBasemul   POLY ADD..DECOMP -> SsPolyElem
//   CBD, SAMPLE, HASH -> SsMlkemHashIo (with SsPolyCbd, SsPolySampleNtt and the Keccak client port)
//   ENCODE, DECODE -> SsMlkemCodec   CMP, SELECT, MASK, COPY -> SsMlkemCmp   RESPOND -> SsMlkemFrame
// One unit runs at a time (design 1738, "Why one unit at a time"), so each memory role (poly F, G, D;
// words A, B, D) is driven by the running unit and zero otherwise: public signals by select, data by
// masks. That is a contract, not tidiness: SsMlkemPolyFile ORs the roles that select a slot, and role F
// selects by the low bits of a's address even when a is a buffer (DECODE), so a unit's leftover
// address or data on an idle role corrupts another role's write (sim 28866; ss_mlkem_role_check).
// SsMlkemPolyFile adds two registers on the poly side (each slot's read address, and the read data
// after the role OR), so the poly units run at ENG_RD_LAT = ssPolyPkg::RD_LAT + 2 = 4 (plan 5.B Tasks
// 19 and 20); the word roles add none. Its Keccak client port is SsKeccakCore's interface; SsMlkemTop
// ties one core to it.
`default_nettype none
module SsMlkemEngine (
  input  var logic                i_clk,
  input  var logic                i_rst_n,
  input  var logic                i_tvalid,
  output var logic                o_tready,
  input  var logic [63:0]         i_tdata_sec,
  input  var logic                i_tlast,
  output var logic                o_tvalid,
  input  var logic                i_tready,
  output var logic [63:0]         o_tdata_sec,
  output var logic                o_tlast,
  output var logic                o_k_cmd_valid,
  input  var logic                i_k_cmd_ready,
  output var ssKeccakPkg::mode_e  o_k_cmd_mode,
  output var logic                o_k_in_valid,
  input  var logic                i_k_in_ready,
  output var logic [63:0]         o_k_in_data_sec,
  output var logic                o_k_in_last,
  output var logic [3:0]          o_k_in_bytes,
  input  var logic                i_k_out_valid,
  output var logic                o_k_out_ready,
  input  var logic [63:0]         i_k_out_data_sec,
  output var logic                o_k_stop
);
  import ssPolyPkg::*;
  import ssMlkemPkg::*;

  // ---- the sequencer and the micro-op ----
  uop_t        uop;
  logic        start, done, idle, job_begin, wipe_en, go, wipe_req;
  logic [8:0]  wipe_addr;
  logic [7:0]  op;
  logic [31:0] job_cycles;
  logic [23:0] sample_cycles;
  logic        is_ntt, is_bm, is_el, is_hio, is_cod, is_mov, is_rsp, is_dec, is_enc, is_smp;
  elem_op_e    el_op;

  // ---- unit ports ----
  logic        nt_busy, nt_done, nt_xwe, nt_ywe, bm_busy, bm_done, bm_we, el_busy, el_done, el_we;
  logic [6:0]  nt_ra, nt_rb, nt_wa, nt_wb, bm_ra, bm_wa, el_ra, el_wa;
  logic [23:0] nt_wd_a_sec, nt_wd_b_sec, bm_wd_sec, el_wd_sec;
  logic        hi_busy, hi_done, hi_wwe, hi_pwe;
  space_e      hi_rsp, hi_wsp;
  logic [8:0]  hi_raddr, hi_waddr;
  logic [63:0] hi_wd_sec;
  logic [6:0]  hi_pwa;
  logic [23:0] hi_pwd_sec;
  logic        cd_busy, cd_done, cd_pwe, cd_wwe, cd_bad_sec;
  logic [6:0]  cd_pra, cd_pwa;
  logic [23:0] cd_pwd_sec;
  space_e      cd_rsp, cd_wsp;
  logic [8:0]  cd_raddr, cd_waddr;
  logic [63:0] cd_wwd_sec;
  logic        mv_busy, mv_done, mv_den;
  space_e      mv_asp, mv_bsp, mv_dsp;
  logic [8:0]  mv_aaddr, mv_baddr, mv_daddr;
  logic [63:0] mv_dd_sec;
  logic [7:0]  status_sec;
  logic        fr_done, fr_ib_we, fr_ob_sel;
  logic [8:0]  fr_ib_wa, fr_ob_ra;
  logic [63:0] fr_ib_wd_sec, fr_ob_rd_sec;

  // ---- memory roles ----
  logic [23:0] pf_rd_a_sec, pf_rd_b_sec, pg_rd_a_sec, pd_rd_a_sec, pd_rd_b_sec;
  logic [6:0]  pf_ra, pf_rb, pg_ra, pd_ra, pd_rb, pd_wa_a;
  logic [6:0]  px_wa_a, px_wa_b;               // the NTT's write ports, zero unless it is running
  logic        pf_we, pd_we_a, pd_we_b, pw_en;
  logic [23:0] pd_wd_a_sec, px_wd_a_sec, px_wd_b_sec;
  space_e      wa_sp, wb_sp, wd_sp;
  logic [8:0]  wa_addr, wb_addr, wd_addr;
  logic        wd_en;
  logic [63:0] wa_rd_sec, wb_rd_sec, wd_data_sec;

  always_comb begin
    is_ntt = (uop.kind == U_POLY) && ((uop.op == 4'(P_NTT)) || (uop.op == 4'(P_INTT)));
    is_bm  = (uop.kind == U_POLY) && ((uop.op == 4'(P_BM)) || (uop.op == 4'(P_BMACC)));
    is_el  = (uop.kind == U_POLY) && (uop.op >= 4'(P_ADD)) && (uop.op <= 4'(P_DECOMP));
    is_hio = (uop.kind == U_CBD) || (uop.kind == U_SAMPLE) || (uop.kind == U_HASH);
    is_smp = (uop.kind == U_CBD) || (uop.kind == U_SAMPLE);    // the HashIo micro-ops that write a slot
    is_cod = (uop.kind == U_ENCODE) || (uop.kind == U_DECODE);
    is_dec = (uop.kind == U_DECODE);
    is_enc = (uop.kind == U_ENCODE);
    is_mov = (uop.kind == U_CMP) || (uop.kind == U_SELECT) || (uop.kind == U_MASK) || (uop.kind == U_COPY);
    is_rsp = (uop.kind == U_RESPOND);
    case (uop.op)
      4'(P_ADD): el_op = ELEM_ADD;
      4'(P_SUB): el_op = ELEM_SUB;
      4'(P_COMP): begin
        if (uop.tail0 == 8'd1) begin
          el_op = ELEM_COMP1;
        end else if (uop.tail0 == 8'd4) begin
          el_op = ELEM_COMP4;
        end else begin
          el_op = ELEM_COMP10;
        end
      end
      default: begin
        if (uop.tail0 == 8'd1) begin
          el_op = ELEM_DECOMP1;
        end else if (uop.tail0 == 8'd4) begin
          el_op = ELEM_DECOMP4;
        end else begin
          el_op = ELEM_DECOMP10;
        end
      end
    endcase
    done = nt_done || bm_done || el_done || hi_done || cd_done || mv_done || fr_done;

    // Poly roles: F = slot a, G = slot b, D = slot d. Each term is masked by the micro-ops that use
    // that role, not by "the unit is running": HashIo runs HASH and the codec runs ENCODE without
    // writing a slot, and their write address and data are left over then (sim 29096). One exception:
    // COMP and DECOMP drive G with F's own address, which an OR on F's slot leaves unchanged.
    pf_ra       = (nt_ra & {7{is_ntt}}) | (bm_ra & {7{is_bm}}) | (el_ra & {7{is_el}}) | (cd_pra & {7{is_enc}});
    pf_rb       = nt_rb & {7{is_ntt}};
    pg_ra       = (bm_ra & {7{is_bm}}) | (el_ra & {7{is_el}});
    pd_ra       = (nt_ra & {7{is_ntt}}) | (bm_ra & {7{is_bm}});
    pd_rb       = nt_rb & {7{is_ntt}};
    pf_we       = nt_xwe && is_ntt;
    px_wa_a     = nt_wa & {7{is_ntt}};
    px_wa_b     = nt_wb & {7{is_ntt}};
    px_wd_a_sec = nt_wd_a_sec & {24{is_ntt}};
    px_wd_b_sec = nt_wd_b_sec & {24{is_ntt}};
    pd_we_a     = (nt_ywe && is_ntt) || (bm_we && is_bm) || (el_we && is_el) || (hi_pwe && is_smp)
                || (cd_pwe && is_dec);
    pd_we_b     = nt_ywe && is_ntt;
    pd_wa_a     = px_wa_a | (bm_wa & {7{is_bm}}) | (el_wa & {7{is_el}}) | (hi_pwa & {7{is_smp}})
                | (cd_pwa & {7{is_dec}});
    pd_wd_a_sec = px_wd_a_sec | (bm_wd_sec & {24{is_bm}}) | (el_wd_sec & {24{is_el}})
                | (hi_pwd_sec & {24{is_smp}}) | (cd_pwd_sec & {24{is_dec}});
    pw_en       = wipe_en && (wipe_addr < 9'(N_WORD));

    // Word roles: A and D by the running unit, B for CMP and SELECT only.
    if (is_hio) begin
      wa_sp   = hi_rsp;
      wa_addr = hi_raddr;
    end else if (is_cod) begin
      wa_sp   = cd_rsp;
      wa_addr = cd_raddr;
    end else begin
      wa_sp   = mv_asp;
      wa_addr = mv_aaddr;
    end
    wb_sp   = is_mov ? mv_bsp : SP_IBUF;
    wb_addr = mv_baddr & {9{is_mov}};
    wd_en   = (hi_wwe && is_hio) || (cd_wwe && is_cod) || (mv_den && is_mov);
    if (is_hio) begin
      wd_sp   = hi_wsp;
      wd_addr = hi_waddr;
    end else if (is_cod) begin
      wd_sp   = cd_wsp;
      wd_addr = cd_waddr;
    end else begin
      wd_sp   = mv_dsp;
      wd_addr = mv_daddr;
    end
    wd_data_sec = (hi_wd_sec & {64{is_hio}}) | (cd_wwd_sec & {64{is_cod}}) | (mv_dd_sec & {64{is_mov}});
  end

  SsMlkemSeq u_seq (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_go(go), .i_op(op), .i_wipe_req(wipe_req), .i_done(done),
    .o_uop(uop), .o_start(start), .o_idle(idle), .o_job_begin(job_begin), .o_wipe_en(wipe_en),
    .o_wipe_addr(wipe_addr), .o_job_cycles(job_cycles), .o_sample_cycles(sample_cycles)
  );

  SsMlkemFrame u_frame (
    .i_clk(i_clk), .i_rst_n(i_rst_n),
    .i_tvalid(i_tvalid), .o_tready(o_tready), .i_tdata_sec(i_tdata_sec), .i_tlast(i_tlast),
    .o_tvalid(o_tvalid), .i_tready(i_tready), .o_tdata_sec(o_tdata_sec), .o_tlast(o_tlast),
    .i_idle(idle), .o_go(go), .o_op(op), .o_wipe_req(wipe_req), .i_start(start && is_rsp), .o_done(fr_done),
    .o_ib_wr_en(fr_ib_we), .o_ib_wr_addr(fr_ib_wa), .o_ib_wr_data_sec(fr_ib_wd_sec),
    .o_ob_rd_sel(fr_ob_sel), .o_ob_rd_addr(fr_ob_ra), .i_ob_rd_data_sec(fr_ob_rd_sec),
    .i_job_cycles(job_cycles), .i_sample_cycles(sample_cycles), .i_status_sec(status_sec)
  );

  SsMlkemWords u_words (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_wipe_en(wipe_en), .i_wipe_addr(wipe_addr),
    .i_fr_wr_en(fr_ib_we), .i_fr_wr_addr(fr_ib_wa), .i_fr_wr_data_sec(fr_ib_wd_sec),
    .i_fr_rd_sel(fr_ob_sel), .i_fr_rd_addr(fr_ob_ra), .o_fr_rd_data_sec(fr_ob_rd_sec),
    .i_a_sp(wa_sp), .i_a_addr(wa_addr), .o_a_data_sec(wa_rd_sec),
    .i_b_sp(wb_sp), .i_b_addr(wb_addr), .o_b_data_sec(wb_rd_sec),
    .i_d_en(wd_en), .i_d_sp(wd_sp), .i_d_addr(wd_addr), .i_d_data_sec(wd_data_sec)
  );

  SsMlkemPolyFile u_pf (
    .i_clk(i_clk), .i_sel_f(uop.a_addr[3:0]), .i_sel_g(uop.b_addr[3:0]), .i_sel_d(uop.d_addr[3:0]),
    .i_wipe_en(pw_en), .i_wipe_addr(wipe_addr[6:0]),
    .i_f_rd_addr_a(pf_ra), .i_f_rd_addr_b(pf_rb), .o_f_rd_data_a_sec(pf_rd_a_sec), .o_f_rd_data_b_sec(pf_rd_b_sec),
    .i_f_wr_en(pf_we), .i_f_wr_addr_a(px_wa_a), .i_f_wr_addr_b(px_wa_b),
    .i_f_wr_data_a_sec(px_wd_a_sec), .i_f_wr_data_b_sec(px_wd_b_sec),
    .i_g_rd_addr_a(pg_ra), .o_g_rd_data_a_sec(pg_rd_a_sec),
    .i_d_rd_addr_a(pd_ra), .i_d_rd_addr_b(pd_rb), .o_d_rd_data_a_sec(pd_rd_a_sec), .o_d_rd_data_b_sec(pd_rd_b_sec),
    .i_d_wr_en_a(pd_we_a), .i_d_wr_en_b(pd_we_b), .i_d_wr_addr_a(pd_wa_a), .i_d_wr_addr_b(px_wa_b),
    .i_d_wr_data_a_sec(pd_wd_a_sec), .i_d_wr_data_b_sec(px_wd_b_sec)
  );

  // ss 3's units at the PolyFile's read latency ENG_RD_LAT: bank X of the NTT is slot a (role F),
  // bank Y slot d (role D), i_src = 0.
  SsNttCore #(.RD_LAT(ENG_RD_LAT)) u_ntt (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start && is_ntt), .i_inv(uop.op == 4'(P_INTT)), .i_src(1'b0),
    .o_busy(nt_busy), .o_done(nt_done), .o_rd_addr_a(nt_ra), .o_rd_addr_b(nt_rb),
    .i_x_rd_data_a_sec(pf_rd_a_sec), .i_x_rd_data_b_sec(pf_rd_b_sec),
    .i_y_rd_data_a_sec(pd_rd_a_sec), .i_y_rd_data_b_sec(pd_rd_b_sec),
    .o_x_wr_en(nt_xwe), .o_y_wr_en(nt_ywe), .o_wr_addr_a(nt_wa), .o_wr_addr_b(nt_wb),
    .o_wr_data_a_sec(nt_wd_a_sec), .o_wr_data_b_sec(nt_wd_b_sec)
  );
  SsPolyBasemul #(.RD_LAT(ENG_RD_LAT)) u_bm (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start && is_bm), .i_acc(uop.op == 4'(P_BMACC)),
    .o_busy(bm_busy), .o_done(bm_done), .o_rd_addr(bm_ra),
    .i_f_data_sec(pf_rd_a_sec), .i_g_data_sec(pg_rd_a_sec), .i_a_data_sec(pd_rd_a_sec),
    .o_wr_en(bm_we), .o_wr_addr(bm_wa), .o_wr_data_sec(bm_wd_sec)
  );
  SsPolyElem #(.RD_LAT(ENG_RD_LAT)) u_el (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start && is_el), .i_op(el_op),
    .o_busy(el_busy), .o_done(el_done), .o_rd_addr(el_ra),
    .i_f_data_sec(pf_rd_a_sec), .i_g_data_sec(pg_rd_a_sec),
    .o_wr_en(el_we), .o_wr_addr(el_wa), .o_wr_data_sec(el_wd_sec)
  );

  SsMlkemHashIo u_hio (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start && is_hio), .i_kind(uop.kind), .i_mode(uop.op[1:0]),
    .i_n(uop.n), .i_a_sp(uop.a_sp), .i_a_addr(uop.a_addr), .i_tail_len(uop.tail_len), .i_tail0(uop.tail0),
    .i_tail1(uop.tail1), .i_d_sp(uop.d_sp), .i_d_addr(uop.d_addr), .i_out_words(uop.b_addr),
    .o_busy(hi_busy), .o_done(hi_done),
    .o_rd_sp(hi_rsp), .o_rd_addr(hi_raddr), .i_rd_data_sec(wa_rd_sec),
    .o_wr_en(hi_wwe), .o_wr_sp(hi_wsp), .o_wr_addr(hi_waddr), .o_wr_data_sec(hi_wd_sec),
    .o_p_wr_en(hi_pwe), .o_p_wr_addr(hi_pwa), .o_p_wr_data_sec(hi_pwd_sec),
    .o_cmd_valid(o_k_cmd_valid), .i_cmd_ready(i_k_cmd_ready), .o_cmd_mode(o_k_cmd_mode),
    .o_in_valid(o_k_in_valid), .i_in_ready(i_k_in_ready), .o_in_data_sec(o_k_in_data_sec),
    .o_in_last(o_k_in_last), .o_in_bytes(o_k_in_bytes),
    .i_out_valid(i_k_out_valid), .o_out_ready(o_k_out_ready), .i_out_data_sec(i_k_out_data_sec),
    .o_stop(o_k_stop)
  );

  SsMlkemCodec u_cod (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start && is_cod), .i_enc(uop.kind == U_ENCODE), .i_d(uop.op),
    .i_src_sp(uop.a_sp), .i_src_addr(uop.a_addr), .i_dst_sp(uop.d_sp), .i_dst_addr(uop.d_addr),
    .o_busy(cd_busy), .o_done(cd_done), .o_bad_sec(cd_bad_sec),
    .o_p_rd_addr(cd_pra), .i_p_rd_data_sec(pf_rd_a_sec),
    .o_p_wr_en(cd_pwe), .o_p_wr_addr(cd_pwa), .o_p_wr_data_sec(cd_pwd_sec),
    .o_w_rd_sp(cd_rsp), .o_w_rd_addr(cd_raddr), .i_w_rd_data_sec(wa_rd_sec),
    .o_w_wr_en(cd_wwe), .o_w_wr_sp(cd_wsp), .o_w_wr_addr(cd_waddr), .o_w_wr_data_sec(cd_wwd_sec)
  );

  SsMlkemCmp u_cmp (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr_flags(job_begin), .i_start(start && is_mov), .i_kind(uop.kind),
    .i_n(uop.n), .i_a_sp(uop.a_sp), .i_a_addr(uop.a_addr), .i_b_sp(uop.b_sp), .i_b_addr(uop.b_addr),
    .i_d_sp(uop.d_sp), .i_d_addr(uop.d_addr), .i_flag(uop.flag),
    .i_dec_done(cd_done && is_dec), .i_dec_flag(uop.flag), .i_dec_bad_sec(cd_bad_sec),
    .o_busy(mv_busy), .o_done(mv_done),
    .o_a_sp(mv_asp), .o_a_addr(mv_aaddr), .i_a_data_sec(wa_rd_sec),
    .o_b_sp(mv_bsp), .o_b_addr(mv_baddr), .i_b_data_sec(wb_rd_sec),
    .o_d_en(mv_den), .o_d_sp(mv_dsp), .o_d_addr(mv_daddr), .o_d_data_sec(mv_dd_sec),
    .o_status_sec(status_sec)
  );
endmodule
`default_nettype wire
