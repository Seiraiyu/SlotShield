// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_top_tb: whole jobs through SsMlkemTop without UVM, against the golden model (plan 5.B Task
// 11). It is quick to build and doesn't depend on RyuSim's UVM support, which kept the UVM bench from
// running the engine until 2.4.3 and hid the role F fault that sim 28866 found. The UVM KAT runs are
// still the gate. ss_mlkem_role_check watches the polynomial slots' ports.
//   +test=jobs   two rounds, each from a new random key: KEYGEN, ENCAPS, DECAPS, DECAPS with one
//                ciphertext bit flipped. Checked: every output byte, the header, the status and the
//                packet's length. Two rounds, because a unit's idle outputs keep the last job's values.
// tready is low one cycle in four.
`include "ss_tb_defs.svh"

module ss_mlkem_top_tb;
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;

  localparam int unsigned EKB = SS_EK_BYTES;
  localparam int unsigned DKB = SS_DK_BYTES;
  localparam int unsigned CTB = SS_CT_BYTES;
  localparam int unsigned MAXB = 3600;   // the longest packet payload in bits is 8 * MAXB

  logic        clk = 1'b0, rst_n = 1'b0;
  logic        tvalid = 1'b0, tready, tlast = 1'b0;
  logic [63:0] tdata = '0;
  logic        rvalid, rready = 1'b0, rlast;
  logic [63:0] rdata;
  bit [63:0]   rsp[$];
  int unsigned n_rsp = 0;                // answers complete
  bit [31:0]   tag = 32'h7000_0000;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(1_000_000)) u_wd (.i_clk(clk));

  SsMlkemTop u_top (
    .i_clk(clk), .i_rst_n(rst_n), .i_clr(1'b0),
    .i_tvalid(tvalid), .o_tready(tready), .i_tdata_sec(tdata), .i_tlast(tlast),
    .o_tvalid(rvalid), .i_tready(rready), .o_tdata_sec(rdata), .o_tlast(rlast)
  );
  int unsigned role_writes;
  ss_mlkem_role_check u_role (
    .clk(clk), .rst_n(u_top.rst_e_n_q), .kind(u_top.u_eng.uop.kind), .op(u_top.u_eng.uop.op),
    .sel_f(u_top.u_eng.u_pf.i_sel_f), .sel_g(u_top.u_eng.u_pf.i_sel_g), .sel_d(u_top.u_eng.u_pf.i_sel_d),
    .f_ra_a(u_top.u_eng.u_pf.i_f_rd_addr_a), .f_ra_b(u_top.u_eng.u_pf.i_f_rd_addr_b),
    .g_ra_a(u_top.u_eng.u_pf.i_g_rd_addr_a),
    .d_ra_a(u_top.u_eng.u_pf.i_d_rd_addr_a), .d_ra_b(u_top.u_eng.u_pf.i_d_rd_addr_b),
    .f_we(u_top.u_eng.u_pf.i_f_wr_en), .d_we_a(u_top.u_eng.u_pf.i_d_wr_en_a), .d_we_b(u_top.u_eng.u_pf.i_d_wr_en_b),
    .f_wr_a({u_top.u_eng.u_pf.i_f_wr_addr_a, u_top.u_eng.u_pf.i_f_wr_data_a_sec}),
    .f_wr_b({u_top.u_eng.u_pf.i_f_wr_addr_b, u_top.u_eng.u_pf.i_f_wr_data_b_sec}),
    .d_wr_a({u_top.u_eng.u_pf.i_d_wr_addr_a, u_top.u_eng.u_pf.i_d_wr_data_a_sec}),
    .d_wr_b({u_top.u_eng.u_pf.i_d_wr_addr_b, u_top.u_eng.u_pf.i_d_wr_data_b_sec}),
    .o_writes(role_writes)
  );

  always @(negedge clk) rready = ($urandom_range(3) != 0);
  always @(posedge clk) if (rst_n && rvalid && rready) begin
    rsp.push_back(rdata);
    if (rlast) n_rsp = n_rsp + 1;
  end

  // One job: the request's nreq payload bytes in, the answer's nexp bytes out.
  task automatic job(input string what, input bit [7:0] op, input bit [8*MAXB-1:0] req, input int unsigned nreq,
                     input bit [8*MAXB-1:0] exp, input int unsigned nexp);
    int unsigned bad = 0, first = 0, was = n_rsp;
    rsp.delete();
    tag = tag + 1;
    for (int unsigned i = 0; i <= nreq / 8; i++) begin
      tvalid = 1'b1;
      tdata  = (i == 0) ? {tag, op, ssMlkemPkg::VERSION, ssMlkemPkg::REQ_MAGIC} : req[64*(i-1) +: 64];
      tlast  = (i == nreq / 8);
      @(posedge clk);
      while (!tready) @(posedge clk);
      @(negedge clk);
    end
    tvalid = 1'b0;
    tlast  = 1'b0;
    while (n_rsp == was) @(negedge clk);
    `SS_CHECK_EQ(rsp.size(), 2 + nexp / 8, {what, ": words in the answer"});
    `SS_CHECK_EQ(rsp[0], {tag, op, ssMlkemPkg::VERSION, ssMlkemPkg::RSP_MAGIC}, {what, ": header"});
    `SS_CHECK_EQ(rsp[1][7:0], ssMlkemPkg::ST_OK, {what, ": status"});
    for (int unsigned i = 0; i < nexp; i++) begin
      if (rsp[2 + i/8][8*(i%8) +: 8] != exp[8*i +: 8]) begin
        if (bad == 0) first = i;
        bad = bad + 1;
      end
    end
    `SS_CHECK(bad == 0, $sformatf("%s: %0d of %0d output bytes differ from the golden model, first at %0d",
                                  what, bad, nexp, first));
  endtask

  function automatic bit [255:0] rand32();
    bit [255:0] r;
    for (int i = 0; i < 8; i++) r[32*i +: 32] = $urandom;
    return r;
  endfunction

  initial begin
    string            test;
    bit [255:0]       d, z, m, k, kbad;
    bit [8*EKB-1:0]   ek;
    bit [8*DKB-1:0]   dk;
    bit [8*CTB-1:0]   ct;
    if (!$value$plusargs("test=%s", test)) test = "jobs";
    tb_start("ss_mlkem_top_tb", test);
    `SS_CHECK_EQ(ss_golden_selftest(), SS_GOLDEN_MAGIC, "golden model linked");
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    for (int unsigned r = 0; r < 2; r++) begin
      d = rand32(); z = rand32(); m = rand32();
      ss_golden_mlkem768_keygen(d, z, ek, dk);
      ss_golden_mlkem768_encaps(ek, m, ct, k);
      job($sformatf("round %0d keygen", r), 8'd1, (8*MAXB)'({z, d}), 64, (8*MAXB)'({dk, ek}), EKB + DKB);
      job($sformatf("round %0d encaps", r), 8'd2, (8*MAXB)'({m, ek}), EKB + 32, (8*MAXB)'({k, ct}), CTB + 32);
      job($sformatf("round %0d decaps", r), 8'd3, (8*MAXB)'({ct, dk}), DKB + CTB, (8*MAXB)'(k), 32);
      ct[100] = ~ct[100];
      ss_golden_mlkem768_decaps(dk, ct, kbad);
      job($sformatf("round %0d tampered decaps", r), 8'd3, (8*MAXB)'({ct, dk}), DKB + CTB, (8*MAXB)'(kbad), 32);
    end
    `SS_CHECK(role_writes > 32'd10000, "the role checker watched the slot writes");
    tb_done();
  end
endmodule
