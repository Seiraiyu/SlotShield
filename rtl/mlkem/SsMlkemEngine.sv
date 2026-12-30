// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemEngine: one ML-KEM-768 engine without its job buffers (design 1828, "The overlapped engine"; plan
// 7.B). SsMlkemSeq starts the program's micro-ops; each belongs to one of six units, which run side by
// side (ssMlkemPkg::unit_e):
//   NTT  SsNttCore        POLY NTT, INTT            HIO  SsMlkemHashIo  CBD, SAMPLE, HASH (with SsPolyCbd,
//   BM   SsPolyBasemul    POLY BM, BMACC                 SsPolySampleNtt and the Keccak client port)
//   EL   SsPolyElem       POLY ADD..DECOMP          COD  SsMlkemCodec   ENCODE, DECODE
//                                                   MOV  SsMlkemCmp     CMP, SELECT, MASK, COPY
// Each unit has its own ports into the polynomial slots (SsMlkemPolyFile) and the word memories
// (SsMlkemWords), so a unit can't disturb another's data. What two units share (a slot, a memory
// port) the program's wait masks keep apart, and the generator proves that they do (mlkem_sched.py).
// Each unit latches its micro-op at its start, because o_uop moves on while it runs. The two fields
// used later than the start are kept here: whether the codec's op is DECODE, with its flag, and whether
// SsMlkemCmp's op has a second operand.
// The job's input and output banks are outside (SsMlkemBanks), because they also serve the jobs before
// and after. The poly units run at ENG_RD_LAT = ssPolyPkg::RD_LAT + 2 = 4 (SsMlkemPolyFile's two registers).
// The Keccak client port is SsKeccakCore's interface; SsMlkemTop ties one core to it.
`default_nettype none
module SsMlkemEngine (
  input  var logic                i_clk,
  input  var logic                i_rst_n,
  // the next job (SsMlkemBanks)
  input  var logic                i_job_rdy,
  input  var logic [7:0]          i_job_op,
  input  var logic                i_job_err,
  output var logic                o_respond,        // the job is finished; the next three are its results
  output var logic [31:0]         o_job_cycles,
  output var logic [23:0]         o_sample_cycles,
  output var logic [7:0]          o_status_sec,
  // the job's input bank (read) and output bank (read and write)
  output var logic [8:0]          o_ib_rd_addr,
  input  var logic [63:0]         i_ib_rd_data_sec,
  output var logic [8:0]          o_ob_rd_addr,
  input  var logic [63:0]         i_ob_rd_data_sec,
  output var logic                o_ob_wr_en,
  output var logic [8:0]          o_ob_wr_addr,
  output var logic [63:0]         o_ob_wr_data_sec,
  // the Keccak client port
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

  // ---- the sequencer ----
  uop_t        uop;                        // the micro-op that starts now; units latch it
  logic [5:0]  start, busy, done;          // by unit_e
  logic [5:0]  act_q;                      // the unit's latched operands count: start + 1 to done + 1
  logic        job_begin, wipe_en;
  logic [6:0]  wipe_addr;
  elem_op_e    el_op;
  logic        cod_dec_q, mov_b_q;         // the codec runs a DECODE; SsMlkemCmp's op reads b
  flag_e       cod_flag_q;                 // the DECODE's flag

  // ---- unit ports ----
  logic        nt_busy, nt_done, nt_xwe, nt_ywe, bm_busy, bm_done, bm_we, el_busy, el_done, el_we;
  logic [6:0]  nt_ra, nt_rb, nt_wa, nt_wb, bm_ra, bm_wa, el_ra, el_wa;
  logic [23:0] nt_wd_a_sec, nt_wd_b_sec, bm_wd_sec, el_wd_sec;
  logic [23:0] nt_xa_sec, nt_xb_sec, nt_ya_sec, nt_yb_sec, bm_f_sec, bm_g_sec, bm_a_sec, el_f_sec, el_g_sec, cd_f_sec;
  logic        hi_busy, hi_done, hi_wwe, hi_pwe;
  space_e      hi_rsp, hi_wsp;
  logic [8:0]  hi_raddr, hi_waddr;
  logic [63:0] hi_rd_sec, hi_wd_sec;
  logic [6:0]  hi_pwa;
  logic [23:0] hi_pwd_sec;
  logic        cd_busy, cd_done, cd_pwe, cd_wwe, cd_bad_sec;
  logic [6:0]  cd_pra, cd_pwa;
  logic [23:0] cd_pwd_sec;
  space_e      cd_rsp, cd_wsp;
  logic [8:0]  cd_raddr, cd_waddr;
  logic [63:0] cd_rd_sec, cd_wwd_sec;
  logic        mv_busy, mv_done, mv_den;
  space_e      mv_asp, mv_bsp, mv_dsp;
  logic [8:0]  mv_aaddr, mv_baddr, mv_daddr;
  logic [63:0] mv_ad_sec, mv_bd_sec, mv_dd_sec;

  always_comb begin
    done         = '0;
    done[UN_NTT] = nt_done;
    done[UN_BM]  = bm_done;
    done[UN_EL]  = el_done;
    done[UN_HIO] = hi_done;
    done[UN_COD] = cd_done;
    done[UN_MOV] = mv_done;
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
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      act_q      <= '0;
      cod_dec_q  <= 1'b0;
      cod_flag_q <= FL_NONE;
      mov_b_q    <= 1'b0;
    end else begin
      act_q      <= start | (act_q & busy);
      cod_dec_q  <= start[UN_COD] ? (uop.kind == U_DECODE) : cod_dec_q;
      cod_flag_q <= start[UN_COD] ? uop.flag : cod_flag_q;
      mov_b_q    <= start[UN_MOV] ? ((uop.kind == U_CMP) || (uop.kind == U_SELECT)) : mov_b_q;
    end
  end

  SsMlkemSeq u_seq (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_job_rdy(i_job_rdy), .i_job_op(i_job_op), .i_job_err(i_job_err),
    .i_done(done), .o_uop(uop), .o_start(start), .o_busy(busy), .o_job_begin(job_begin), .o_respond(o_respond),
    .o_wipe_en(wipe_en), .o_wipe_addr(wipe_addr), .o_job_cycles(o_job_cycles), .o_sample_cycles(o_sample_cycles)
  );

  SsMlkemWords u_words (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_wipe_en(wipe_en), .i_wipe_addr(wipe_addr),
    .i_hi_act(act_q[UN_HIO]), .i_hi_sp(hi_rsp), .i_hi_addr(hi_raddr), .o_hi_data_sec(hi_rd_sec),
    .i_cd_act(act_q[UN_COD] && cod_dec_q), .i_cd_sp(cd_rsp), .i_cd_addr(cd_raddr), .o_cd_data_sec(cd_rd_sec),
    .i_ma_act(act_q[UN_MOV]), .i_ma_sp(mv_asp), .i_ma_addr(mv_aaddr), .o_ma_data_sec(mv_ad_sec),
    .i_mb_act(act_q[UN_MOV] && mov_b_q), .i_mb_sp(mv_bsp), .i_mb_addr(mv_baddr), .o_mb_data_sec(mv_bd_sec),
    .i_hi_we(hi_wwe), .i_hi_wsp(hi_wsp), .i_hi_wa(hi_waddr), .i_hi_wd_sec(hi_wd_sec),
    .i_cd_we(cd_wwe), .i_cd_wsp(cd_wsp), .i_cd_wa(cd_waddr), .i_cd_wd_sec(cd_wwd_sec),
    .i_md_we(mv_den), .i_md_wsp(mv_dsp), .i_md_wa(mv_daddr), .i_md_wd_sec(mv_dd_sec),
    .o_ib_rd_addr(o_ib_rd_addr), .i_ib_rd_data_sec(i_ib_rd_data_sec),
    .o_ob_rd_addr(o_ob_rd_addr), .i_ob_rd_data_sec(i_ob_rd_data_sec),
    .o_ob_wr_en(o_ob_wr_en), .o_ob_wr_addr(o_ob_wr_addr), .o_ob_wr_data_sec(o_ob_wr_data_sec)
  );

  SsMlkemPolyFile u_pf (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_uop(uop), .i_start(start), .i_busy(busy),
    .i_wipe_en(wipe_en), .i_wipe_addr(wipe_addr),
    .i_nt_ra(nt_ra), .i_nt_rb(nt_rb), .o_nt_xa_sec(nt_xa_sec), .o_nt_xb_sec(nt_xb_sec),
    .o_nt_ya_sec(nt_ya_sec), .o_nt_yb_sec(nt_yb_sec), .i_nt_xwe(nt_xwe), .i_nt_ywe(nt_ywe),
    .i_nt_wa(nt_wa), .i_nt_wb(nt_wb), .i_nt_wda_sec(nt_wd_a_sec), .i_nt_wdb_sec(nt_wd_b_sec),
    .i_bm_ra(bm_ra), .o_bm_f_sec(bm_f_sec), .o_bm_g_sec(bm_g_sec), .o_bm_a_sec(bm_a_sec),
    .i_bm_we(bm_we), .i_bm_wa(bm_wa), .i_bm_wd_sec(bm_wd_sec),
    .i_el_ra(el_ra), .o_el_f_sec(el_f_sec), .o_el_g_sec(el_g_sec),
    .i_el_we(el_we), .i_el_wa(el_wa), .i_el_wd_sec(el_wd_sec),
    .i_hi_we(hi_pwe), .i_hi_wa(hi_pwa), .i_hi_wd_sec(hi_pwd_sec),
    .i_cd_ra(cd_pra), .o_cd_f_sec(cd_f_sec), .i_cd_we(cd_pwe), .i_cd_wa(cd_pwa), .i_cd_wd_sec(cd_pwd_sec)
  );

  // ss 3's units at the PolyFile's read latency ENG_RD_LAT: bank X of the NTT is slot a, bank Y
  // slot d, i_src = 0.
  SsNttCore #(.RD_LAT(ENG_RD_LAT)) u_ntt (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start[UN_NTT]), .i_inv(uop.op == 4'(P_INTT)), .i_src(1'b0),
    .o_busy(nt_busy), .o_done(nt_done), .o_rd_addr_a(nt_ra), .o_rd_addr_b(nt_rb),
    .i_x_rd_data_a_sec(nt_xa_sec), .i_x_rd_data_b_sec(nt_xb_sec),
    .i_y_rd_data_a_sec(nt_ya_sec), .i_y_rd_data_b_sec(nt_yb_sec),
    .o_x_wr_en(nt_xwe), .o_y_wr_en(nt_ywe), .o_wr_addr_a(nt_wa), .o_wr_addr_b(nt_wb),
    .o_wr_data_a_sec(nt_wd_a_sec), .o_wr_data_b_sec(nt_wd_b_sec)
  );
  SsPolyBasemul #(.RD_LAT(ENG_RD_LAT)) u_bm (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start[UN_BM]), .i_acc(uop.op == 4'(P_BMACC)),
    .o_busy(bm_busy), .o_done(bm_done), .o_rd_addr(bm_ra),
    .i_f_data_sec(bm_f_sec), .i_g_data_sec(bm_g_sec), .i_a_data_sec(bm_a_sec),
    .o_wr_en(bm_we), .o_wr_addr(bm_wa), .o_wr_data_sec(bm_wd_sec)
  );
  SsPolyElem #(.RD_LAT(ENG_RD_LAT)) u_el (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start[UN_EL]), .i_op(el_op),
    .o_busy(el_busy), .o_done(el_done), .o_rd_addr(el_ra),
    .i_f_data_sec(el_f_sec), .i_g_data_sec(el_g_sec),
    .o_wr_en(el_we), .o_wr_addr(el_wa), .o_wr_data_sec(el_wd_sec)
  );

  SsMlkemHashIo u_hio (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start[UN_HIO]), .i_kind(uop.kind), .i_mode(uop.op[1:0]),
    .i_n(uop.n), .i_a_sp(uop.a_sp), .i_a_addr(uop.a_addr), .i_tail_len(uop.tail_len), .i_tail0(uop.tail0),
    .i_tail1(uop.tail1), .i_d_sp(uop.d_sp), .i_d_addr(uop.d_addr), .i_out_words(uop.b_addr),
    .o_busy(hi_busy), .o_done(hi_done),
    .o_rd_sp(hi_rsp), .o_rd_addr(hi_raddr), .i_rd_data_sec(hi_rd_sec),
    .o_wr_en(hi_wwe), .o_wr_sp(hi_wsp), .o_wr_addr(hi_waddr), .o_wr_data_sec(hi_wd_sec),
    .o_p_wr_en(hi_pwe), .o_p_wr_addr(hi_pwa), .o_p_wr_data_sec(hi_pwd_sec),
    .o_cmd_valid(o_k_cmd_valid), .i_cmd_ready(i_k_cmd_ready), .o_cmd_mode(o_k_cmd_mode),
    .o_in_valid(o_k_in_valid), .i_in_ready(i_k_in_ready), .o_in_data_sec(o_k_in_data_sec),
    .o_in_last(o_k_in_last), .o_in_bytes(o_k_in_bytes),
    .i_out_valid(i_k_out_valid), .o_out_ready(o_k_out_ready), .i_out_data_sec(i_k_out_data_sec),
    .o_stop(o_k_stop)
  );

  SsMlkemCodec u_cod (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start[UN_COD]), .i_enc(uop.kind == U_ENCODE), .i_d(uop.op),
    .i_src_sp(uop.a_sp), .i_src_addr(uop.a_addr), .i_dst_sp(uop.d_sp), .i_dst_addr(uop.d_addr),
    .o_busy(cd_busy), .o_done(cd_done), .o_bad_sec(cd_bad_sec),
    .o_p_rd_addr(cd_pra), .i_p_rd_data_sec(cd_f_sec),
    .o_p_wr_en(cd_pwe), .o_p_wr_addr(cd_pwa), .o_p_wr_data_sec(cd_pwd_sec),
    .o_w_rd_sp(cd_rsp), .o_w_rd_addr(cd_raddr), .i_w_rd_data_sec(cd_rd_sec),
    .o_w_wr_en(cd_wwe), .o_w_wr_sp(cd_wsp), .o_w_wr_addr(cd_waddr), .o_w_wr_data_sec(cd_wwd_sec)
  );

  SsMlkemCmp u_cmp (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr_flags(job_begin), .i_start(start[UN_MOV]), .i_kind(uop.kind),
    .i_n(uop.n), .i_a_sp(uop.a_sp), .i_a_addr(uop.a_addr), .i_b_sp(uop.b_sp), .i_b_addr(uop.b_addr),
    .i_d_sp(uop.d_sp), .i_d_addr(uop.d_addr), .i_flag(uop.flag),
    .i_dec_done(cd_done && cod_dec_q), .i_dec_flag(cod_flag_q), .i_dec_bad_sec(cd_bad_sec),
    .o_busy(mv_busy), .o_done(mv_done),
    .o_a_sp(mv_asp), .o_a_addr(mv_aaddr), .i_a_data_sec(mv_ad_sec),
    .o_b_sp(mv_bsp), .o_b_addr(mv_baddr), .i_b_data_sec(mv_bd_sec),
    .o_d_en(mv_den), .o_d_sp(mv_dsp), .o_d_addr(mv_daddr), .o_d_data_sec(mv_dd_sec),
    .o_status_sec(o_status_sec)
  );
endmodule
`default_nettype wire
