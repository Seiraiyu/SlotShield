// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsCluster: N_ENG ML-KEM-768 engines behind one pair of streams (design 1828, "Dispatcher"; plan 7.D). To
// SsDmaTop it looks like SsMlkemTop: requests in, answers out, i_clr the soft reset. Answers come out of
// order; the host matches them by tag. The card gives exactly one answer for every request it takes.
//   in   SsMlkemLoad reads the header (declassification point D1) and checks the packet. The engine is chosen
//        before the header is taken: one with no job if there is one, else one with a free input bank, round
//        robin in both cases. With no engine on, any free bank does, and the job gets ST_ENGINE_FAULT.
//        The words go to every engine at once, registered twice on the way; the chosen one keeps them. So no
//        ready signal crosses the chip: 7.A's probe had its worst path there.
//   out  whole answers, round robin over the engines that have one, through one register stage at each end
// i_eng_en switches engines on and off for new jobs; jobs already in an engine finish. i_eng_rst resets one.
// Control reads handshakes, lengths, header fields, bank states and timers: public. Data is _sec.
`default_nettype none
module SsCluster #(
  parameter int unsigned N_ENG    = 8,         // 1 to 8
  parameter int unsigned DEADLINE = 32768
) (
  input  var logic              i_clk,
  input  var logic              i_rst_n,
  input  var logic              i_clr,
  input  var logic              i_tvalid,
  output var logic              o_tready,
  input  var logic [63:0]       i_tdata_sec,
  input  var logic              i_tlast,
  output var logic              o_tvalid,
  input  var logic              i_tready,
  output var logic [63:0]       o_tdata_sec,
  output var logic              o_tlast,
  // SsDmaRegs, "engines"; bits at and above N_ENG are ignored, or read 0
  input  var logic [7:0]        i_eng_en,
  input  var logic [7:0]        i_eng_rst,
  output var logic [3:0]        o_eng_count,
  output var logic [7:0]        o_eng_busy,
  output var logic [7:0]        o_eng_off,
  output var logic [7:0][7:0]   o_eng_faults,
  output var logic [7:0][31:0]  o_eng_jobs
);
  import ssMlkemPkg::*;

  // From SsMlkemLoad's o_done until the choice has seen the bank taken: two registers to the bank, its state,
  // free_q and pick_q.
  localparam bit [2:0] SETTLE = 3'd6;

  logic              rst_d_n_q;
  logic              ld_ready, ld_we, ld_done, go;
  logic [8:0]        ld_addr;
  logic [63:0]       ld_sec, b_sec_q;
  logic [7:0]        ld_op, ld_err;
  logic [31:0]       ld_tag;
  logic [N_ENG-1:0]  en_q, erst_q, free, idle, off, on, free_q, idle_q, on_q;
  logic [N_ENG-1:0]  set_idle, set_free, set_none, pick, pick_q, sel, sel_q;
  logic              none_q, none_sel, none_sel_q, hdr;
  logic [2:0]        settle_q;
  logic [N_ENG-1:0]  b_sel_q;
  logic              b_we_q, b_done_q;
  logic [8:0]        b_addr_q;
  logic [7:0]        b_op_q, b_err_q;
  logic [31:0]       b_tag_q;
  logic [N_ENG-1:0]  a_valid, a_last, gnt, gnt_q, last_q;
  logic              gnt_act_q, m_valid, m_ready, m_last, c_valid;
  logic [63:0]       a_sec [N_ENG];
  logic [63:0]       or_sec [N_ENG+1];        // the granted engine's word: an OR over masked ones

  // Round robin: the lowest bit of x above last's, else the lowest bit of x. One-hot, or zero if x is.
  function automatic logic [N_ENG-1:0] f_rr(input logic [N_ENG-1:0] x, input logic [N_ENG-1:0] last);
    logic [N_ENG-1:0] hi;
    hi = x & ~((last - N_ENG'(1)) | last);
    if (hi != '0) f_rr = hi & (~hi + N_ENG'(1));
    else f_rr = x & (~x + N_ENG'(1));
  endfunction

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      rst_d_n_q <= 1'b0;
    end else begin
      rst_d_n_q <= !i_clr;
    end
  end

  // ---- in ----
  SsMlkemLoad u_load (
    .i_clk(i_clk), .i_rst_n(rst_d_n_q),
    .i_tvalid(i_tvalid), .o_tready(ld_ready), .i_tdata_sec(i_tdata_sec), .i_tlast(i_tlast),
    .i_free(go), .o_we(ld_we), .o_addr(ld_addr), .o_data_sec(ld_sec),
    .o_done(ld_done), .o_op(ld_op), .o_tag(ld_tag), .o_err(ld_err)
  );

  always_comb begin
    on       = en_q & ~off;
    set_idle = on_q & free_q & idle_q;
    set_free = on_q & free_q;
    set_none = free_q & {N_ENG{on_q == '0}};
    if (set_idle != '0) pick = f_rr(set_idle, sel_q);
    else pick = f_rr(set_free | set_none, sel_q);
    go       = (settle_q == 3'd0) && (pick_q != '0);
    hdr      = ld_we && (ld_addr == 9'd0);          // the header is taken now, by pick_q's engine
    sel      = hdr ? pick_q : sel_q;
    none_sel = hdr ? none_q : none_sel_q;
  end

  always_ff @(posedge i_clk, negedge rst_d_n_q) begin
    if (!rst_d_n_q) begin
      en_q       <= '0;
      erst_q     <= '0;
      free_q     <= '0;
      idle_q     <= '0;
      on_q       <= '0;
      pick_q     <= '0;
      none_q     <= 1'b0;
      sel_q      <= N_ENG'(1) << (N_ENG - 1);
      none_sel_q <= 1'b0;
      settle_q   <= SETTLE;
      b_sel_q    <= '0;
      b_we_q     <= 1'b0;
      b_done_q   <= 1'b0;
      b_addr_q   <= '0;
      b_op_q     <= '0;
      b_tag_q    <= '0;
      b_err_q    <= '0;
    end else begin
      en_q       <= i_eng_en[N_ENG-1:0];
      erst_q     <= i_eng_rst[N_ENG-1:0];
      free_q     <= free;
      idle_q     <= idle;
      on_q       <= on;
      pick_q     <= pick;
      none_q     <= (on_q == '0);
      sel_q      <= sel;
      none_sel_q <= none_sel;
      if (ld_done) begin
        settle_q <= SETTLE;
      end else begin
        settle_q <= settle_q - {2'b0, settle_q != 3'd0};
      end
      b_sel_q    <= sel;
      b_we_q     <= ld_we;
      b_done_q   <= ld_done;
      b_addr_q   <= ld_addr;
      b_op_q     <= ld_op;
      b_tag_q    <= ld_tag;
      b_err_q    <= ((ld_err == ST_OK) && none_sel) ? ST_ENGINE_FAULT : ld_err;
    end
  end

  always_ff @(posedge i_clk) begin
    b_sec_q <= ld_sec;
  end

  // ---- the engines ----
  generate
    for (genvar gi = 0; gi < 8; gi++) begin: l_eng
      if (gi < N_ENG) begin: l_on
        SsClusterEng #(.DEADLINE(DEADLINE)) u_eng (
          .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr(i_clr),
          .i_ld_sel(b_sel_q[gi]), .i_ld_we(b_we_q), .i_ld_addr(b_addr_q), .i_ld_data_sec(b_sec_q),
          .i_ld_done(b_done_q), .i_ld_op(b_op_q), .i_ld_tag(b_tag_q), .i_ld_err(b_err_q),
          .o_free(free[gi]), .o_idle(idle[gi]), .i_eng_rst(erst_q[gi]), .o_off(off[gi]),
          .o_faults(o_eng_faults[gi]), .o_jobs(o_eng_jobs[gi]),
          .o_tvalid(a_valid[gi]), .i_tready(gnt_q[gi] && m_ready), .o_tdata_sec(a_sec[gi]), .o_tlast(a_last[gi])
        );
        assign o_eng_busy[gi] = !idle_q[gi];
        assign o_eng_off[gi]  = off[gi];
      end else begin: l_none
        assign o_eng_busy[gi]   = 1'b0;
        assign o_eng_off[gi]    = 1'b0;
        assign o_eng_faults[gi] = '0;
        assign o_eng_jobs[gi]   = '0;
      end
    end
  endgenerate
  assign o_eng_count = 4'(N_ENG);

  assign or_sec[0] = '0;
  generate
    for (genvar gi = 0; gi < N_ENG; gi++) begin: l_or
      assign or_sec[gi+1] = or_sec[gi] | (a_sec[gi] & {64{gnt_q[gi]}});
    end
  endgenerate

  // ---- out: gnt_q holds one engine from its answer's first word to its last ----
  always_comb begin
    m_valid = |(a_valid & gnt_q);
    m_last  = |(a_last & gnt_q);
    gnt     = f_rr(a_valid, last_q);
  end

  always_ff @(posedge i_clk, negedge rst_d_n_q) begin
    if (!rst_d_n_q) begin
      gnt_q     <= '0;
      gnt_act_q <= 1'b0;
      last_q    <= N_ENG'(1) << (N_ENG - 1);
    end else if (!gnt_act_q) begin
      gnt_q     <= gnt;
      gnt_act_q <= (gnt != '0);
      last_q    <= (gnt != '0) ? gnt : last_q;
    end else if (m_valid && m_ready && m_last) begin
      gnt_q     <= '0;
      gnt_act_q <= 1'b0;
      last_q    <= last_q;
    end else begin
      gnt_q     <= gnt_q;
      gnt_act_q <= 1'b1;
      last_q    <= last_q;
    end
  end

  SsClusterReg u_out (
    .i_clk(i_clk), .i_rst_n(rst_d_n_q),
    .i_valid(m_valid), .o_ready(m_ready), .i_data_sec(or_sec[N_ENG]), .i_last(m_last),
    .o_valid(c_valid), .i_ready(i_tready), .o_data_sec(o_tdata_sec), .o_last(o_tlast)
  );

  // The DMA samples these two in the one cycle rst_d_n_q is low (SsMlkemClrGate).
  SsMlkemClrGate u_gate (
    .i_run(rst_d_n_q),
    .i_eng_tready(ld_ready), .o_tready(o_tready),
    .i_eng_tvalid(c_valid), .o_tvalid(o_tvalid)
  );
endmodule
`default_nettype wire
