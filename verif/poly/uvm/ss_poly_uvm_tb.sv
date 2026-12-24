// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_uvm_tb: the UVM poly KAT env on the five ss 3 polynomial units (design 1629, "UVM
// KAT-green"; plan ss 3.C Task 13). Each unit sits behind its own ss_poly_unit_if, wired to its
// banks as in its plain bench (verif/poly/tb/): the env drives all five, and the test chooses which
// get jobs (+poly_kinds=). Pick the test with +UVM_TESTNAME= (ss_poly_kat_pkg). Ends through
// ss_tb_pkg::tb_done(), the same result contract as every bench.
`include "uvm_macros.svh"

module ss_poly_uvm_tb;
  import uvm_pkg::*;
  import ssPolyPkg::*;
  import ss_poly_kat_pkg::*;

  logic clk   = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  ss_poly_unit_if ntt_if (.clk(clk), .rst_n(rst_n));
  ss_poly_unit_if bm_if  (.clk(clk), .rst_n(rst_n));
  ss_poly_unit_if el_if  (.clk(clk), .rst_n(rst_n));
  ss_poly_unit_if cbd_if (.clk(clk), .rst_n(rst_n));
  ss_poly_unit_if snt_if (.clk(clk), .rst_n(rst_n));

  // A hard stop past the UVM phase timeout (ss_poly_kat_pkg::SS_POLY_TIMEOUT, 10M cycles).
  ss_tb_watchdog #(.MAX_CYCLES(12_000_000)) u_wd (.i_clk(clk));

  // ---- NTT: SsNttCore with banks X (source; loaded through port a) and Y (result) ----
  // Port a is the bench's while the core is idle and the core's while it is busy; port b is the core's.
  logic [6:0]  n_rd_a, n_rd_b, n_wr_a, n_wr_b, n_pa_rd, n_pa_wr;
  logic [23:0] n_xq_a, n_xq_b, n_yq_a, n_yq_b, n_wd_a, n_wd_b, n_x_pa_wd;
  always_comb begin
    n_pa_rd   = ntt_if.busy ? n_rd_a : ntt_if.rb_addr;
    n_pa_wr   = ntt_if.ld_en ? ntt_if.ld_addr : n_wr_a;
    n_x_pa_wd = ntt_if.ld_en ? ntt_if.ld_f : n_wd_a;
  end
  SsPolyBank2 u_nx (.i_clk(clk), .i_rd_addr_a(n_pa_rd), .i_rd_addr_b(n_rd_b), .o_rd_data_a_sec(n_xq_a),
                    .o_rd_data_b_sec(n_xq_b), .i_wr_en_a(ntt_if.wr_src || ntt_if.ld_en), .i_wr_addr_a(n_pa_wr),
                    .i_wr_data_a_sec(n_x_pa_wd), .i_wr_en_b(ntt_if.wr_src), .i_wr_addr_b(n_wr_b),
                    .i_wr_data_b_sec(n_wd_b));
  SsPolyBank2 u_ny (.i_clk(clk), .i_rd_addr_a(n_pa_rd), .i_rd_addr_b(n_rd_b), .o_rd_data_a_sec(n_yq_a),
                    .o_rd_data_b_sec(n_yq_b), .i_wr_en_a(ntt_if.wr_res), .i_wr_addr_a(n_wr_a),
                    .i_wr_data_a_sec(n_wd_a), .i_wr_en_b(ntt_if.wr_res), .i_wr_addr_b(n_wr_b),
                    .i_wr_data_b_sec(n_wd_b));
  SsNttCore u_ntt (.i_clk(clk), .i_rst_n(rst_n), .i_start(ntt_if.start), .i_inv(ntt_if.op[0]), .i_src(1'b0),
                   .o_busy(ntt_if.busy), .o_done(ntt_if.done), .o_rd_addr_a(n_rd_a), .o_rd_addr_b(n_rd_b),
                   .i_x_rd_data_a_sec(n_xq_a), .i_x_rd_data_b_sec(n_xq_b),
                   .i_y_rd_data_a_sec(n_yq_a), .i_y_rd_data_b_sec(n_yq_b),
                   .o_x_wr_en(ntt_if.wr_src), .o_y_wr_en(ntt_if.wr_res), .o_wr_addr_a(n_wr_a),
                   .o_wr_addr_b(n_wr_b), .o_wr_data_a_sec(n_wd_a), .o_wr_data_b_sec(n_wd_b));
  assign ntt_if.rb_data   = n_yq_a;
  assign ntt_if.xof_ready = 1'b0;

  // ---- Basemul: SsPolyBasemul, banks F, G, A in, H out ----
  logic [6:0]  b_rd, b_wa;
  logic [23:0] b_f, b_g, b_a, b_wd;
  SsPolyRam u_bf (.i_clk(clk), .i_wr_en(bm_if.ld_en), .i_wr_addr(bm_if.ld_addr), .i_wr_data_sec(bm_if.ld_f),
                  .i_rd_addr(b_rd), .o_rd_data_sec(b_f));
  SsPolyRam u_bg (.i_clk(clk), .i_wr_en(bm_if.ld_en), .i_wr_addr(bm_if.ld_addr), .i_wr_data_sec(bm_if.ld_g),
                  .i_rd_addr(b_rd), .o_rd_data_sec(b_g));
  SsPolyRam u_ba (.i_clk(clk), .i_wr_en(bm_if.ld_en), .i_wr_addr(bm_if.ld_addr), .i_wr_data_sec(bm_if.ld_a),
                  .i_rd_addr(b_rd), .o_rd_data_sec(b_a));
  SsPolyRam u_bh (.i_clk(clk), .i_wr_en(bm_if.wr_res), .i_wr_addr(b_wa), .i_wr_data_sec(b_wd),
                  .i_rd_addr(bm_if.rb_addr), .o_rd_data_sec(bm_if.rb_data));
  SsPolyBasemul u_bm (.i_clk(clk), .i_rst_n(rst_n), .i_start(bm_if.start), .i_acc(bm_if.op[0]),
                      .o_busy(bm_if.busy), .o_done(bm_if.done), .o_rd_addr(b_rd), .i_f_data_sec(b_f),
                      .i_g_data_sec(b_g), .i_a_data_sec(b_a), .o_wr_en(bm_if.wr_res), .o_wr_addr(b_wa),
                      .o_wr_data_sec(b_wd));
  assign bm_if.wr_src    = 1'b0;
  assign bm_if.xof_ready = 1'b0;

  // ---- Elementwise: SsPolyElem, banks F, G in, H out ----
  logic [6:0]  e_rd, e_wa;
  logic [23:0] e_f, e_g, e_wd;
  SsPolyRam u_ef (.i_clk(clk), .i_wr_en(el_if.ld_en), .i_wr_addr(el_if.ld_addr), .i_wr_data_sec(el_if.ld_f),
                  .i_rd_addr(e_rd), .o_rd_data_sec(e_f));
  SsPolyRam u_eg (.i_clk(clk), .i_wr_en(el_if.ld_en), .i_wr_addr(el_if.ld_addr), .i_wr_data_sec(el_if.ld_g),
                  .i_rd_addr(e_rd), .o_rd_data_sec(e_g));
  SsPolyRam u_eh (.i_clk(clk), .i_wr_en(el_if.wr_res), .i_wr_addr(e_wa), .i_wr_data_sec(e_wd),
                  .i_rd_addr(el_if.rb_addr), .o_rd_data_sec(el_if.rb_data));
  SsPolyElem u_el (.i_clk(clk), .i_rst_n(rst_n), .i_start(el_if.start), .i_op(elem_op_e'(el_if.op[2:0])),
                   .o_busy(el_if.busy), .o_done(el_if.done), .o_rd_addr(e_rd), .i_f_data_sec(e_f),
                   .i_g_data_sec(e_g), .o_wr_en(el_if.wr_res), .o_wr_addr(e_wa), .o_wr_data_sec(e_wd));
  assign el_if.wr_src    = 1'b0;
  assign el_if.xof_ready = 1'b0;

  // ---- CBD: SsPolyCbd, the PRF stream in, H out ----
  logic [6:0]  c_wa;
  logic [23:0] c_wd;
  SsPolyRam u_ch (.i_clk(clk), .i_wr_en(cbd_if.wr_res), .i_wr_addr(c_wa), .i_wr_data_sec(c_wd),
                  .i_rd_addr(cbd_if.rb_addr), .o_rd_data_sec(cbd_if.rb_data));
  SsPolyCbd u_cbd (.i_clk(clk), .i_rst_n(rst_n), .i_start(cbd_if.start), .o_busy(cbd_if.busy),
                   .o_done(cbd_if.done), .i_xof_valid(cbd_if.xof_valid), .i_xof_data_sec(cbd_if.xof_data),
                   .o_xof_ready(cbd_if.xof_ready), .o_wr_en(cbd_if.wr_res), .o_wr_addr(c_wa),
                   .o_wr_data_sec(c_wd));
  assign cbd_if.wr_src = 1'b0;

  // ---- SampleNTT: SsPolySampleNtt, the SHAKE128 stream in, H out ----
  logic [6:0]  s_wa;
  logic [23:0] s_wd;
  SsPolyRam u_sh (.i_clk(clk), .i_wr_en(snt_if.wr_res), .i_wr_addr(s_wa), .i_wr_data_sec(s_wd),
                  .i_rd_addr(snt_if.rb_addr), .o_rd_data_sec(snt_if.rb_data));
  SsPolySampleNtt u_snt (.i_clk(clk), .i_rst_n(rst_n), .i_start(snt_if.start), .o_busy(snt_if.busy),
                         .o_done(snt_if.done), .i_xof_valid(snt_if.xof_valid), .i_xof_data(snt_if.xof_data),
                         .o_xof_ready(snt_if.xof_ready), .o_wr_en(snt_if.wr_res), .o_wr_addr(s_wa),
                         .o_wr_data(s_wd));
  assign snt_if.wr_src = 1'b0;

  initial begin
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
  end

  initial begin
    string test;
    if (!$value$plusargs("UVM_TESTNAME=%s", test)) test = "none";
    ss_tb_pkg::tb_start("ss_poly_uvm_tb", test);
    uvm_config_db#(virtual ss_poly_unit_if)::set(null, "uvm_test_top.env.*", "ntt_vif", ntt_if);
    uvm_config_db#(virtual ss_poly_unit_if)::set(null, "uvm_test_top.env.*", "basemul_vif", bm_if);
    uvm_config_db#(virtual ss_poly_unit_if)::set(null, "uvm_test_top.env.*", "elem_vif", el_if);
    uvm_config_db#(virtual ss_poly_unit_if)::set(null, "uvm_test_top.env.*", "cbd_vif", cbd_if);
    uvm_config_db#(virtual ss_poly_unit_if)::set(null, "uvm_test_top.env.*", "sample_ntt_vif", snt_if);
    uvm_root::get().set_finish_on_completion(0);
    run_test();
    ss_tb_pkg::tb_done();
  end
endmodule
