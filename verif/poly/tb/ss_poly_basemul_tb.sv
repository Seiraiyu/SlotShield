// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_basemul_tb: SsPolyBasemul over whole polynomials in SsPolyRam banks (design 1629 "The
// units"; plan 3.B Task 7). The bench loads banks F, G and A through their write ports, the DUT
// reads F, G (and A) and writes H, and the bench reads H. +test=
//   mul   h = f o g: corners (all 0, all q-1, q-1 times 1, 1 times q-1) and 300 random pairs,
//         against ss_golden_basemul
//   acc   h = a + f o g: the same operands with a = all 0, all q-1, q-1 and 0, and random; the
//         expectation is the golden product plus a, mod Q_TB
// Every op: the result, every coefficient below q, latency = BM_CYCLES (143), exactly 128 writes.
//   trace      every BASEMUL and BASEMUL_ACC of +chains=<n> traced ML-KEM chains (plan ss 3.C)
`include "ss_tb_defs.svh"

module ss_poly_basemul_tb #(
  parameter int unsigned XLAT = 0   // extra read registers between the banks and the DUT (plan 5.B Task 18)
);
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;
  import ss_poly_tb_pkg::*;
  import ssPolyPkg::*;

  localparam int unsigned CYCLES = 143 + XLAT;   // ssPolyPkg::BM_CYCLES, written out; +1 per extra read register

  logic        clk = 1'b0;
  logic        rst_n = 1'b0;
  logic        start = 1'b0;
  logic        acc = 1'b0;
  logic        busy, done;
  logic        ld_en = 1'b0;
  logic [6:0]  ld_addr = '0;
  logic [23:0] ld_f = '0, ld_g = '0, ld_a = '0;
  logic [6:0]  rd_addr;
  logic [23:0] f_rd, g_rd, a_rd;
  logic        h_en;
  logic [6:0]  h_addr;
  logic [23:0] h_data;
  logic [6:0]  h_rd_addr = '0;
  logic [23:0] h_rd;
  logic [23:0] f_in, g_in, a_in;   // read data as the DUT sees it: XLAT registers later
  string       test;
  int unsigned n_ops = 0;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(1_000_000)) u_wd (.i_clk(clk));

  SsPolyRam u_f (.i_clk(clk), .i_wr_en(ld_en), .i_wr_addr(ld_addr), .i_wr_data_sec(ld_f),
                 .i_rd_addr(rd_addr), .o_rd_data_sec(f_rd));
  SsPolyRam u_g (.i_clk(clk), .i_wr_en(ld_en), .i_wr_addr(ld_addr), .i_wr_data_sec(ld_g),
                 .i_rd_addr(rd_addr), .o_rd_data_sec(g_rd));
  SsPolyRam u_a (.i_clk(clk), .i_wr_en(ld_en), .i_wr_addr(ld_addr), .i_wr_data_sec(ld_a),
                 .i_rd_addr(rd_addr), .o_rd_data_sec(a_rd));
  SsPolyRam u_h (.i_clk(clk), .i_wr_en(h_en), .i_wr_addr(h_addr), .i_wr_data_sec(h_data),
                 .i_rd_addr(h_rd_addr), .o_rd_data_sec(h_rd));
  generate
    if (XLAT == 0) begin: l_direct
      assign {f_in, g_in, a_in} = {f_rd, g_rd, a_rd};
    end else begin: l_xlat
      SsPolyDelay #(.W(72), .N(XLAT)) u_xlat (.i_clk(clk), .i_d_sec({f_rd, g_rd, a_rd}), .o_q_sec({f_in, g_in, a_in}));
    end
  endgenerate

  SsPolyBasemul #(.RD_LAT(RD_LAT + XLAT)) u_dut (.i_clk(clk), .i_rst_n(rst_n), .i_start(start), .i_acc(acc), .o_busy(busy),
                       .o_done(done), .o_rd_addr(rd_addr), .i_f_data_sec(f_in), .i_g_data_sec(g_in),
                       .i_a_data_sec(a_in), .o_wr_en(h_en), .o_wr_addr(h_addr), .o_wr_data_sec(h_data));

  a_no_start_busy: assert property (@(posedge clk) disable iff (!rst_n) !(start && busy))
    else $error("i_start raised while the unit is busy");

  task automatic load(input poly_t f, input poly_t g, input poly_t a);
    for (int unsigned i = 0; i < 128; i++) begin
      ld_en   = 1'b1;
      ld_addr = i[6:0];
      ld_f    = f[24*i +: 24];
      ld_g    = g[24*i +: 24];
      ld_a    = a[24*i +: 24];
      @(negedge clk);
    end
    ld_en = 1'b0;
  endtask

  task automatic run(input bit with_acc, output int unsigned cycles, output int unsigned writes);
    acc    = with_acc;
    start  = 1'b1;
    cycles = 0;
    writes = 0;
    do begin
      @(negedge clk);
      start = 1'b0;
      cycles++;
      if (h_en) writes++;
    end while (!done && cycles < 1000);
  endtask

  task automatic read_h(output poly_t h);
    h = '0;
    for (int unsigned i = 0; i < 128; i++) begin
      h_rd_addr = i[6:0];
      repeat (RD_LAT) @(negedge clk);
      h[24*i +: 24] = h_rd;
    end
  endtask

  task automatic one(input string what, input bit with_acc, input poly_t f, input poly_t g, input poly_t a);
    poly_t       h, e;
    int unsigned cycles, writes;
    ss_golden_basemul(f, g, e);
    if (with_acc)
      for (int unsigned i = 0; i < 256; i++) e = set_coef(e, i, (coef(e, i) + coef(a, i)) % Q_TB);
    load(f, g, a);
    run(with_acc, cycles, writes);
    read_h(h);
    n_ops++;
    check_poly(what, h, maybe_corrupt(n_ops, e));
    check_below(what, h, Q_TB);
    check_latency(what, cycles, CYCLES);
    `SS_CHECK_EQ(writes, 128, $sformatf("%s: words written", what))
  endtask

  task automatic t_basemul(input bit with_acc);
    poly_t fs [$];
    poly_t gs [$];
    poly_t as [$];
    fs.push_back(const_poly(0));        gs.push_back(const_poly(0));        as.push_back(const_poly(0));
    fs.push_back(const_poly(Q_TB - 1)); gs.push_back(const_poly(Q_TB - 1)); as.push_back(const_poly(Q_TB - 1));
    fs.push_back(const_poly(Q_TB - 1)); gs.push_back(const_poly(1));        as.push_back(const_poly(Q_TB - 1));
    fs.push_back(const_poly(1));        gs.push_back(const_poly(Q_TB - 1)); as.push_back(const_poly(0));
    for (int unsigned n = 0; n < 300; n++) begin
      fs.push_back(rand_poly());
      gs.push_back(rand_poly());
      as.push_back(rand_poly());
    end
    foreach (fs[k])
      one($sformatf("%s, case %0d", with_acc ? "acc" : "mul", k), with_acc, fs[k], gs[k], as[k]);
  endtask

  // Every traced multiply, plain and accumulating; one() checks against a fresh golden call,
  // which golden-poly-trace proves equals the traced output.
  task automatic t_trace();
    ptrace_t     ops[$];
    int unsigned chains;
    trace_ops((32'd1 << SS_PT_BASEMUL) | (32'd1 << SS_PT_BASEMUL_ACC), ops, chains);
    `SS_CHECK_EQ(ops.size(), chains * (chain_count(SS_PT_BASEMUL) + chain_count(SS_PT_BASEMUL_ACC)),
                 "traced multiplies replayed")
    foreach (ops[k]) one(ops[k].origin, ops[k].kind == SS_PT_BASEMUL_ACC, ops[k].f, ops[k].g, ops[k].a);
  endtask

  initial begin
    if (!$value$plusargs("test=%s", test)) test = "mul";
    tb_start("ss_poly_basemul_tb", test);
    void'($urandom(tb_seed));
    `SS_CHECK_EQ(ss_golden_selftest(), SS_GOLDEN_MAGIC, "golden model linked")
    `SS_CHECK_EQ(CYCLES, BM_CYCLES + XLAT, "the bench's latency is ssPolyPkg::BM_CYCLES at the DUT's read latency")
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    case (test)
      "mul":   t_basemul(1'b0);
      "acc":   t_basemul(1'b1);
      "trace": t_trace();
      default: tb_fail($sformatf("unknown +test=%s", test));
    endcase
    tb_done();
  end
endmodule
