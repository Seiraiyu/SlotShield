// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_checks.svh: hooks the ownership check and the five wipe checks onto one SsMlkemTop (plan 7.B). Four benches
// need the same thirty connections, so they are here once.
//   `SS_MLKEM_CHECKS(P, TOP, NOWIPE, NOROLE)
// P is a prefix for the names it declares, TOP the hierarchical path of an SsMlkemTop, and NOWIPE and NOROLE
// the negatives' switches: high, the wipe checks see no wipe, and the ownership check sees nothing. Declares
//   P``_wipes, P``_owed       the five wipe checks' counts, added up
//   P``_writes, P``_overlap   the ownership check's counts
//   P``_inside                what the engine is doing now: [0] loading, [1] computing, [2] sending,
//                             [3] an input bank wiping, [4] an output bank wiping, [5] slots wiping
`ifndef SS_MLKEM_CHECKS_SVH
`define SS_MLKEM_CHECKS_SVH

`define SS_MLKEM_CHECKS(P, TOP, NOWIPE, NOROLE) \
  `SS_MLKEM_CHECKS_AT(P, TOP, TOP.rst_e_n_q, TOP.u_load.st_q != 2'd0, TOP.u_load.o_we && (TOP.u_load.o_addr == 9'd0), NOWIPE, NOROLE)

// One engine of a cluster (plan 7.D): TOP is an SsClusterEng. Its loader is outside and its banks have a reset of their own.
// Declares P``_resets too: ss_cluster_rst_check's count of this engine's own resets.
`define SS_CLUSTER_RST_CHECK(P, TOP) \
  int unsigned P``_resets; \
  ss_cluster_rst_check P``_rst ( \
    .clk(clk), .rst_b_n(TOP.rst_b_n_q), .rst_e_n(TOP.rst_e_n_q), \
    .in_held({TOP.u_banks.in_q[1] == 2'd2, TOP.u_banks.in_q[0] == 2'd2}), \
    .in_ok({TOP.u_banks.in_err_q[1] == ssMlkemPkg::ST_OK, TOP.u_banks.in_err_q[0] == ssMlkemPkg::ST_OK}), \
    .loading(TOP.act_q), .poison(TOP.poison_q), .ld_we(TOP.ld_we_q), .ld_addr(TOP.ld_addr_q), \
    .out_held({TOP.u_banks.out_q[1] == 2'd2, TOP.u_banks.out_q[0] == 2'd2}), \
    .out_we({TOP.u_banks.l_bank[1].owe, TOP.u_banks.l_bank[0].owe}), .o_resets(P``_resets));

`define SS_CLUSTER_ENG_CHECKS(P, TOP) \
  `SS_CLUSTER_RST_CHECK(P, TOP) \
  `SS_MLKEM_CHECKS_AT(P, TOP, TOP.rst_b_n_q, TOP.act_q, TOP.ld_we_q && !TOP.act_q, 1'b0, 1'b0)

`define SS_MLKEM_CHECKS_AT(P, TOP, RSTB, LOADING, LDFIRST, NOWIPE, NOROLE) \
  int unsigned P``_wipes, P``_owed, P``_writes, P``_overlap; \
  int unsigned P``_w [5]; \
  int unsigned P``_o [5]; \
  logic [5:0]  P``_inside; \
  logic [ssMlkemPkg::N_SLOTS-1:0] P``_z; \
  assign P``_wipes = P``_w[0] + P``_w[1] + P``_w[2] + P``_w[3] + P``_w[4]; \
  assign P``_owed  = P``_o[0] + P``_o[1] + P``_o[2] + P``_o[3] + P``_o[4]; \
  assign P``_inside[0] = (LOADING); \
  assign P``_inside[1] = (TOP.u_eng.u_seq.st_q == 3'd3) || (TOP.u_eng.u_seq.st_q == 3'd4); \
  assign P``_inside[2] = TOP.u_send.out_q; \
  assign P``_inside[3] = (TOP.u_banks.in_q[0] == 2'd0) || (TOP.u_banks.in_q[1] == 2'd0); \
  assign P``_inside[4] = (TOP.u_banks.out_q[0] == 2'd0) || (TOP.u_banks.out_q[1] == 2'd0); \
  assign P``_inside[5] = TOP.u_eng.u_seq.o_wipe_en; \
  for (genvar g = 0; g < ssMlkemPkg::N_SLOTS; g++) begin: P``_slot \
    assign P``_z[g] = TOP.u_eng.u_pf.l_slot[g].we_a && !TOP.u_eng.u_pf.l_slot[g].we_b \
                    && (TOP.u_eng.u_pf.l_slot[g].wd_a_sec == '0); \
  end \
  ss_mlkem_wipe_check #(.DEPTH(ssPolyPkg::N_WORD), .WHAT("slots and seeds")) P``_wc ( \
    .clk(clk), .rst_n(TOP.rst_e_n_q), .en(TOP.u_eng.u_seq.o_wipe_en && !(NOWIPE)), \
    .addr({2'b00, TOP.u_eng.u_seq.o_wipe_addr}), \
    .zero((&P``_z) && (TOP.u_eng.u_words.sd_wd_sec == '0) \
          && (TOP.u_eng.u_words.sd_we || (TOP.u_eng.u_seq.o_wipe_addr >= 7'd32))), \
    .used(TOP.u_eng.u_seq.o_job_begin), .owe(TOP.u_eng.u_seq.o_job_begin), \
    .o_wipes(P``_w[0]), .o_owed(P``_o[0])); \
  for (genvar g = 0; g < 2; g++) begin: P``_bank \
    ss_mlkem_wipe_check #(.WHAT("input bank")) u_in ( \
      .clk(clk), .rst_n(RSTB), .en((TOP.u_banks.in_q[g] == 2'd0) && !(NOWIPE)), \
      .addr(TOP.u_banks.iw_q[g]), .zero(TOP.u_banks.l_bank[g].iwe && (TOP.u_banks.l_bank[g].iwd_sec == '0)), \
      .used((LDFIRST) && (TOP.u_banks.ld_q == 1'(g))), \
      .owe(TOP.u_banks.l_bank[g].resp), .o_wipes(P``_w[1 + g]), .o_owed(P``_o[1 + g])); \
    ss_mlkem_wipe_check #(.WHAT("output bank")) u_out ( \
      .clk(clk), .rst_n(RSTB), .en((TOP.u_banks.out_q[g] == 2'd0) && !(NOWIPE)), \
      .addr(TOP.u_banks.ow_q[g]), .zero(TOP.u_banks.l_bank[g].owe && (TOP.u_banks.l_bank[g].owd_sec == '0)), \
      .used(TOP.u_eng.u_seq.o_job_begin && (TOP.u_banks.ex_q == 1'(g))), \
      .owe(TOP.u_banks.l_bank[g].sent), .o_wipes(P``_w[3 + g]), .o_owed(P``_o[3 + g])); \
  end \
  ss_mlkem_role_check P``_rc ( \
    .clk(clk), .rst_n(TOP.rst_e_n_q && !(NOROLE)), .start(TOP.u_eng.start), .busy(TOP.u_eng.busy), \
    .own(TOP.u_eng.u_pf.own_q), \
    .pwe({1'b0, TOP.u_eng.cd_pwe, TOP.u_eng.hi_pwe, TOP.u_eng.el_we, TOP.u_eng.bm_we, \
          TOP.u_eng.nt_xwe || TOP.u_eng.nt_ywe}), \
    .r_ib(TOP.u_eng.u_words.r_ib), .r_ob(TOP.u_eng.u_words.r_ob), .r_sd(TOP.u_eng.u_words.r_sd), \
    .w_ob(TOP.u_eng.u_words.w_ob), .w_sd(TOP.u_eng.u_words.w_sd), .wipe(TOP.u_eng.u_seq.o_wipe_en), \
    .o_writes(P``_writes), .o_overlap(P``_overlap));

`endif
