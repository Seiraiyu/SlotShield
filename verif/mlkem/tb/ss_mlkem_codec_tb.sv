// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_codec_tb: SsMlkemCodec against the golden ByteEncode_d and ByteDecode_d (FIPS 203
// Algorithms 5, 6; design 1738, "Unit benches"; plan 5.B Task 5), with an SsPolyRam on the poly side
// and an SsMlkemBuf on the word side, which the bench fills and reads back while the unit is idle.
// The codec reads the poly through two registers, as behind SsMlkemPolyFile's address and data
// registers (plan 5.B Task 19 and Task 20 contingency E).
// Every run: the golden result, the exact latency (ENCODE N_WORD + LAT_ENC_C = 134, DECODE
// N_WORD + LAT_DEC_C = 133), the word-side spaces as given, and o_bad_sec. +test=
//   encode   d = 1, 4, 10, 12: 60 random polynomials each (values below 2^d, or below q for d = 12)
//   decode   d = 1, 4, 10, 12: 60 random byte strings each (for d = 12, values up to 4095)
//   mod12    DECODE_12 over every 12-bit value: 13 polynomials holding 0..3327 in order (no flag),
//            then one polynomial per value 3329..4095 and 3328 alone, each holding that value once
//            among zeros: the flag exactly when the value is >= q, the value reduced mod q
`include "ss_tb_defs.svh"

module ss_mlkem_codec_tb;
  import ss_tb_pkg::*;
  import ss_golden_pkg::*;
  import ss_poly_tb_pkg::*;
  import ssPolyPkg::*;
  import ssMlkemPkg::*;

  localparam int unsigned ENC_CYCLES = 134;   // N_WORD + LAT_ENC_C, written out
  localparam int unsigned DEC_CYCLES = 133;   // N_WORD + LAT_DEC_C, written out
  localparam int unsigned QQ = 3329;

  logic        clk = 1'b0;
  logic        rst_n = 1'b0;
  logic        start = 1'b0, enc = 1'b0;
  logic [3:0]  d = '0;
  space_e      src_sp = SP_IBUF, dst_sp = SP_OBUF;
  logic [8:0]  src_addr = '0, dst_addr = '0;
  logic        busy, done, bad_sec;
  logic [6:0]  p_ra, p_wa;
  logic        p_we, w_we;
  logic [23:0] p_wd, p_rd;
  logic [23:0] p_rd_q, p_rd_q2;           // the poly read data two edges later: SsMlkemPolyFile's two registers
  space_e      w_rsp, w_wsp;
  logic [8:0]  w_ra, w_wa;
  logic [63:0] w_wd, w_rd;
  // The bench's side of each memory, used while bench = 1.
  logic        bench = 1'b1;
  logic        b_pwe = 1'b0, b_wwe = 1'b0;
  logic [6:0]  b_pa = '0;
  logic [8:0]  b_wa = '0;
  logic [23:0] b_pd = '0;
  logic [63:0] b_wd = '0;
  string       test;
  bit          spaces_ok;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(2_000_000)) u_wd (.i_clk(clk));

  SsPolyRam u_p (.i_clk(clk), .i_wr_en(bench ? b_pwe : p_we), .i_wr_addr(bench ? b_pa : p_wa),
                 .i_wr_data_sec(bench ? b_pd : p_wd), .i_rd_addr(bench ? b_pa : p_ra), .o_rd_data_sec(p_rd));
  always_ff @(posedge clk) begin
    p_rd_q  <= p_rd;
    p_rd_q2 <= p_rd_q;
  end

  SsMlkemBuf #(.DEPTH(512), .AW(9)) u_w (.i_clk(clk), .i_wr_en(bench ? b_wwe : w_we),
                 .i_wr_addr(bench ? b_wa : w_wa), .i_wr_data_sec(bench ? b_wd : w_wd),
                 .i_rd_addr(bench ? b_wa : w_ra), .o_rd_data_sec(w_rd));
  SsMlkemCodec u_dut (
    .i_clk(clk), .i_rst_n(rst_n), .i_start(start), .i_enc(enc), .i_d(d),
    .i_src_sp(src_sp), .i_src_addr(src_addr), .i_dst_sp(dst_sp), .i_dst_addr(dst_addr),
    .o_busy(busy), .o_done(done), .o_bad_sec(bad_sec),
    .o_p_rd_addr(p_ra), .i_p_rd_data_sec(p_rd_q2), .o_p_wr_en(p_we), .o_p_wr_addr(p_wa), .o_p_wr_data_sec(p_wd),
    .o_w_rd_sp(w_rsp), .o_w_rd_addr(w_ra), .i_w_rd_data_sec(w_rd),
    .o_w_wr_en(w_we), .o_w_wr_sp(w_wsp), .o_w_wr_addr(w_wa), .o_w_wr_data_sec(w_wd)
  );

  // The word side's spaces must be the ones given, whenever the unit uses them.
  always @(posedge clk) if (!bench && rst_n) begin
    if (w_we && w_wsp != dst_sp) spaces_ok = 1'b0;
    if (busy && !enc && w_rsp != src_sp) spaces_ok = 1'b0;
  end

  task automatic fill_poly(input poly_t p);
    bench = 1'b1;
    for (int unsigned i = 0; i < 128; i++) begin
      b_pwe = 1'b1; b_pa = i[6:0]; b_pd = p[24*i +: 24];
      @(negedge clk);
    end
    b_pwe = 1'b0;
  endtask

  task automatic read_poly(output poly_t p);
    bench = 1'b1;
    p = '0;
    for (int unsigned i = 0; i < 128; i++) begin
      b_pa = i[6:0];
      repeat (RD_LAT) @(negedge clk);
      p[24*i +: 24] = p_rd;
    end
  endtask

  task automatic fill_words(input bit [8*384-1:0] b, input int unsigned at, input int unsigned n);
    bench = 1'b1;
    for (int unsigned i = 0; i < n; i++) begin
      b_wwe = 1'b1; b_wa = 9'(at + i); b_wd = b[64*i +: 64];
      @(negedge clk);
    end
    b_wwe = 1'b0;
  endtask

  task automatic read_words(input int unsigned at, input int unsigned n, output bit [8*384-1:0] b);
    bench = 1'b1;
    b = '0;
    for (int unsigned i = 0; i < n; i++) begin
      b_wa = 9'(at + i);
      repeat (2) @(negedge clk);
      b[64*i +: 64] = w_rd;
    end
  endtask

  // Random spaces and word addresses for the next micro-op of d = dv.
  task automatic pick(input int unsigned dv);
    src_sp   = space_e'($urandom_range(2, 0));
    dst_sp   = space_e'($urandom_range(2, 0));
    src_addr = 9'($urandom_range(512 - 4 * dv));
    dst_addr = 9'($urandom_range(512 - 4 * dv));
  endtask

  // One micro-op; returns cycles from start to done and the flag as it stands at done.
  task automatic run(input bit is_enc, input int unsigned dv, output int unsigned cycles, output bit bad);
    bench     = 1'b0;
    enc       = is_enc;
    d         = 4'(dv);
    spaces_ok = 1'b1;
    start     = 1'b1;
    cycles    = 0;
    do begin
      @(negedge clk);
      start = 1'b0;
      cycles++;
    end while (!done && cycles < 1000);
    bad   = bad_sec;
    bench = 1'b1;
    `SS_CHECK(spaces_ok, "the word side used the spaces it was given")
  endtask

  task automatic one_encode(input string what, input int unsigned dv, input poly_t p);
    bit [8*384-1:0] got, exp;
    int unsigned    cycles;
    bit             bad;
    ss_golden_byte_encode(p, dv, exp);
    pick(dv);
    fill_poly(p);
    fill_words('0, dst_addr, 4 * dv);
    run(1'b1, dv, cycles, bad);
    read_words(dst_addr, 4 * dv, got);
    `SS_CHECK(got == exp, $sformatf("%s: ByteEncode_%0d equals golden", what, dv))
    check_latency(what, cycles, ENC_CYCLES);
    `SS_CHECK(!bad, $sformatf("%s: no modulus flag from an encode", what))
  endtask

  task automatic one_decode(input string what, input int unsigned dv, input bit [8*384-1:0] b,
                            input bit exp_bad);
    poly_t       got, exp;
    int unsigned cycles;
    bit          bad;
    ss_golden_byte_decode(b, dv, exp);
    pick(dv);
    fill_poly('0);
    fill_words(b, src_addr, 4 * dv);
    run(1'b0, dv, cycles, bad);
    read_poly(got);
    check_poly(what, got, exp);
    check_latency(what, cycles, DEC_CYCLES);
    `SS_CHECK_EQ(bad, exp_bad, $sformatf("%s: the modulus flag", what))
  endtask

  function automatic poly_t rand_below(int unsigned bound);
    poly_t p = '0;
    for (int unsigned i = 0; i < 256; i++) p = set_coef(p, i, $urandom_range(bound - 1));
    return p;
  endfunction

  // 256 12-bit values packed as ByteEncode_12 would, with no reduction (values up to 4095).
  function automatic bit [8*384-1:0] pack12(int unsigned v[256]);
    bit [8*384-1:0] b = '0;
    for (int unsigned i = 0; i < 256; i++) b[12*i +: 12] = 12'(v[i]);
    return b;
  endfunction

  task automatic t_encode();
    int unsigned ds[4] = '{1, 4, 10, 12};
    foreach (ds[k])
      for (int unsigned n = 0; n < 60; n++)
        one_encode($sformatf("encode d=%0d poly %0d", ds[k], n), ds[k], rand_below(ds[k] == 12 ? QQ : 1 << ds[k]));
  endtask

  task automatic t_decode();
    int unsigned ds[4] = '{1, 4, 10, 12};
    foreach (ds[k])
      for (int unsigned n = 0; n < 60; n++) begin
        bit [8*384-1:0] b = '0;
        bit             any = 1'b0;
        for (int unsigned i = 0; i < 32 * ds[k]; i++) b[8*i +: 8] = 8'($urandom);
        if (ds[k] == 12) for (int unsigned i = 0; i < 256; i++) any |= (b[12*i +: 12] >= QQ);
        one_decode($sformatf("decode d=%0d string %0d", ds[k], n), ds[k], b, any);
      end
  endtask

  task automatic t_mod12();
    int unsigned v[256];
    for (int unsigned k = 0; k < 13; k++) begin
      for (int unsigned i = 0; i < 256; i++) v[i] = 256 * k + i;
      one_decode($sformatf("decode_12 values %0d..%0d", 256 * k, 256 * k + 255), 12, pack12(v), 1'b0);
    end
    for (int unsigned x = QQ - 1; x < 4096; x++) begin
      foreach (v[i]) v[i] = 0;
      v[x % 256] = x;
      one_decode($sformatf("decode_12 value %0d alone", x), 12, pack12(v), x >= QQ);
    end
  endtask

  initial begin
    if (!$value$plusargs("test=%s", test)) test = "encode";
    tb_start("ss_mlkem_codec_tb", test);
    void'($urandom(tb_seed));
    `SS_CHECK_EQ(ss_golden_selftest(), SS_GOLDEN_MAGIC, "golden model linked")
    `SS_CHECK_EQ(ENC_CYCLES, N_WORD + LAT_ENC_C, "the bench's encode latency is ssMlkemPkg's")
    `SS_CHECK_EQ(DEC_CYCLES, N_WORD + LAT_DEC_C, "the bench's decode latency is ssMlkemPkg's")
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    case (test)
      "encode": t_encode();
      "decode": t_decode();
      "mod12":  t_mod12();
      default:  tb_fail($sformatf("unknown +test=%s", test));
    endcase
    tb_done();
  end
endmodule
