// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemHashIo: the engine's Keccak client (design 1738, "Components"; plan 5.B decision 5). One
// micro-op is one Keccak job:
//   HASH    mode from the micro-op; absorbs n words at a (role A), then the tail bytes; the squeeze's
//           first b_addr words go to d (role D)
//   CBD     SHAKE256(sigma || N): 4 words at a plus the 1-byte nonce; the squeeze feeds SsPolyCbd,
//           which writes slot d
//   SAMPLE  SHAKE128(rho || j || i): 4 words at a plus the 2 index bytes; the squeeze feeds
//           SsPolySampleNtt, which writes slot d. Declassification point D2 is here: xof_pub.
// Absorb: buffer reads go out at one a cycle from t = 1 (t = 1 the cycle after i_start) into an 8-word
// FIFO, credit-limited; the tail word (public micro-op constants) takes the slot of one more read. The
// command goes to the core when the first word is waiting (t = 4), so the core's absorb never waits
// (SsKeccakCore's timing contract, design 1630 K4). Then:
//   HASH   done at t = 4 + (1 + w + [full] + 24 b + o + 24 s): ssMlkemPkg::LAT_HASH_C = 4
//   CBD    SsPolyCbd starts at t = 1; the first beat is offered at F = 4 + (1 + w + 24 b) = 34, so it
//          waits F - 2 cycles and is done at F + CBD_CYCLES - 1; done at F + CBD_CYCLES = 165
//   SAMPLE SsPolySampleNtt starts at t = 1; its time depends on the groups it consumes (rho only);
//          the C model (verif/mlkem/prog) replays the handshake cycle by cycle
// o_done is one cycle after the last output, together with i_stop, in which no beat moves.
// Control reads only the micro-op, counters and handshakes (CT1). Data is _sec except D2's xof_pub.
`default_nettype none
module SsMlkemHashIo (
  input  var logic                   i_clk,
  input  var logic                   i_rst_n,
  input  var logic                   i_start,
  input  var ssMlkemPkg::uop_kind_e  i_kind,
  input  var logic [1:0]             i_mode,       // HASH: ssKeccakPkg::mode_e
  input  var logic [8:0]             i_n,
  input  var ssMlkemPkg::space_e     i_a_sp,
  input  var logic [8:0]             i_a_addr,
  input  var logic [1:0]             i_tail_len,
  input  var logic [7:0]             i_tail0,
  input  var logic [7:0]             i_tail1,
  input  var ssMlkemPkg::space_e     i_d_sp,
  input  var logic [8:0]             i_d_addr,
  input  var logic [8:0]             i_out_words,  // HASH: the micro-op's b_addr
  output var logic                   o_busy,
  output var logic                   o_done,
  // word memories
  output var ssMlkemPkg::space_e     o_rd_sp,
  output var logic [8:0]             o_rd_addr,
  input  var logic [63:0]            i_rd_data_sec,
  output var logic                   o_wr_en,
  output var ssMlkemPkg::space_e     o_wr_sp,
  output var logic [8:0]             o_wr_addr,
  output var logic [63:0]            o_wr_data_sec,
  // poly slot d, port a
  output var logic                   o_p_wr_en,
  output var logic [6:0]             o_p_wr_addr,
  output var logic [23:0]            o_p_wr_data_sec,
  // the Keccak client port (SsKeccakCore's own interface)
  output var logic                   o_cmd_valid,
  input  var logic                   i_cmd_ready,
  output var ssKeccakPkg::mode_e     o_cmd_mode,
  output var logic                   o_in_valid,
  input  var logic                   i_in_ready,
  output var logic [63:0]            o_in_data_sec,
  output var logic                   o_in_last,
  output var logic [3:0]             o_in_bytes,
  input  var logic                   i_out_valid,
  output var logic                   o_out_ready,
  input  var logic [63:0]            i_out_data_sec,
  output var logic                   o_stop
);
  import ssMlkemPkg::*;
  import ssKeccakPkg::*;

  localparam int unsigned FDEPTH = 8;

  uop_kind_e   kind_q;
  mode_e       mode_q;
  logic [8:0]  n_q, nrd_q, rd_k_q, out_left_q, out_k_q, d_addr_q, a_addr_q;
  logic [1:0]  tail_len_q;
  logic [7:0]  tail0_q, tail1_q;
  space_e      a_sp_q, d_sp_q;
  logic        is_hash, is_cbd, is_sample;
  logic        rd, p1_q, p2_q, t1_q, t2_q, l1_q, l2_q;   // read pipeline: valid, tail, last
  logic        cmd_sent_q, start1_q, done_q;
  logic [63:0] tail_word, push_sec;
  // The queue is flops, not uSRAM: a word is read one cycle after it is written, and Microchip gives no
  // write-to-read time for a uSRAM (rtl/mlkem/README.md, "Reading a word just written").
  (* syn_ramstyle = "registers" *) logic [63:0] f_data_sec [FDEPTH];
  (* syn_ramstyle = "registers" *) logic        f_last [FDEPTH];
  logic [2:0]  f_rd_q, f_wr_q;
  logic [3:0]  f_cnt_q;
  logic        push, pop, f_ne;
  logic [3:0]  push_bytes;
  (* syn_ramstyle = "registers" *) logic [3:0]  f_bytes [FDEPTH];
  logic        take_out;
  logic [63:0] xof_pub;                 // D2: the squeeze, public only during SAMPLE (rho || j || i)
  logic        cb_busy, cb_done, cb_rdy, cb_we, sn_busy, sn_done, sn_rdy, sn_we;
  logic [6:0]  cb_wa, sn_wa;
  logic [23:0] cb_wd_sec, sn_wd;

  always_comb begin
    is_hash    = (kind_q == U_HASH);
    is_cbd     = (kind_q == U_CBD);
    is_sample  = (kind_q == U_SAMPLE);
    rd         = o_busy && (rd_k_q < nrd_q) && ((f_cnt_q + {3'b0, p1_q} + {3'b0, p2_q}) < 4'(FDEPTH));
    o_rd_sp    = a_sp_q;
    o_rd_addr  = a_addr_q + rd_k_q;
    tail_word  = ({56'b0, tail0_q} & {64{tail_len_q != 2'd0}}) | ({48'b0, tail1_q, 8'b0} & {64{tail_len_q == 2'd2}});
    push       = p2_q;
    push_sec   = (i_rd_data_sec & {64{!t2_q}}) | (tail_word & {64{t2_q}});
    push_bytes = (l2_q && t2_q) ? {2'b0, tail_len_q} : 4'd8;
    f_ne       = (f_cnt_q != 4'd0);
    o_cmd_valid   = o_busy && !cmd_sent_q && f_ne;
    o_cmd_mode    = mode_q;
    o_in_valid    = cmd_sent_q && f_ne;
    o_in_data_sec = f_data_sec[f_rd_q];
    o_in_last     = f_last[f_rd_q];
    o_in_bytes    = f_bytes[f_rd_q];
    pop           = o_in_valid && i_in_ready;
    // The squeeze: HASH takes out_words beats; CBD and SAMPLE take what their unit is ready for.
    o_out_ready   = !done_q && ((is_hash && (out_left_q != 9'd0)) || (is_cbd && cb_rdy) || (is_sample && sn_rdy));
    take_out      = i_out_valid && o_out_ready;
    xof_pub       = i_out_data_sec & {64{is_sample}};
    o_stop        = done_q;
    o_done        = done_q;
    o_p_wr_en       = (cb_we && is_cbd) || (sn_we && is_sample);
    o_p_wr_addr     = (cb_wa & {7{is_cbd}}) | (sn_wa & {7{is_sample}});
    o_p_wr_data_sec = (cb_wd_sec & {24{is_cbd}}) | (sn_wd & {24{is_sample}});
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      o_busy     <= 1'b0;
      kind_q     <= U_HASH;
      mode_q     <= MODE_SHA3_256;
      n_q        <= '0;
      nrd_q      <= '0;
      rd_k_q     <= '0;
      a_sp_q     <= SP_IBUF;
      a_addr_q   <= '0;
      d_sp_q     <= SP_SEED;
      d_addr_q   <= '0;
      tail_len_q <= '0;
      tail0_q    <= '0;
      tail1_q    <= '0;
      out_left_q <= '0;
      out_k_q    <= '0;
      cmd_sent_q <= 1'b0;
      start1_q   <= 1'b0;
      done_q     <= 1'b0;
      p1_q       <= 1'b0;
      p2_q       <= 1'b0;
      t1_q       <= 1'b0;
      t2_q       <= 1'b0;
      l1_q       <= 1'b0;
      l2_q       <= 1'b0;
      o_wr_en    <= 1'b0;
      o_wr_sp    <= SP_SEED;
      o_wr_addr  <= '0;
    end else if (!o_busy) begin
      o_busy     <= i_start;
      kind_q     <= i_start ? i_kind : kind_q;
      if (i_kind == U_CBD) begin
        mode_q <= MODE_SHAKE256;
      end else if (i_kind == U_SAMPLE) begin
        mode_q <= MODE_SHAKE128;
      end else begin
        mode_q <= mode_e'(i_mode);
      end
      n_q        <= i_n;
      nrd_q      <= i_n + {8'b0, i_tail_len != 2'd0};
      rd_k_q     <= '0;
      a_sp_q     <= i_a_sp;
      a_addr_q   <= i_a_addr;
      d_sp_q     <= i_d_sp;
      d_addr_q   <= i_d_addr;
      tail_len_q <= i_tail_len;
      tail0_q    <= i_tail0;
      tail1_q    <= i_tail1;
      out_left_q <= (i_kind == U_HASH) ? i_out_words : 9'd0;
      out_k_q    <= '0;
      cmd_sent_q <= 1'b0;
      start1_q   <= i_start;
      done_q     <= 1'b0;
      p1_q       <= 1'b0;
      p2_q       <= 1'b0;
      t1_q       <= 1'b0;
      t2_q       <= 1'b0;
      l1_q       <= 1'b0;
      l2_q       <= 1'b0;
      o_wr_en    <= 1'b0;
      o_wr_sp    <= o_wr_sp;
      o_wr_addr  <= o_wr_addr;
    end else if (done_q) begin
      // i_stop is high this cycle: the core clears its state and goes idle.
      o_busy     <= 1'b0;
      kind_q     <= kind_q;
      mode_q     <= mode_q;
      n_q        <= n_q;
      nrd_q      <= nrd_q;
      rd_k_q     <= rd_k_q;
      a_sp_q     <= a_sp_q;
      a_addr_q   <= a_addr_q;
      d_sp_q     <= d_sp_q;
      d_addr_q   <= d_addr_q;
      tail_len_q <= tail_len_q;
      tail0_q    <= tail0_q;
      tail1_q    <= tail1_q;
      out_left_q <= out_left_q;
      out_k_q    <= out_k_q;
      cmd_sent_q <= 1'b0;
      start1_q   <= 1'b0;
      done_q     <= 1'b0;
      p1_q       <= 1'b0;
      p2_q       <= 1'b0;
      t1_q       <= 1'b0;
      t2_q       <= 1'b0;
      l1_q       <= 1'b0;
      l2_q       <= 1'b0;
      o_wr_en    <= 1'b0;
      o_wr_sp    <= o_wr_sp;
      o_wr_addr  <= o_wr_addr;
    end else begin
      o_busy     <= 1'b1;
      kind_q     <= kind_q;
      mode_q     <= mode_q;
      n_q        <= n_q;
      nrd_q      <= nrd_q;
      rd_k_q     <= rd_k_q + {8'b0, rd};
      a_sp_q     <= a_sp_q;
      a_addr_q   <= a_addr_q;
      d_sp_q     <= d_sp_q;
      d_addr_q   <= d_addr_q;
      tail_len_q <= tail_len_q;
      tail0_q    <= tail0_q;
      tail1_q    <= tail1_q;
      out_left_q <= out_left_q - {8'b0, take_out && is_hash};
      out_k_q    <= out_k_q + {8'b0, take_out && is_hash};
      cmd_sent_q <= cmd_sent_q || (o_cmd_valid && i_cmd_ready);
      start1_q   <= 1'b0;
      done_q     <= (is_hash && take_out && (out_left_q == 9'd1)) || (is_cbd && cb_done) || (is_sample && sn_done);
      p1_q       <= rd;
      p2_q       <= p1_q;
      t1_q       <= rd && (tail_len_q != 2'd0) && (rd_k_q == n_q);
      t2_q       <= t1_q;
      l1_q       <= rd && (rd_k_q == nrd_q - 9'd1);
      l2_q       <= l1_q;
      o_wr_en    <= take_out && is_hash;
      o_wr_sp    <= d_sp_q;
      o_wr_addr  <= d_addr_q + out_k_q;
    end
  end

  always_ff @(posedge i_clk) begin
    o_wr_data_sec <= i_out_data_sec;
  end

  // The absorb FIFO: FDEPTH words with their last flag and byte count (public).
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      f_rd_q  <= '0;
      f_wr_q  <= '0;
      f_cnt_q <= '0;
    end else if (!o_busy || done_q) begin
      f_rd_q  <= '0;
      f_wr_q  <= '0;
      f_cnt_q <= '0;
    end else begin
      f_rd_q  <= f_rd_q + {2'b0, pop};
      f_wr_q  <= f_wr_q + {2'b0, push};
      f_cnt_q <= f_cnt_q + {3'b0, push} - {3'b0, pop};
    end
  end

  // The write address f_wr_q is a public counter.
  always_ff @(posedge i_clk) begin
    if (push) begin
      f_data_sec[f_wr_q] <= push_sec;
      f_last[f_wr_q]     <= l2_q;
      f_bytes[f_wr_q]    <= push_bytes;
    end else begin
      f_data_sec[f_wr_q] <= f_data_sec[f_wr_q];
      f_last[f_wr_q]     <= f_last[f_wr_q];
      f_bytes[f_wr_q]    <= f_bytes[f_wr_q];
    end
  end

  SsPolyCbd u_cbd (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start1_q && is_cbd), .o_busy(cb_busy), .o_done(cb_done),
    .i_xof_valid(i_out_valid && is_cbd && !done_q), .i_xof_data_sec(i_out_data_sec), .o_xof_ready(cb_rdy),
    .o_wr_en(cb_we), .o_wr_addr(cb_wa), .o_wr_data_sec(cb_wd_sec)
  );
  SsPolySampleNtt u_sntt (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_start(start1_q && is_sample), .o_busy(sn_busy), .o_done(sn_done),
    .i_xof_valid(i_out_valid && is_sample && !done_q), .i_xof_data(xof_pub), .o_xof_ready(sn_rdy),
    .o_wr_en(sn_we), .o_wr_addr(sn_wa), .o_wr_data(sn_wd)
  );
endmodule
`default_nettype wire
