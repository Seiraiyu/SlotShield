// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsDmaH2c: the host-to-card channel of the DMA (design 1670, "Data flow" steps 2-4; reading ahead:
// ss 7.C, design 1828, "DMA and driver path"). Four steps work on different descriptors at once:
//   1. SsDmaFetch reads descriptors ahead and checks them.
//   2. The reader takes one at a time and asks for its buffer in bursts (ID_H2C_DATA). It goes on to
//      the next without waiting for the data, so MAX_RD_OUT bursts stay in flight across packets.
//   3. The receiver counts the beats, which come back in order (one AXI ID), into the read buffer,
//      with TLAST on the last beat of an EOP descriptor. The stream leaves from there.
//   4. The status writer writes a descriptor's status word once all its data has arrived, and HEAD
//      moves on when that write's response comes back. Status writes don't wait for each other.
// Reads are credit-based: a burst is issued only when the read buffer has room for it on top of
// every beat already in flight, so the R channel is never back-pressured.
// Constant time: every decision reads descriptors, ring registers and handshakes only. Payload is
// i_rdata_sec / o_tdata_sec and never reaches a condition. Descriptor words arrive on i_desc_rdata,
// the public copy SsDmaAxiMux makes (design 1670, "Secrets and constant time").
// Errors take their turn in ring order: every descriptor before the bad one finishes normally, and
// none after it gets a status. A bad descriptor, or an error response on its data, gets an ERR
// status and halts the channel. An error response on its fetch halts it with no status write. One on
// a status write halts it too; a later status may be in memory by then, but HEAD stays at the failed
// one. After a data error no beat enters the stream, so a request with bad data is never complete.
// Halted means nothing is owed on the AXI port. Only i_clr (soft reset) leaves it.
`default_nettype none
module SsDmaH2c #(
  parameter int unsigned ADDR_W     = 32,
  parameter int unsigned MAX_RD_OUT = 4,
  parameter int unsigned BUF_DEPTH  = 256,
  parameter int unsigned BUF_AW     = 8
) (
  input  var logic              i_clk,
  input  var logic              i_rst_n,
  input  var logic              i_clr,         // soft reset: back to power-on state
  input  var logic              i_stop,        // soft reset pending: start nothing new
  // From SsDmaRegs.
  input  var logic              i_enable,
  input  var logic [63:0]       i_ring_base,
  input  var logic [3:0]        i_ring_log2,
  input  var logic [15:0]       i_tail,
  // To SsDmaRegs.
  output var logic [15:0]       o_head,
  output var logic [63:0]       o_bytes,
  output var logic [63:0]       o_busy_cycles,
  output var logic [7:0]        o_err,
  output var logic [15:0]       o_err_idx,
  output var logic              o_busy,
  output var logic              o_halted,
  output var logic              o_quiet,       // nothing outstanding on the AXI port
  // AXI read address and data, through SsDmaAxiMux.
  output var logic              o_arvalid,
  input  var logic              i_arready,
  output var logic [1:0]        o_arid,        // ID_H2C_DESC or ID_H2C_DATA
  output var logic [ADDR_W-1:0] o_araddr,
  output var logic [7:0]        o_arlen,
  input  var logic              i_rvalid,      // a data beat (ID_H2C_DATA)
  input  var logic              i_desc_rvalid, // a descriptor beat (ID_H2C_DESC)
  output var logic              o_rready,
  input  var logic [63:0]       i_rdata_sec,
  input  var logic [63:0]       i_desc_rdata,
  input  var logic [1:0]        i_rresp,
  input  var logic              i_rlast,
  // AXI write, for the status word only.
  output var logic              o_awvalid,
  input  var logic              i_awready,
  output var logic [ADDR_W-1:0] o_awaddr,
  output var logic              o_wvalid,
  input  var logic              i_wready,
  output var logic [63:0]       o_wdata,
  output var logic [7:0]        o_wstrb,
  input  var logic              i_bvalid,
  output var logic              o_bready,
  input  var logic [1:0]        i_bresp,
  // The H2C stream (to the loopback FIFO in ss 4, to the engine from ss 5).
  output var logic              o_tvalid,
  input  var logic              i_tready,
  output var logic [63:0]       o_tdata_sec,
  output var logic              o_tlast
);
  import ssDmaPkg::*;

  localparam bit [1:0] S_IDLE = 2'd0;
  localparam bit [1:0] S_SAW  = 2'd1;   // status write address
  localparam bit [1:0] S_SW   = 2'd2;   // status write data
  localparam bit [3:0] N_MAX  = 4'd8;   // descriptors being read or due a status; status writes out

  // 1. Descriptors, read ahead.
  logic              ok;              // no error has taken its turn and no soft reset is pending
  logic              f_req;
  logic [ADDR_W-1:0] f_req_addr;
  logic [7:0]        f_req_len;
  logic              f_valid;
  logic              f_take;
  logic [ADDR_W-1:0] f_addr;
  logic [13:0]       f_beats;
  logic              f_eop;
  logic [2:0]        f_code;
  logic              f_quiet;
  // 2. The reader.
  logic              rd_stop_q;       // a bad descriptor was taken: take nothing after it
  logic [ADDR_W-1:0] rd_addr_q;       // next buffer address to read
  logic [13:0]       rd_left_q;       // beats of this descriptor not yet requested
  logic [2:0]        outb_q;          // data bursts in flight
  logic [BUF_AW:0]   infl_q;          // data beats in flight
  logic              ar_v_q;
  logic [ADDR_W-1:0] ar_addr_q;
  logic [7:0]        ar_len_q;
  logic [1:0]        ar_id_q;
  logic [9:0]        nb;              // beats in the next data burst
  logic [BUF_AW:0]   buf_count;
  logic [BUF_AW+1:0] free_beats;
  logic              can;             // issue a data burst this cycle
  // 3. The receiver. Its queue holds the descriptors whose data is due, in ring order. Both queues
  // are flops, not uSRAM: an entry can be read the cycle after it is written.
  (* syn_ramstyle = "registers" *) logic [17:0] rq_mem [8];   // {beats, eop, code}
  logic [2:0]        rq_wp;
  logic [2:0]        rq_rp;
  logic [3:0]        rq_n;
  logic [13:0]       r_beats;
  logic              r_eop;
  logic [2:0]        r_code;
  logic [13:0]       rx_q;            // beats of the oldest descriptor received
  logic              derr_q;          // an error response on a data beat
  logic              fin_q;           // that error is in the status queue: nothing follows it
  logic              beat;            // a good data beat, into the read buffer
  logic              rx_last;         // this beat is the oldest descriptor's last
  logic              r_done;          // the oldest descriptor goes to the status queue
  logic              buf_ready;
  // 4. The status writer.
  (* syn_ramstyle = "registers" *) logic [17:0] sq_mem [8];   // {beats, eop, code}
  logic [2:0]        sq_wp;
  logic [2:0]        sq_rp;
  logic [3:0]        sq_n;
  logic [13:0]       s_beats;
  logic              s_eop;
  logic [2:0]        s_code;
  logic              s_take;          // the oldest due status takes its turn
  logic              s_write;         // ... with a write (all but ERR_FETCH)
  logic [1:0]        state;
  logic [15:0]       sidx_q;          // the next descriptor due a status
  logic [15:0]       head_q;          // the next one whose status write isn't answered
  logic [ADDR_W-1:0] st_addr_q;
  logic [31:0]       st_word_q;
  logic [3:0]        b_out_q;         // status writes started, B not back
  logic              last_q;          // an error took its turn: no status after it
  logic              st_err_q;        // the last status written carries ERR
  logic              b_err_q;         // a status write failed: HEAD stays
  logic              halted_q;
  logic [7:0]        err_q;
  logic [15:0]       err_idx_q;
  logic [63:0]       bytes_q;
  logic [63:0]       busy_q;
  logic [15:0]       ring_mask;
  logic              port_idle;       // nothing asked for or owed on the AXI port

  assign ok = !i_stop && !last_q && !b_err_q;

  SsDmaFetch #(.ADDR_W(ADDR_W)) u_fetch (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clr(i_clr),
    .i_run(i_enable && ok && !rd_stop_q && !derr_q),
    .i_ring_base(i_ring_base), .i_ring_log2(i_ring_log2), .i_tail(i_tail),
    .o_req(f_req), .i_gnt(!ar_v_q), .o_req_addr(f_req_addr), .o_req_len(f_req_len),
    .i_rvalid(i_desc_rvalid), .i_desc_rdata(i_desc_rdata), .i_rresp(i_rresp), .i_rlast(i_rlast),
    .o_valid(f_valid), .i_ready(f_take), .o_addr(f_addr), .o_beats(f_beats), .o_eop(f_eop),
    .o_code(f_code), .o_quiet(f_quiet)
  );

  // Both queues together never hold more than eight, so moving one to the status queue always works.
  assign f_take = f_valid && ok && !rd_stop_q && !derr_q && (rd_left_q == 14'd0) && ((rq_n + sq_n) < N_MAX);
  assign nb     = f_burst(rd_addr_q[11:3], rd_left_q);
  assign free_beats = (BUF_AW + 2)'(BUF_DEPTH) - {1'b0, buf_count} - {1'b0, infl_q};
  assign can    = ok && !derr_q && !ar_v_q && !f_req && (rd_left_q != 14'd0)
                && (outb_q < 3'(MAX_RD_OUT)) && (free_beats >= (BUF_AW + 2)'(nb));

  assign {r_beats, r_eop, r_code} = rq_mem[rq_rp];
  assign beat    = i_rvalid && !derr_q && (i_rresp == 2'b00);
  assign rx_last = (rx_q + 14'd1) == r_beats;
  // Done: a bad descriptor at once, a good one with its last beat, and one with a data error when
  // every beat in flight has drained.
  assign r_done  = (rq_n != 4'd0) && !fin_q
                && (derr_q ? (infl_q == '0) : ((r_code != 3'd0) || (beat && rx_last)));

  assign {s_beats, s_eop, s_code} = sq_mem[sq_rp];
  assign s_take  = (state == S_IDLE) && ok && (sq_n != 4'd0) && (b_out_q < N_MAX);
  assign s_write = s_take && (s_code != ERR_FETCH[2:0]);

  assign ring_mask = (16'd1 << i_ring_log2) - 16'd1;
  assign port_idle = f_quiet && !ar_v_q && (infl_q == '0) && (state == S_IDLE) && (b_out_q == 4'd0);

  assign o_rready  = 1'b1;               // credit and the fetch queue's room cover every beat
  assign o_arvalid = ar_v_q;
  assign o_araddr  = ar_addr_q;
  assign o_arlen   = ar_len_q;
  assign o_arid    = ar_id_q;
  assign o_awvalid = (state == S_SAW);
  assign o_awaddr  = st_addr_q;
  assign o_wvalid  = (state == S_SW);
  assign o_wdata   = {32'd0, st_word_q};
  assign o_wstrb   = 8'h0F;
  assign o_bready  = 1'b1;

  assign o_head        = head_q;
  assign o_bytes       = bytes_q;
  assign o_busy_cycles = busy_q;
  assign o_err         = err_q;
  assign o_err_idx     = err_idx_q;
  assign o_busy        = !halted_q && (f_valid || (rq_n != 4'd0) || (sq_n != 4'd0) || !port_idle);
  assign o_halted      = halted_q;
  // Under i_stop nothing new starts (ok is low), so once the port is idle it stays so.
  assign o_quiet       = port_idle;

  // The read buffer: credit guarantees room for every beat that arrives.
  SsDmaFifo #(.DEPTH(BUF_DEPTH), .AW(BUF_AW)) u_rdbuf (
    .i_clk(i_clk),
    .i_rst_n(i_rst_n),
    .i_clr(i_clr),
    .i_valid(beat),
    .o_ready(buf_ready),
    .i_data_sec(i_rdata_sec),
    .i_last(rx_last && r_eop),
    .o_valid(o_tvalid),
    .i_ready(i_tready),
    .o_data_sec(o_tdata_sec),
    .o_last(o_tlast),
    .o_count(buf_count)
  );

  // The two queues' memories.
  always_ff @(posedge i_clk) begin
    /* svlint off explicit_if_else */
    if (f_take) begin
      rq_mem[rq_wp] <= {f_beats, f_eop, f_code};
    end
    if (r_done) begin
      sq_mem[sq_wp] <= {rx_q + (derr_q ? 14'd0 : {13'd0, beat}), r_eop, derr_q ? ERR_DATA[2:0] : r_code};
    end
    /* svlint on explicit_if_else */
  end

  // The reader and the receiver.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      rd_stop_q <= 1'b0;
      rd_addr_q <= '0;
      rd_left_q <= '0;
      outb_q    <= '0;
      infl_q    <= '0;
      rq_wp     <= '0;
      rq_rp     <= '0;
      rq_n      <= '0;
      rx_q      <= '0;
      derr_q    <= 1'b0;
      fin_q     <= 1'b0;
    end else if (i_clr) begin
      rd_stop_q <= 1'b0;
      rd_addr_q <= '0;
      rd_left_q <= '0;
      outb_q    <= '0;
      infl_q    <= '0;
      rq_wp     <= '0;
      rq_rp     <= '0;
      rq_n      <= '0;
      rx_q      <= '0;
      derr_q    <= 1'b0;
      fin_q     <= 1'b0;
    end else begin
      rd_stop_q <= rd_stop_q || (f_take && (f_code != 3'd0));
      if (f_take) begin
        rd_addr_q <= f_addr;
        rd_left_q <= f_beats;
      end else if (can) begin
        rd_addr_q <= rd_addr_q + ADDR_W'({nb, 3'b000});
        rd_left_q <= rd_left_q - {4'd0, nb};
      end else begin
        rd_addr_q <= rd_addr_q;
        rd_left_q <= rd_left_q;
      end
      outb_q <= outb_q + {2'd0, can} - {2'd0, (i_rvalid && i_rlast)};
      infl_q <= infl_q + (can ? (BUF_AW + 1)'(nb) : '0) - {{BUF_AW{1'b0}}, i_rvalid};
      rq_wp  <= f_take ? (rq_wp + 3'd1) : rq_wp;
      rq_rp  <= r_done ? (rq_rp + 3'd1) : rq_rp;
      rq_n   <= rq_n + {3'd0, f_take} - {3'd0, r_done};
      // The next descriptor's beats after an error aren't counted: rx_q stops at r_beats.
      if (r_done) rx_q <= '0;
      else if (i_rvalid && (rx_q != r_beats)) rx_q <= rx_q + 14'd1;
      else rx_q <= rx_q;
      derr_q <= derr_q || (i_rvalid && (i_rresp != 2'b00));
      fin_q  <= fin_q || (r_done && (derr_q || (r_code != 3'd0)));
    end
  end

  // The AR channel: held until accepted (AXI4 A3.2.1). A descriptor batch goes before data.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      ar_v_q    <= 1'b0;
      ar_addr_q <= '0;
      ar_len_q  <= '0;
      ar_id_q   <= '0;
    end else if (i_clr) begin
      ar_v_q    <= 1'b0;
      ar_addr_q <= '0;
      ar_len_q  <= '0;
      ar_id_q   <= '0;
    end else if (ar_v_q) begin
      ar_v_q    <= !i_arready;
      ar_addr_q <= ar_addr_q;
      ar_len_q  <= ar_len_q;
      ar_id_q   <= ar_id_q;
    end else if (f_req) begin
      ar_v_q    <= 1'b1;
      ar_addr_q <= f_req_addr;
      ar_len_q  <= f_req_len;
      ar_id_q   <= ID_H2C_DESC;
    end else if (can) begin
      ar_v_q    <= 1'b1;
      ar_addr_q <= rd_addr_q;
      ar_len_q  <= 8'(nb - 10'd1);
      ar_id_q   <= ID_H2C_DATA;
    end else begin
      ar_v_q    <= 1'b0;
      ar_addr_q <= ar_addr_q;
      ar_len_q  <= ar_len_q;
      ar_id_q   <= ar_id_q;
    end
  end

  // The status writer, HEAD and the errors.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      state     <= S_IDLE;
      sq_wp     <= '0;
      sq_rp     <= '0;
      sq_n      <= '0;
      sidx_q    <= '0;
      head_q    <= '0;
      st_addr_q <= '0;
      st_word_q <= '0;
      b_out_q   <= '0;
      last_q    <= 1'b0;
      st_err_q  <= 1'b0;
      b_err_q   <= 1'b0;
      halted_q  <= 1'b0;
      err_q     <= ERR_NONE;
      err_idx_q <= '0;
    end else if (i_clr) begin
      state     <= S_IDLE;
      sq_wp     <= '0;
      sq_rp     <= '0;
      sq_n      <= '0;
      sidx_q    <= '0;
      head_q    <= '0;
      st_addr_q <= '0;
      st_word_q <= '0;
      b_out_q   <= '0;
      last_q    <= 1'b0;
      st_err_q  <= 1'b0;
      b_err_q   <= 1'b0;
      halted_q  <= 1'b0;
      err_q     <= ERR_NONE;
      err_idx_q <= '0;
    end else begin
      case (state)
        S_IDLE:  state <= s_write ? S_SAW : S_IDLE;
        S_SAW:   state <= i_awready ? S_SW : S_SAW;
        S_SW:    state <= i_wready ? S_IDLE : S_SW;
        default: state <= S_IDLE;
      endcase
      sq_wp   <= r_done ? (sq_wp + 3'd1) : sq_wp;
      sq_rp   <= s_take ? (sq_rp + 3'd1) : sq_rp;
      sq_n    <= sq_n + {3'd0, r_done} - {3'd0, s_take};
      sidx_q  <= s_take ? (sidx_q + 16'd1) : sidx_q;
      b_out_q <= b_out_q + {3'd0, s_write} - {3'd0, i_bvalid};
      if (s_write) begin
        st_addr_q <= i_ring_base[ADDR_W-1:0] + ADDR_W'({sidx_q & ring_mask, 5'b1_0000});
        st_word_q <= ST_DONE | ((s_code != 3'd0) ? ST_ERR : 32'd0) | (s_eop ? ST_EOP : 32'd0)
                    | {15'd0, s_beats, 3'b000};
        st_err_q  <= (s_code != 3'd0);
      end else begin
        st_addr_q <= st_addr_q;
        st_word_q <= st_word_q;
        st_err_q  <= st_err_q;
      end
      last_q  <= last_q || (s_take && (s_code != 3'd0));
      b_err_q <= b_err_q || (i_bvalid && (i_bresp != 2'b00));
      // HEAD passes every status written well; the ERR status, always the last, isn't passed.
      if (i_bvalid && !b_err_q && (i_bresp == 2'b00) && !(st_err_q && (b_out_q == 4'd1))) begin
        head_q <= head_q + ((head_q == 16'd5) ? 16'd2 : 16'd1);
      end else begin
        head_q <= head_q;
      end
      if (i_bvalid && !b_err_q && (i_bresp != 2'b00)) begin
        err_q     <= ERR_STATUS;
        err_idx_q <= head_q;
      end else if (s_take && (s_code != 3'd0) && !b_err_q) begin
        err_q     <= {5'd0, s_code};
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
      bytes_q <= i_rvalid ? (bytes_q + 64'd8) : bytes_q;
      busy_q  <= o_busy ? (busy_q + 64'd1) : busy_q;
    end
  end
endmodule
`default_nettype wire
