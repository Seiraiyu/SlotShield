// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_ntt_tb: SsNttCore with two SsPolyBank2 banks, X and Y (design 1629 "Ping-pong banks";
// plan 3.B Task 5). The bench loads a bank through its port a while the core is idle, the core
// transforms, and the bench reads the result bank through port a: no hierarchical access. +test=
//   ntt        NTT from X: all 0, all q-1, the 256 unit impulses, 1000 random; golden NTT, in Y
//   intt       INTT from X: the same inputs; golden NTT^-1, in Y
//   roundtrip  200 random f: NTT from X into Y, then INTT from Y into X; X = f (no golden model)
// +first=, +count= run cases [first, first + count) of ntt's or intt's 1258, so a job can be split
// into shards (plan 3.B decision 12); every shard builds the same list. count = 0 (default) runs to the end.
// Every transform: the result, every coefficient below q, latency = NTT_CYCLES (512), 192 cycles
// writing the source bank and 256 writing the other; on every cycle, the parity contract.
//   trace_ntt  every NTT of +chains=<n> traced ML-KEM chains (ss_poly_tb_pkg::trace_ops; plan ss 3.C)
//   trace_intt every INTT of the same chains
`include "ss_tb_defs.svh"

module ss_poly_ntt_tb #(
  parameter int unsigned XLAT = 0   // extra read registers between the banks and the DUT (plan 5.B Task 18)
);
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;
  import ss_poly_tb_pkg::*;
  import ssPolyPkg::*;

  localparam int unsigned CYCLES = 512 + 7 * XLAT;   // ssPolyPkg::NTT_CYCLES, written out; +7 per extra read register

  logic        clk = 1'b0;
  logic        rst_n = 1'b0;
  logic        start = 1'b0;
  logic        inv = 1'b0;
  logic        src = 1'b0;
  logic        busy, done;
  logic [6:0]  rd_a, rd_b, wr_a, wr_b;     // the core's addresses (both banks)
  logic [23:0] xq_a, xq_b, yq_a, yq_b;     // read data
  logic [23:0] wd_a, wd_b;                 // the core's write data (both banks)
  logic        x_we, y_we;                 // the core's write enables
  logic        ld_x = 1'b0, ld_y = 1'b0;   // the bench writes X or Y through port a (core idle)
  logic [6:0]  tb_addr = '0;               // the bench's port-a address, read or write
  logic [23:0] tb_data = '0;
  logic [6:0]  pa_rd, pa_wr;               // what port a of each bank sees
  logic [23:0] x_pa_wd, y_pa_wd;
  logic [23:0] cx_a, cx_b, cy_a, cy_b;     // read data as the core sees it: XLAT registers later
  string       test;
  int unsigned first, count;      // the shard: cases [first, first + count), count 0 = to the end
  int unsigned n_ops = 0;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(2_000_000)) u_wd (.i_clk(clk));

  // Port a is the bench's while the core is idle and the core's while it is busy. Port b is the core's.
  always_comb begin
    pa_rd   = busy ? rd_a : tb_addr;
    pa_wr   = (ld_x || ld_y) ? tb_addr : wr_a;
    x_pa_wd = ld_x ? tb_data : wd_a;
    y_pa_wd = ld_y ? tb_data : wd_a;
  end

  SsPolyBank2 u_x (.i_clk(clk), .i_rd_addr_a(pa_rd), .i_rd_addr_b(rd_b), .o_rd_data_a_sec(xq_a),
                   .o_rd_data_b_sec(xq_b), .i_wr_en_a(x_we || ld_x), .i_wr_addr_a(pa_wr),
                   .i_wr_data_a_sec(x_pa_wd), .i_wr_en_b(x_we), .i_wr_addr_b(wr_b), .i_wr_data_b_sec(wd_b));
  SsPolyBank2 u_y (.i_clk(clk), .i_rd_addr_a(pa_rd), .i_rd_addr_b(rd_b), .o_rd_data_a_sec(yq_a),
                   .o_rd_data_b_sec(yq_b), .i_wr_en_a(y_we || ld_y), .i_wr_addr_a(pa_wr),
                   .i_wr_data_a_sec(y_pa_wd), .i_wr_en_b(y_we), .i_wr_addr_b(wr_b), .i_wr_data_b_sec(wd_b));
  generate
    if (XLAT == 0) begin: l_direct
      assign {cx_a, cx_b, cy_a, cy_b} = {xq_a, xq_b, yq_a, yq_b};
    end else begin: l_xlat
      SsPolyDelay #(.W(96), .N(XLAT)) u_xlat (.i_clk(clk), .i_d_sec({xq_a, xq_b, yq_a, yq_b}),
                                              .o_q_sec({cx_a, cx_b, cy_a, cy_b}));
    end
  endgenerate

  SsNttCore #(.RD_LAT(RD_LAT + XLAT)) u_dut (.i_clk(clk), .i_rst_n(rst_n), .i_start(start), .i_inv(inv), .i_src(src),
                   .o_busy(busy), .o_done(done), .o_rd_addr_a(rd_a), .o_rd_addr_b(rd_b),
                   .i_x_rd_data_a_sec(cx_a), .i_x_rd_data_b_sec(cx_b),
                   .i_y_rd_data_a_sec(cy_a), .i_y_rd_data_b_sec(cy_b),
                   .o_x_wr_en(x_we), .o_y_wr_en(y_we), .o_wr_addr_a(wr_a), .o_wr_addr_b(wr_b),
                   .o_wr_data_a_sec(wd_a), .o_wr_data_b_sec(wd_b));

  a_no_start_busy: assert property (@(posedge clk) disable iff (!rst_n) !(start && busy))
    else $error("i_start raised while the unit is busy");
  // SsPolyBank2's contract (plan 3.B decision 1): two ports in one cycle address different halves.
  a_rd_parity: assert property (@(posedge clk) disable iff (!rst_n) busy |-> (^rd_a != ^rd_b))
    else $error("the core read both ports of one half-bank");
  a_wr_parity: assert property (@(posedge clk) disable iff (!rst_n) (x_we || y_we) |-> (^wr_a != ^wr_b))
    else $error("the core wrote both ports of one half-bank");
  a_one_bank: assert property (@(posedge clk) disable iff (!rst_n) !(x_we && y_we))
    else $error("the core wrote both banks in one cycle");
  a_idle_quiet: assert property (@(posedge clk) disable iff (!rst_n) !busy |-> !(x_we || y_we))
    else $error("the core wrote a bank while idle");

  task automatic load(input bit to_y, input poly_t f);
    for (int unsigned i = 0; i < 128; i++) begin
      ld_x    = !to_y;
      ld_y    = to_y;
      tb_addr = i[6:0];
      tb_data = f[24*i +: 24];
      @(negedge clk);
    end
    ld_x = 1'b0;
    ld_y = 1'b0;
  endtask

  task automatic read(input bit from_y, output poly_t h);
    h = '0;
    for (int unsigned i = 0; i < 128; i++) begin
      tb_addr = i[6:0];
      repeat (RD_LAT) @(negedge clk);
      h[24*i +: 24] = from_y ? yq_a : xq_a;
    end
  endtask

  // One transform: raises i_start for one cycle, counts cycles to o_done and the write cycles to
  // the source bank (s) and to the other.
  task automatic run(input bit i, input bit s, output int unsigned cycles, output int unsigned src_w,
                     output int unsigned dst_w);
    inv    = i;
    src    = s;
    start  = 1'b1;
    cycles = 0;
    src_w  = 0;
    dst_w  = 0;
    do begin
      @(negedge clk);
      start = 1'b0;
      cycles++;
      if (s ? y_we : x_we) src_w++;
      if (s ? x_we : y_we) dst_w++;
    end while (!done && cycles < 2000);
  endtask

  task automatic check_run(input string what, input int unsigned cycles, input int unsigned src_w,
                           input int unsigned dst_w);
    check_latency(what, cycles, CYCLES);
    `SS_CHECK_EQ(src_w, 192, $sformatf("%s: write cycles to the source bank (layers 1, 3, 5)", what))
    `SS_CHECK_EQ(dst_w, 256, $sformatf("%s: write cycles to the other bank (layers 0, 2, 4, 6)", what))
  endtask

  task automatic one(input string what, input bit i, input poly_t f, input poly_t exp);
    poly_t       h;
    int unsigned cycles, src_w, dst_w;
    load(1'b0, f);
    run(i, 1'b0, cycles, src_w, dst_w);
    read(1'b1, h);
    n_ops++;
    check_poly(what, h, maybe_corrupt(n_ops, exp));
    check_below(what, h, Q_TB);
    check_run(what, cycles, src_w, dst_w);
  endtask

  task automatic t_transform(input bit i);
    poly_t fs [$];
    poly_t e;
    fs.push_back(const_poly(0));
    fs.push_back(const_poly(Q_TB - 1));
    for (int unsigned k = 0; k < 256; k++) fs.push_back(set_coef(const_poly(0), k, 1));
    for (int unsigned k = 0; k < 1000; k++) fs.push_back(rand_poly());
    if (first >= fs.size()) tb_fail($sformatf("+first=%0d: only %0d cases", first, fs.size()));
    foreach (fs[k]) begin
      if (k < first || (count != 0 && k >= first + count)) continue;
      if (i) ss_golden_ntt_inv(fs[k], e);
      else ss_golden_ntt(fs[k], e);
      one($sformatf("%s, case %0d", i ? "intt" : "ntt", k), i, fs[k], e);
    end
  endtask

  task automatic t_roundtrip();
    poly_t       f, h;
    int unsigned c1, s1, d1, c2, s2, d2;
    for (int unsigned k = 0; k < 200; k++) begin
      string what = $sformatf("roundtrip %0d", k);
      f = rand_poly();
      load(1'b0, f);
      run(1'b0, 1'b0, c1, s1, d1);   // NTT, X -> Y
      run(1'b1, 1'b1, c2, s2, d2);   // INTT, Y -> X
      read(1'b0, h);
      check_poly({what, ": INTT(NTT(f)) = f, in X"}, h, f);
      check_run({what, ", NTT from X"}, c1, s1, d1);
      check_run({what, ", INTT from Y"}, c2, s2, d2);
    end
  endtask

  // Every traced NTT (inv = 0) or INTT (inv = 1), against the trace's golden output.
  task automatic t_trace(input bit inv);
    ptrace_t     ops[$];
    int unsigned chains;
    int          kind = inv ? SS_PT_INTT : SS_PT_NTT;
    trace_ops(32'd1 << kind, ops, chains);
    `SS_CHECK_EQ(ops.size(), chains * chain_count(kind), "traced transforms replayed")
    foreach (ops[k]) one(ops[k].origin, inv, ops[k].f, ops[k].out);
  endtask

  initial begin
    if (!$value$plusargs("test=%s", test)) test = "ntt";
    if (!$value$plusargs("first=%d", first)) first = 0;
    if (!$value$plusargs("count=%d", count)) count = 0;
    tb_start("ss_poly_ntt_tb", test);
    void'($urandom(tb_seed));
    `SS_CHECK_EQ(ss_golden_selftest(), SS_GOLDEN_MAGIC, "golden model linked")
    `SS_CHECK_EQ(CYCLES, NTT_CYCLES + 7 * XLAT, "the bench's latency is ssPolyPkg::NTT_CYCLES at the core's read latency")
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    case (test)
      "ntt":       t_transform(1'b0);
      "intt":      t_transform(1'b1);
      "roundtrip": t_roundtrip();
      "trace_ntt":  t_trace(1'b0);
      "trace_intt": t_trace(1'b1);
      default:     tb_fail($sformatf("unknown +test=%s", test));
    endcase
    tb_done();
  end
endmodule
