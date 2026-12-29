// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_poly_elem_tb: SsPolyElem over whole polynomials in SsPolyRam banks (design 1629, plan 3.A
// Task 10). The bench loads banks F and G through their write ports, the DUT reads F and G and
// writes H, and the bench reads H through its read port: no hierarchical access. +test=
//   add, sub     corners (0, q-1, carries, borrows) and 100 random pairs
//   compress     d = 1, 4, 10: every x in [0, q), against the golden Compress_d
//   decompress   d = 1, 4, 10: every y in [0, 2^d), against the golden Decompress_d
// Every op: the result, every coefficient in range, latency = ELEM_CYCLES, exactly 128 writes.
//   trace        every ADD, SUB, COMPRESS and DECOMPRESS of +chains=<n> traced ML-KEM chains (plan ss 3.C)
`include "ss_tb_defs.svh"

module ss_poly_elem_tb #(
  parameter int unsigned XLAT = 0   // extra read registers between the banks and the DUT (plan 5.B Task 18)
);
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;
  import ss_poly_tb_pkg::*;
  import ssPolyPkg::*;

  localparam int unsigned CYCLES = 135 + XLAT;   // ssPolyPkg::ELEM_CYCLES, written out; +1 per extra read register

  logic        clk = 1'b0;
  logic        rst_n = 1'b0;
  logic        start = 1'b0;
  elem_op_e    op = ELEM_ADD;
  logic        busy, done;
  logic        ld_en = 1'b0;       // the bench loads F and G
  logic [6:0]  ld_addr = '0;
  logic [23:0] ld_f = '0;
  logic [23:0] ld_g = '0;
  logic [6:0]  rd_addr;            // the DUT reads F and G
  logic [23:0] f_rd, g_rd;
  logic        h_en;               // the DUT writes H
  logic [6:0]  h_addr;
  logic [23:0] h_data;
  logic [6:0]  h_rd_addr = '0;     // the bench reads H
  logic [23:0] h_rd;
  logic [23:0] f_in, g_in;         // read data as the DUT sees it: XLAT registers later
  string       test;
  int unsigned n_ops = 0;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(1_000_000)) u_wd (.i_clk(clk));

  SsPolyRam u_f (.i_clk(clk), .i_wr_en(ld_en), .i_wr_addr(ld_addr), .i_wr_data_sec(ld_f),
                 .i_rd_addr(rd_addr), .o_rd_data_sec(f_rd));
  SsPolyRam u_g (.i_clk(clk), .i_wr_en(ld_en), .i_wr_addr(ld_addr), .i_wr_data_sec(ld_g),
                 .i_rd_addr(rd_addr), .o_rd_data_sec(g_rd));
  SsPolyRam u_h (.i_clk(clk), .i_wr_en(h_en), .i_wr_addr(h_addr), .i_wr_data_sec(h_data),
                 .i_rd_addr(h_rd_addr), .o_rd_data_sec(h_rd));
  generate
    if (XLAT == 0) begin: l_direct
      assign {f_in, g_in} = {f_rd, g_rd};
    end else begin: l_xlat
      SsPolyDelay #(.W(48), .N(XLAT)) u_xlat (.i_clk(clk), .i_d_sec({f_rd, g_rd}), .o_q_sec({f_in, g_in}));
    end
  endgenerate

  SsPolyElem #(.RD_LAT(RD_LAT + XLAT)) u_dut (.i_clk(clk), .i_rst_n(rst_n), .i_start(start), .i_op(op), .o_busy(busy),
                    .o_done(done), .o_rd_addr(rd_addr), .i_f_data_sec(f_in), .i_g_data_sec(g_in),
                    .o_wr_en(h_en), .o_wr_addr(h_addr), .o_wr_data_sec(h_data));

  // The control contract: never start a busy unit (design 1629 "Control interface").
  a_no_start_busy: assert property (@(posedge clk) disable iff (!rst_n) !(start && busy))
    else $error("i_start raised while the unit is busy");

  task automatic load(input poly_t f, input poly_t g);
    for (int unsigned i = 0; i < 128; i++) begin
      ld_en   = 1'b1;
      ld_addr = i[6:0];
      ld_f    = f[24*i +: 24];
      ld_g    = g[24*i +: 24];
      @(negedge clk);
    end
    ld_en = 1'b0;
  endtask

  // Raises i_start for one cycle and counts cycles until o_done, and the writes on the way.
  task automatic run(input elem_op_e o, output int unsigned cycles, output int unsigned writes);
    op     = o;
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

  task automatic one(input string what, input elem_op_e o, input poly_t f, input poly_t g,
                     input poly_t exp, input int unsigned bound);
    poly_t       h;
    int unsigned cycles, writes;
    load(f, g);
    run(o, cycles, writes);
    read_h(h);
    n_ops++;
    check_poly(what, h, maybe_corrupt(n_ops, exp));
    check_below(what, h, bound);
    check_latency(what, cycles, CYCLES);
    `SS_CHECK_EQ(writes, 128, $sformatf("%s: words written", what))
  endtask

  function automatic elem_op_e comp_op(int unsigned d);
    case (d)
      1:       return ELEM_COMP1;
      4:       return ELEM_COMP4;
      default: return ELEM_COMP10;
    endcase
  endfunction

  function automatic elem_op_e decomp_op(int unsigned d);
    case (d)
      1:       return ELEM_DECOMP1;
      4:       return ELEM_DECOMP4;
      default: return ELEM_DECOMP10;
    endcase
  endfunction

  task automatic t_addsub(input bit is_add);
    poly_t fs [$];
    poly_t gs [$];
    poly_t e;
    fs.push_back(const_poly(0));        gs.push_back(const_poly(0));
    fs.push_back(const_poly(Q_TB - 1)); gs.push_back(const_poly(Q_TB - 1));
    fs.push_back(const_poly(Q_TB - 1)); gs.push_back(const_poly(1));
    fs.push_back(const_poly(0));        gs.push_back(const_poly(Q_TB - 1));
    fs.push_back(const_poly(1));        gs.push_back(const_poly(Q_TB - 1));
    for (int unsigned n = 0; n < 100; n++) begin
      fs.push_back(rand_poly());
      gs.push_back(rand_poly());
    end
    foreach (fs[k]) begin
      e = '0;
      for (int unsigned i = 0; i < 256; i++)
        e = set_coef(e, i, is_add ? (coef(fs[k], i) + coef(gs[k], i)) % Q_TB
                                  : (coef(fs[k], i) + Q_TB - coef(gs[k], i)) % Q_TB);
      one($sformatf("%s, case %0d", is_add ? "add" : "sub", k), is_add ? ELEM_ADD : ELEM_SUB,
          fs[k], gs[k], e, Q_TB);
    end
  endtask

  task automatic t_compress();
    int unsigned ds [3] = '{1, 4, 10};
    poly_t       f, e;
    foreach (ds[j])
      for (int unsigned k = 0; k < 14; k++) begin   // 14 polynomials hold x = 0 .. 3583, mod q: all of [0, q)
        f = '0;
        e = '0;
        for (int unsigned i = 0; i < 256; i++) begin
          f = set_coef(f, i, (256 * k + i) % Q_TB);
          e = set_coef(e, i, ss_golden_compress(coef(f, i), ds[j]));
        end
        one($sformatf("compress d=%0d, x from %0d", ds[j], 256 * k), comp_op(ds[j]), f, rand_poly(), e,
            1 << ds[j]);
      end
  endtask

  task automatic t_decompress();
    int unsigned ds [3] = '{1, 4, 10};
    poly_t       f, e;
    foreach (ds[j])
      for (int unsigned k = 0; k < ((1 << ds[j]) + 255) / 256; k++) begin
        f = '0;
        e = '0;
        for (int unsigned i = 0; i < 256; i++) begin
          f = set_coef(f, i, (256 * k + i) % (1 << ds[j]));
          e = set_coef(e, i, ss_golden_decompress(coef(f, i), ds[j]));
        end
        one($sformatf("decompress d=%0d, y from %0d", ds[j], 256 * k), decomp_op(ds[j]), f, rand_poly(), e,
            Q_TB);
      end
  endtask

  // A traced record's SsPolyElem op.
  function automatic elem_op_e trace_op(int kind, int d);
    case (kind)
      SS_PT_ADD:      return ELEM_ADD;
      SS_PT_SUB:      return ELEM_SUB;
      SS_PT_COMPRESS: return d == 1 ? ELEM_COMP1 : (d == 4 ? ELEM_COMP4 : ELEM_COMP10);
      default:        return d == 1 ? ELEM_DECOMP1 : (d == 4 ? ELEM_DECOMP4 : ELEM_DECOMP10);
    endcase
  endfunction

  task automatic t_trace();
    ptrace_t     ops[$];
    int unsigned chains;
    trace_ops((32'd1 << SS_PT_ADD) | (32'd1 << SS_PT_SUB) | (32'd1 << SS_PT_COMPRESS) | (32'd1 << SS_PT_DECOMPRESS),
              ops, chains);
    `SS_CHECK_EQ(ops.size(), chains * (chain_count(SS_PT_ADD) + chain_count(SS_PT_SUB) + chain_count(SS_PT_COMPRESS)
                                       + chain_count(SS_PT_DECOMPRESS)), "traced elementwise ops replayed")
    foreach (ops[k])
      one(ops[k].origin, trace_op(ops[k].kind, ops[k].d), ops[k].f, ops[k].g, ops[k].out,
          ops[k].kind == SS_PT_COMPRESS ? (32'd1 << ops[k].d) : Q_TB);
  endtask

  initial begin
    if (!$value$plusargs("test=%s", test)) test = "add";
    tb_start("ss_poly_elem_tb", test);
    void'($urandom(tb_seed));
    `SS_CHECK_EQ(ss_golden_selftest(), SS_GOLDEN_MAGIC, "golden model linked")
    `SS_CHECK_EQ(CYCLES, ELEM_CYCLES + XLAT, "the bench's latency is ssPolyPkg::ELEM_CYCLES at the DUT's read latency")
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    case (test)
      "add":        t_addsub(1'b1);
      "sub":        t_addsub(1'b0);
      "compress":   t_compress();
      "decompress": t_decompress();
      "trace":      t_trace();
      default:      tb_fail($sformatf("unknown +test=%s", test));
    endcase
    tb_done();
  end
endmodule
