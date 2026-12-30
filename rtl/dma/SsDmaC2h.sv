// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsDmaC2h: the card-to-host channel of the DMA (design 1670, "Data flow" steps 5-6; reading ahead
// and the starved burst: ss 7.C, design 1828, "DMA and driver path" and "C2H can no longer hang").
// SsDmaFetch reads descriptors ahead. The channel fills one buffer at a time from the C2H stream,
// in write bursts, and closes it when it is full or the packet ends (TLAST). A closed buffer waits
// in a queue until every one of its own data writes has its B response. Only then is its status
// word (bytes, EOP) written, and HEAD moves on with that write's B. The next buffer's data goes out
// meanwhile, so a packet never waits for the one before it.
// All writes share one AXI ID, so their B responses come back in order. Each burst has a sequence
// number: bseq_q counts the responses, and a buffer's data is safe once bseq_q reaches the number
// its last burst was followed by.
// A burst's length is fixed when its AW is sent, so a burst is sent only when all of its beats are
// already in the input FIFO. A packet length queue records the length of every complete packet
// in the FIFO: when the head packet is complete its remaining beats are known and a burst stops
// exactly on its TLAST; when it is not, a burst goes only once a full burst's worth is waiting.
// If that count were ever wrong, the burst would wait for data that never comes and the soft reset
// would wait for the burst. So a burst with no data for STARVE cycles is finished with zeros, its
// buffer gets ERR_STARVED, and the channel halts; the soft reset then works. The zeros stay inside
// this descriptor's buffer, which the burst's length was fixed to.
// Constant time: decisions read descriptors, ring registers, TLAST, counts and handshakes only;
// the payload (i_tdata_sec, o_wdata_sec) never reaches a condition.
// Errors take their turn in ring order, as in SsDmaH2c: earlier buffers finish normally and later
// ones get no status. A bad descriptor, a data write error and a starved burst give an ERR status
// and halt; a fetch error halts with no status write; so does a status write error, with HEAD left
// at it. Halted means nothing is owed on the AXI port. Only i_clr (soft reset) leaves it.
// o_eop_done (ss 6.B) pulses when a status with EOP has been written, for SsDmaRegs' IRQ_PEND[0].
`default_nettype none
module SsDmaC2h #(
  parameter int unsigned ADDR_W   = 32,
  parameter int unsigned IN_DEPTH = 64,
  parameter int unsigned IN_AW    = 6,
  parameter int unsigned STARVE   = 1000000   // cycles a started burst may wait for its data
) (
  input  var logic              i_clk,
  input  var logic              i_rst_n,
  input  var logic              i_clr,
  input  var logic              i_stop,
  input  var logic              i_enable,
  input  var logic [63:0]       i_ring_base,
  input  var logic [3:0]        i_ring_log2,
  input  var logic [15:0]       i_tail,
  output var logic [15:0]       o_head,
  output var logic [63:0]       o_bytes,
  output var logic [63:0]       o_busy_cycles,
  output var logic [7:0]        o_err,
  output var logic [15:0]       o_err_idx,
  output var logic              o_busy,
  output var logic              o_halted,
  output var logic              o_quiet,
  output var logic              o_eop_done,  // ss 6.B: one cycle when a status with EOP is written
  // AXI read: descriptor fetches only (ID_C2H_DESC).
  output var logic              o_arvalid,
  input  var logic              i_arready,
  output var logic [ADDR_W-1:0] o_araddr,
  output var logic [7:0]        o_arlen,
  input  var logic              i_rvalid,
  output var logic              o_rready,
  input  var logic [63:0]       i_desc_rdata,
  input  var logic [1:0]        i_rresp,
  input  var logic              i_rlast,
  // AXI write: data bursts and the status word.
  output var logic              o_awvalid,
  input  var logic              i_awready,
  output var logic [ADDR_W-1:0] o_awaddr,
  output var logic [7:0]        o_awlen,
  output var logic              o_wvalid,
  input  var logic              i_wready,
  output var logic [63:0]       o_wdata_sec,
  output var logic [7:0]        o_wstrb,
  output var logic              o_wlast,
  input  var logic              i_bvalid,
  output var logic              o_bready,
  input  var logic [1:0]        i_bresp,
  // The C2H stream (from the loopback FIFO in ss 4, from the engine from ss 5).
  input  var logic              i_tvalid,
  output var logic              o_tready,
  input  var logic [63:0]       i_tdata_sec,
  input  var logic              i_tlast
);
  import ssDmaPkg::*;

  localparam bit [2:0]    S_IDLE   = 3'd0;   // choose the next write: a status that is due, else data
  localparam bit [2:0]    S_DAW    = 3'd1;   // data burst address
  localparam bit [2:0]    S_DW     = 3'd2;   // data burst beats
  localparam bit [2:0]    S_SAW    = 3'd3;   // status write address
  localparam bit [2:0]    S_SW     = 3'd4;   // status write data
  localparam int unsigned LQ_DEPTH = 16;     // complete packets the input FIFO may hold
  localparam bit [7:0]    OUT_MAX  = 8'd16;  // bursts awaiting their B
  localparam int unsigned ST_W     = $clog2(STARVE + 1);

  // Descriptors, read ahead.
  logic              ok;              // no error has taken its turn and no soft reset is pending
  logic              ar_v_q;
  logic [ADDR_W-1:0] ar_addr_q;
  logic [7:0]        ar_len_q;
  logic              f_req;
  logic [ADDR_W-1:0] f_req_addr;
  logic [7:0]        f_req_len;
  logic              f_valid;
  logic              f_take;
  logic [ADDR_W-1:0] f_addr;
  logic [13:0]       f_beats;
  logic              f_eop;           // unused: the packet, not the descriptor, says where it ends
  logic [2:0]        f_code;
  logic              f_quiet;
  // The buffer being filled.
  logic              b_act_q;         // there is one
  logic              b_stop_q;        // a bad descriptor was taken: take nothing after it
  logic [ADDR_W-1:0] wr_addr_q;       // next buffer address to write
  logic [13:0]       buf_left_q;      // beats of buffer left
  logic [13:0]       nbw_q;           // stream beats written into this buffer
  logic              eop_q;           // the packet ended in this buffer
  logic              b_close;
  // The writer.
  logic [2:0]        state;
  logic [5:0]        wleft_q;         // beats left in the current burst
  logic [ADDR_W-1:0] aw_addr_q;
  logic [7:0]        aw_len_q;
  logic [31:0]       st_word_q;
  logic [ST_W-1:0]   dry_q;           // cycles this burst has waited for a beat
  logic              starved_q;       // it waited too long: zeros from here on
  logic [7:0]        wseq_q;          // bursts started
  logic [7:0]        bseq_q;          // B responses taken
  (* syn_ramstyle = "registers" *) logic [2:0] kq_mem [16];   // per burst: {status, eop, err}
  logic              k_st;
  logic              k_eop;
  logic              k_err;
  logic              start;           // a burst starts this cycle
  // Closed buffers waiting for their status, in ring order. All queues are flops, not uSRAM: an
  // entry can be read the cycle after it is written (rtl/mlkem/README.md, "Reading a word just
  // written").
  (* syn_ramstyle = "registers" *) logic [25:0] sq_mem [8];   // {seq, beats, eop, code}
  logic [2:0]        sq_wp;
  logic [2:0]        sq_rp;
  logic [3:0]        sq_n;
  logic              sq_push;
  logic [7:0]        s_seq;           // the burst number after this buffer's last data burst
  logic [13:0]       s_beats;
  logic              s_eop;
  logic [2:0]        s_code;
  logic [7:0]        s_age;           // responses past s_seq; its top bit set: not there yet
  logic [7:0]        s_gap;           // the failed burst's distance before s_seq
  logic [2:0]        s_final;         // the code this buffer ends with
  logic              s_take;
  logic              s_write;
  logic [15:0]       sidx_q;          // the next descriptor due a status
  logic [15:0]       head_q;
  logic              derr_q;          // an error response on a data write
  logic [7:0]        derr_seq_q;      // ... and which burst's
  logic              last_q;          // an error took its turn: no write after it
  logic              b_err_q;         // a status write failed: HEAD stays
  logic              halted_q;
  logic [7:0]        err_q;
  logic [15:0]       err_idx_q;
  logic [63:0]       bytes_q;
  logic [63:0]       busy_q;
  logic [15:0]       ring_mask;
  logic              port_idle;       // nothing asked for or owed on the AXI port
  // The packet length queue and the input side's count.
  (* syn_ramstyle = "registers" *) logic [23:0] lq_mem [LQ_DEPTH];
  logic [3:0]        lq_wp;
  logic [3:0]        lq_rp;
  logic [4:0]        lq_n;
  logic [23:0]       in_cnt_q;        // beats of the packet arriving now
  logic [23:0]       head_used_q;     // beats of the head packet written before its length was known
  logic              lq_full;
  logic              in_take;         // a stream beat accepted
  logic              lq_push;
  logic              lq_pop;
  logic              fifo_valid;
  logic              fifo_ready;
  logic [63:0]       fifo_data_sec;
  logic              fifo_last;
  logic [IN_AW:0]    fifo_count;
  // The head packet's remaining beats, in a register: the queue's 16-way read and the subtraction
  // must not share a cycle with the burst length (the DMA's worst path without it, build 1074).
  logic              known_q;         // the head packet is complete in the FIFO, head_rem_q is loaded
  logic [23:0]       head_rem_q;
  logic              rem_load;
  logic [9:0]        limit;
  logic [9:0]        n;
  logic              go;              // a data burst starts this cycle
  logic              wbeat;           // a data beat accepted
  logic              sbeat;           // ... that came from the stream

  assign ok = !i_stop && !last_q && !b_err_q;

  SsDmaFetch #(.ADDR_W(ADDR_W)) u_fetch (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr(i_clr),
    .i_run(i_enable && ok && !b_stop_q && !derr_q && !starved_q),
    .i_ring_base(i_ring_base), .i_ring_log2(i_ring_log2), .i_tail(i_tail),
    .o_req(f_req), .i_gnt(!ar_v_q), .o_req_addr(f_req_addr), .o_req_len(f_req_len),
    .i_rvalid(i_rvalid), .i_desc_rdata(i_desc_rdata), .i_rresp(i_rresp), .i_rlast(i_rlast),
    .o_valid(f_valid), .i_ready(f_take), .o_addr(f_addr), .o_beats(f_beats), .o_eop(f_eop),
    .o_code(f_code), .o_quiet(f_quiet)
  );

  // The input side.
  assign lq_full  = (lq_n == 5'(LQ_DEPTH));
  assign o_tready = fifo_ready && !lq_full;
  assign in_take  = i_tvalid && o_tready;
  assign lq_push  = in_take && i_tlast;
  // Loaded between bursts, when head_used_q stands still. Until then no burst starts (go): the FIFO
  // may hold the head packet's end, and a burst sized without knowing it would run past it.
  assign rem_load = !known_q && (lq_n != 5'd0) && (state != S_DW);

  // Buffers. One is taken when none is open, and closed between bursts.
  assign f_take  = f_valid && ok && !b_act_q && !b_stop_q && !derr_q && !starved_q && (sq_n != 4'd8);
  assign b_close = b_act_q && (state == S_IDLE) && (sq_n != 4'd8)
                && ((buf_left_q == 14'd0) || eop_q || derr_q || starved_q);
  assign sq_push = b_close || (f_take && (f_code != 3'd0));

  // Bursts. A status that is due goes first.
  assign start  = s_write || go;
  assign limit  = f_burst(wr_addr_q[11:3], buf_left_q);
  assign n      = (known_q && ({14'd0, limit} > head_rem_q)) ? head_rem_q[9:0] : limit;
  assign go     = (state == S_IDLE) && ok && !s_take && b_act_q && (buf_left_q != 14'd0) && !eop_q
                && !derr_q && !starved_q && ((wseq_q - bseq_q) < OUT_MAX)
                && (known_q || ((lq_n == 5'd0) && ({{(9 - IN_AW){1'b0}}, fifo_count} >= limit)));
  assign wbeat  = (state == S_DW) && i_wready && (fifo_valid || starved_q);
  assign sbeat  = wbeat && !starved_q;
  assign lq_pop = sbeat && fifo_last;

  // Statuses.
  assign {s_seq, s_beats, s_eop, s_code} = sq_mem[sq_rp];
  assign s_age   = bseq_q - s_seq;
  assign s_gap   = s_seq - 8'd1 - derr_seq_q;
  assign s_final = (s_code != 3'd0) ? s_code : ((derr_q && !s_gap[7]) ? ERR_DATA[2:0] : 3'd0);
  assign s_take  = (state == S_IDLE) && ok && (sq_n != 4'd0) && !s_age[7]
                && ((wseq_q - bseq_q) < OUT_MAX);
  assign s_write = s_take && (s_final != ERR_FETCH[2:0]);
  assign {k_st, k_eop, k_err} = kq_mem[bseq_q[3:0]];

  assign ring_mask = (16'd1 << i_ring_log2) - 16'd1;
  assign port_idle = f_quiet && !ar_v_q && (state == S_IDLE) && (wseq_q == bseq_q);

  assign o_arvalid   = ar_v_q;
  assign o_araddr    = ar_addr_q;
  assign o_arlen     = ar_len_q;
  assign o_rready    = 1'b1;             // the fetch queue has room for every beat asked for
  assign o_awvalid   = (state == S_DAW) || (state == S_SAW);
  assign o_awaddr    = aw_addr_q;
  assign o_awlen     = aw_len_q;
  assign o_wvalid    = ((state == S_DW) && (fifo_valid || starved_q)) || (state == S_SW);
  // Payload, zeros for a starved burst, or the (public) status word: public selects, AND-OR.
  assign o_wdata_sec = (fifo_data_sec & {64{(state == S_DW) && !starved_q}})
                      | ({32'd0, st_word_q} & {64{state == S_SW}});
  assign o_wstrb     = (state == S_SW) ? 8'h0F : 8'hFF;
  assign o_wlast     = (state == S_SW) || (wleft_q == 6'd1);
  assign o_bready    = 1'b1;

  assign o_head        = head_q;
  assign o_bytes       = bytes_q;
  assign o_busy_cycles = busy_q;
  assign o_err         = err_q;
  assign o_err_idx     = err_idx_q;
  assign o_busy        = !halted_q && (f_valid || b_act_q || (sq_n != 4'd0) || !port_idle);
  assign o_halted      = halted_q;
  // Under i_stop nothing new starts (ok is low), so once the port is idle it stays so.
  assign o_quiet       = port_idle;
  // ss 6.B: IRQ_PEND[0]'s source. The status write's B came back OKAY for a buffer that ended a
  // packet, the cycle HEAD moves past it. PF_PCIE has the status by then but may not have sent it
  // (DS50003188K 1.4.2.1), so the bit can set a little before the status is in host memory.
  // Public: a queue entry, a handshake and BRESP.
  assign o_eop_done    = i_bvalid && k_st && k_eop && !k_err && !b_err_q && (i_bresp == 2'b00);

  SsDmaFifo #(.DEPTH(IN_DEPTH), .AW(IN_AW)) u_infifo (
    .i_clk(i_clk),
    .i_rst_n(i_rst_n),
    .i_clr(i_clr),
    .i_valid(i_tvalid && !lq_full),
    .o_ready(fifo_ready),
    .i_data_sec(i_tdata_sec),
    .i_last(i_tlast),
    .o_valid(fifo_valid),
    .i_ready(sbeat),
    .o_data_sec(fifo_data_sec),
    .o_last(fifo_last),
    .o_count(fifo_count)
  );

  // The queues' memories.
  always_ff @(posedge i_clk) begin
    /* svlint off explicit_if_else */
    if (lq_push) begin
      lq_mem[lq_wp] <= in_cnt_q + 24'd1;
    end
    if (sq_push) begin
      sq_mem[sq_wp] <= {wseq_q, b_close ? nbw_q : 14'd0, b_close && eop_q,
                        b_close ? (starved_q ? ERR_STARVED[2:0] : 3'd0) : f_code};
    end
    if (start) begin
      kq_mem[wseq_q[3:0]] <= {s_write, s_eop, s_final != 3'd0};
    end
    /* svlint on explicit_if_else */
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      lq_wp       <= '0;
      lq_rp       <= '0;
      lq_n        <= '0;
      in_cnt_q    <= '0;
      head_used_q <= '0;
      known_q     <= 1'b0;
      head_rem_q  <= '0;
    end else if (i_clr) begin
      lq_wp       <= '0;
      lq_rp       <= '0;
      lq_n        <= '0;
      in_cnt_q    <= '0;
      head_used_q <= '0;
      known_q     <= 1'b0;
      head_rem_q  <= '0;
    end else begin
      lq_wp <= lq_push ? (lq_wp + 4'd1) : lq_wp;
      lq_rp <= lq_pop ? (lq_rp + 4'd1) : lq_rp;
      lq_n  <= lq_n + {4'd0, lq_push} - {4'd0, lq_pop};
      if (in_take) in_cnt_q <= i_tlast ? 24'd0 : (in_cnt_q + 24'd1);
      else in_cnt_q <= in_cnt_q;
      if (sbeat) head_used_q <= fifo_last ? 24'd0 : (head_used_q + 24'd1);
      else head_used_q <= head_used_q;
      known_q <= !lq_pop && (known_q || rem_load);
      if (rem_load) head_rem_q <= lq_mem[lq_rp] - head_used_q;
      else if (sbeat) head_rem_q <= head_rem_q - 24'd1;
      else head_rem_q <= head_rem_q;
    end
  end

  // The AR channel: descriptor batches only, held until accepted (AXI4 A3.2.1).
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      ar_v_q    <= 1'b0;
      ar_addr_q <= '0;
      ar_len_q  <= '0;
    end else if (i_clr) begin
      ar_v_q    <= 1'b0;
      ar_addr_q <= '0;
      ar_len_q  <= '0;
    end else if (ar_v_q) begin
      ar_v_q    <= !i_arready;
      ar_addr_q <= ar_addr_q;
      ar_len_q  <= ar_len_q;
    end else begin
      ar_v_q    <= f_req;
      ar_addr_q <= f_req_addr;
      ar_len_q  <= f_req_len;
    end
  end

  // The open buffer and the writer.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      b_act_q    <= 1'b0;
      b_stop_q   <= 1'b0;
      wr_addr_q  <= '0;
      buf_left_q <= '0;
      nbw_q      <= '0;
      eop_q      <= 1'b0;
      state      <= S_IDLE;
      wleft_q    <= '0;
      aw_addr_q  <= '0;
      aw_len_q   <= '0;
      st_word_q  <= '0;
      dry_q      <= '0;
      starved_q  <= 1'b0;
      wseq_q     <= '0;
    end else if (i_clr) begin
      b_act_q    <= 1'b0;
      b_stop_q   <= 1'b0;
      wr_addr_q  <= '0;
      buf_left_q <= '0;
      nbw_q      <= '0;
      eop_q      <= 1'b0;
      state      <= S_IDLE;
      wleft_q    <= '0;
      aw_addr_q  <= '0;
      aw_len_q   <= '0;
      st_word_q  <= '0;
      dry_q      <= '0;
      starved_q  <= 1'b0;
      wseq_q     <= '0;
    end else begin
      b_stop_q <= b_stop_q || (f_take && (f_code != 3'd0));
      if (f_take) begin
        b_act_q    <= (f_code == 3'd0);
        wr_addr_q  <= f_addr;
        buf_left_q <= f_beats;
        nbw_q      <= '0;
        eop_q      <= 1'b0;
      end else if (wbeat) begin
        b_act_q    <= b_act_q;
        wr_addr_q  <= wr_addr_q + ADDR_W'(8);
        buf_left_q <= buf_left_q - 14'd1;
        nbw_q      <= nbw_q + {13'd0, sbeat};
        eop_q      <= eop_q || (sbeat && fifo_last);
      end else begin
        b_act_q    <= b_act_q && !b_close;
        wr_addr_q  <= wr_addr_q;
        buf_left_q <= buf_left_q;
        nbw_q      <= nbw_q;
        eop_q      <= eop_q;
      end
      case (state)
        S_IDLE: begin
          if (s_write) state <= S_SAW;
          else if (go) state <= S_DAW;
          else state <= S_IDLE;
        end
        S_DAW:   state <= i_awready ? S_DW : S_DAW;
        S_DW:    state <= (wbeat && (wleft_q == 6'd1)) ? S_IDLE : S_DW;
        S_SAW:   state <= i_awready ? S_SW : S_SAW;
        S_SW:    state <= i_wready ? S_IDLE : S_SW;
        default: state <= S_IDLE;
      endcase
      wseq_q <= start ? (wseq_q + 8'd1) : wseq_q;
      if (s_write) begin
        aw_addr_q <= i_ring_base[ADDR_W-1:0] + ADDR_W'({sidx_q & ring_mask, 5'b1_0000});
        aw_len_q  <= 8'd0;
        wleft_q   <= wleft_q;
        st_word_q <= ST_DONE | ((s_final != 3'd0) ? ST_ERR : 32'd0) | (s_eop ? ST_EOP : 32'd0)
                    | {15'd0, s_beats, 3'b000};
      end else if (go) begin
        aw_addr_q <= wr_addr_q;
        aw_len_q  <= 8'(n - 10'd1);
        wleft_q   <= n[5:0];
        st_word_q <= st_word_q;
      end else begin
        aw_addr_q <= aw_addr_q;
        aw_len_q  <= aw_len_q;
        wleft_q   <= wbeat ? (wleft_q - 6'd1) : wleft_q;
        st_word_q <= st_word_q;
      end
      // A started burst with no beat to send: count, and give up at STARVE. Not in a cycle that has a
      // beat after all: WVALID is then up on it, and WDATA must hold until it is taken (AXI4 A3.2.1).
      if ((state == S_DW) && !fifo_valid && !starved_q) dry_q <= dry_q + ST_W'(1);
      else dry_q <= '0;
      starved_q <= starved_q || ((dry_q == ST_W'(STARVE)) && !fifo_valid);
    end
  end

  // Responses, statuses, HEAD and the errors.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      bseq_q     <= '0;
      sq_wp      <= '0;
      sq_rp      <= '0;
      sq_n       <= '0;
      sidx_q     <= '0;
      head_q     <= '0;
      derr_q     <= 1'b0;
      derr_seq_q <= '0;
      last_q     <= 1'b0;
      b_err_q    <= 1'b0;
      halted_q   <= 1'b0;
      err_q      <= ERR_NONE;
      err_idx_q  <= '0;
    end else if (i_clr) begin
      bseq_q     <= '0;
      sq_wp      <= '0;
      sq_rp      <= '0;
      sq_n       <= '0;
      sidx_q     <= '0;
      head_q     <= '0;
      derr_q     <= 1'b0;
      derr_seq_q <= '0;
      last_q     <= 1'b0;
      b_err_q    <= 1'b0;
      halted_q   <= 1'b0;
      err_q      <= ERR_NONE;
      err_idx_q  <= '0;
    end else begin
      bseq_q <= i_bvalid ? (bseq_q + 8'd1) : bseq_q;
      sq_wp  <= sq_push ? (sq_wp + 3'd1) : sq_wp;
      sq_rp  <= s_take ? (sq_rp + 3'd1) : sq_rp;
      sq_n   <= sq_n + {3'd0, sq_push} - {3'd0, s_take};
      sidx_q <= s_take ? (sidx_q + 16'd1) : sidx_q;
      if (i_bvalid && !k_st && (i_bresp != 2'b00) && !derr_q) begin
        derr_q     <= 1'b1;
        derr_seq_q <= bseq_q;
      end else begin
        derr_q     <= derr_q;
        derr_seq_q <= derr_seq_q;
      end
      last_q  <= last_q || (s_take && (s_final != 3'd0));
      b_err_q <= b_err_q || (i_bvalid && k_st && (i_bresp != 2'b00));
      head_q  <= (i_bvalid && k_st && !k_err && !b_err_q && (i_bresp == 2'b00)) ? (head_q + 16'd1) : head_q;
      if (i_bvalid && k_st && !b_err_q && (i_bresp != 2'b00)) begin
        err_q     <= ERR_STATUS;
        err_idx_q <= head_q;
      end else if (s_take && (s_final != 3'd0) && !b_err_q) begin
        err_q     <= {5'd0, s_final};
        err_idx_q <= sidx_q;
      end else begin
        err_q     <= err_q;
        err_idx_q <= err_idx_q;
      end
      halted_q <= halted_q || ((last_q || b_err_q) && port_idle);
    end
  end

  // Counters for BAR0.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      bytes_q <= '0;
      busy_q  <= '0;
    end else if (i_clr) begin
      bytes_q <= '0;
      busy_q  <= '0;
    end else begin
      bytes_q <= sbeat ? (bytes_q + 64'd8) : bytes_q;
      busy_q  <= o_busy ? (busy_q + 64'd1) : busy_q;
    end
  end
endmodule
`default_nettype wire
