// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsDmaC2h: the card-to-host channel of the ss 4 DMA (design 1670, "Data flow" steps 5-6).
// One descriptor at a time: fetch it from the C2H ring (ID_C2H_DESC), check it, fill its buffer
// from the C2H stream in write bursts, and when the buffer is full or the packet ends (TLAST),
// wait for every data write's B response, write the status word (bytes, EOP) and advance HEAD.
// A burst's length is fixed when its AW is sent, so a burst is sent only when all of its beats are
// already in the input FIFO. A packet length queue records the length of every complete packet
// in the FIFO: when the head packet is complete its remaining beats are known and a burst stops
// exactly on its TLAST; when it is not, a burst goes only once a full burst's worth is waiting.
// Constant time: decisions read descriptors, ring registers, TLAST, counts and handshakes only;
// the payload (i_tdata_sec, o_wdata_sec) never reaches a condition.
// Errors as SsDmaH2c: a bad descriptor gets an ERR status and halts; a fetch error halts with no
// status write; a data write error stops new bursts, drains, writes an ERR status and halts; a
// status write error halts. Only i_clr (soft reset) leaves S_HALT.
// o_eop_done (ss 6.B) pulses when a status with EOP has been written, for SsDmaRegs' IRQ_PEND[0].
`default_nettype none
module SsDmaC2h #(
  parameter int unsigned ADDR_W   = 32,
  parameter int unsigned IN_DEPTH = 64,
  parameter int unsigned IN_AW    = 6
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

  localparam bit [3:0] S_IDLE  = 4'd0;
  localparam bit [3:0] S_DAR   = 4'd1;
  localparam bit [3:0] S_DR    = 4'd2;
  localparam bit [3:0] S_DATA  = 4'd3;   // choose the next burst
  localparam bit [3:0] S_DAW   = 4'd4;   // data burst address
  localparam bit [3:0] S_DW    = 4'd5;   // data burst beats
  localparam bit [3:0] S_WAITB = 4'd6;   // the buffer is done: wait for its B responses
  localparam bit [3:0] S_SAW   = 4'd7;
  localparam bit [3:0] S_SW    = 4'd8;
  localparam bit [3:0] S_SB    = 4'd9;
  localparam bit [3:0] S_HALT  = 4'd10;
  localparam int unsigned LQ_DEPTH = 16;   // complete packets the input FIFO may hold

  logic [3:0]        state;
  logic [15:0]       head_q;
  logic [ADDR_W-1:0] slot_addr_q;
  logic [1:0]        dbeat_q;
  logic [63:0]       d_addr_q;
  logic [31:0]       d_len_q;
  logic              ferr_q;
  logic [ADDR_W-1:0] wr_addr_q;       // next buffer address to write
  logic [13:0]       buf_left_q;      // beats of buffer left
  logic [13:0]       nbw_q;           // beats written into this buffer
  logic              eop_q;           // the packet ended in this buffer
  logic              derr_q;
  logic [4:0]        outb_q;          // data bursts awaiting their B
  logic [5:0]        wleft_q;         // beats left in the current burst
  logic [ADDR_W-1:0] aw_addr_q;
  logic [7:0]        aw_len_q;
  logic              st_err_q;
  logic [7:0]        err_q;
  logic [15:0]       err_idx_q;
  logic [63:0]       bytes_q;
  logic [63:0]       busy_q;
  // The packet length queue and the input side's count.
  // Flops, not uSRAM: a length is read one cycle after it is written, and Microchip gives no
  // write-to-read time for a uSRAM (rtl/mlkem/README.md, "Reading a word just written").
  (* syn_ramstyle = "registers" *) logic [23:0] lq_mem [LQ_DEPTH];
  logic [3:0]        lq_wp;
  logic [3:0]        lq_rp;
  logic [4:0]        lq_n;
  logic [23:0]       in_cnt_q;        // beats of the packet arriving now
  logic [23:0]       head_used_q;     // beats of the head packet already written

  logic [15:0]       ring_mask;
  logic [ADDR_W-1:0] slot_addr;
  logic              lq_full;
  logic              in_take;         // a stream beat accepted
  logic              lq_push;
  logic              lq_pop;
  logic              fifo_valid;
  logic              fifo_ready;
  logic [63:0]       fifo_data_sec;
  logic              fifo_last;
  logic [IN_AW:0]    fifo_count;
  logic              known;           // the head packet is complete in the FIFO
  logic [23:0]       head_rem;
  logic [9:0]        limit;
  logic [9:0]        n;
  logic              go;
  logic              wbeat;           // a data beat accepted
  logic              dbeat;
  logic              last_dbeat;
  logic              fetch_bad;
  logic [7:0]        dcode;
  logic              data_b;          // a B response for a data burst
  logic [31:0]       st_word;

  assign ring_mask = (16'd1 << i_ring_log2) - 16'd1;
  assign slot_addr = i_ring_base[ADDR_W-1:0] + ADDR_W'({head_q & ring_mask, 5'b0_0000});
  assign lq_full   = (lq_n == 5'(LQ_DEPTH));
  assign o_tready  = fifo_ready && !lq_full;
  assign in_take   = i_tvalid && o_tready;
  assign lq_push   = in_take && i_tlast;
  assign wbeat     = (state == S_DW) && i_wready;
  assign lq_pop    = wbeat && fifo_last;
  assign known     = (lq_n != 5'd0);
  assign head_rem  = lq_mem[lq_rp] - head_used_q;
  assign limit     = f_burst(wr_addr_q[11:3], buf_left_q);
  assign n         = (known && ({14'd0, limit} > head_rem)) ? head_rem[9:0] : limit;
  assign go = (state == S_DATA) && (buf_left_q != 14'd0) && !eop_q && !derr_q && !i_stop
          && (outb_q < 5'd16) && (known || ({{(9 - IN_AW){1'b0}}, fifo_count} >= limit));
  assign dbeat      = (state == S_DR) && i_rvalid;
  assign last_dbeat = dbeat && i_rlast;
  assign fetch_bad  = ferr_q || (i_rresp != 2'b00);
  assign dcode      = f_check(d_addr_q, d_len_q, ADDR_W);
  assign data_b     = i_bvalid && (state != S_SB);
  assign st_word    = ST_DONE | (st_err_q ? ST_ERR : 32'd0) | (eop_q ? ST_EOP : 32'd0)
                    | {15'd0, nbw_q, 3'b000};

  assign o_arvalid   = (state == S_DAR);
  assign o_araddr    = slot_addr_q;
  assign o_arlen     = 8'd3;
  assign o_rready    = (state == S_DR);
  assign o_awvalid   = (state == S_DAW) || (state == S_SAW);
  assign o_awaddr    = (state == S_SAW) ? (slot_addr_q + ADDR_W'(16)) : aw_addr_q;
  assign o_awlen     = (state == S_SAW) ? 8'd0 : aw_len_q;
  assign o_wvalid    = ((state == S_DW) && fifo_valid) || (state == S_SW);
  // Payload or the (public) status word; the selects are public, the mux is AND-OR.
  assign o_wdata_sec = (fifo_data_sec & {64{state == S_DW}}) | ({32'd0, st_word} & {64{state == S_SW}});
  assign o_wstrb     = (state == S_SW) ? 8'h0F : 8'hFF;
  assign o_wlast     = (state == S_SW) || (wleft_q == 6'd1);
  assign o_bready    = 1'b1;

  assign o_head        = head_q;
  assign o_bytes       = bytes_q;
  assign o_busy_cycles = busy_q;
  assign o_err         = err_q;
  assign o_err_idx     = err_idx_q;
  assign o_busy        = (state != S_IDLE) && (state != S_HALT);
  assign o_halted      = (state == S_HALT);
  assign o_quiet       = (state == S_IDLE) || (state == S_HALT) || ((state == S_DATA) && (outb_q == 5'd0));
  // ss 6.B: IRQ_PEND[0]'s source. The status write's B came back OKAY for a buffer that ended a
  // packet, the cycle HEAD moves past it, so the status is in host memory before the bit sets.
  // Public: state, a handshake, BRESP and the TLAST flag.
  assign o_eop_done    = (state == S_SB) && i_bvalid && (i_bresp == 2'b00) && !st_err_q && eop_q;

  SsDmaFifo #(.DEPTH(IN_DEPTH), .AW(IN_AW)) u_infifo (
    .i_clk(i_clk),
    .i_rst_n(i_rst_n),
    .i_clr(i_clr),
    .i_valid(i_tvalid && !lq_full),
    .o_ready(fifo_ready),
    .i_data_sec(i_tdata_sec),
    .i_last(i_tlast),
    .o_valid(fifo_valid),
    .i_ready(wbeat),
    .o_data_sec(fifo_data_sec),
    .o_last(fifo_last),
    .o_count(fifo_count)
  );

  // The packet length queue: written on a TLAST taken in, read while the head packet drains.
  always_ff @(posedge i_clk) begin
    /* svlint off explicit_if_else */
    if (lq_push) begin
      lq_mem[lq_wp] <= in_cnt_q + 24'd1;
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
    end else if (i_clr) begin
      lq_wp       <= '0;
      lq_rp       <= '0;
      lq_n        <= '0;
      in_cnt_q    <= '0;
      head_used_q <= '0;
    end else begin
      lq_wp    <= lq_push ? (lq_wp + 4'd1) : lq_wp;
      lq_rp    <= lq_pop ? (lq_rp + 4'd1) : lq_rp;
      lq_n     <= lq_n + {4'd0, lq_push} - {4'd0, lq_pop};
      if (in_take) in_cnt_q <= i_tlast ? 24'd0 : (in_cnt_q + 24'd1);
      else in_cnt_q <= in_cnt_q;
      if (wbeat) head_used_q <= fifo_last ? 24'd0 : (head_used_q + 24'd1);
      else head_used_q <= head_used_q;
    end
  end

  // The state machine, the descriptor and the buffer.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      state       <= S_IDLE;
      head_q      <= '0;
      slot_addr_q <= '0;
      dbeat_q     <= '0;
      d_addr_q    <= '0;
      d_len_q     <= '0;
      ferr_q      <= 1'b0;
      wr_addr_q   <= '0;
      buf_left_q  <= '0;
      nbw_q       <= '0;
      eop_q       <= 1'b0;
      wleft_q     <= '0;
      aw_addr_q   <= '0;
      aw_len_q    <= '0;
      st_err_q    <= 1'b0;
      err_q       <= ERR_NONE;
      err_idx_q   <= '0;
    end else if (i_clr) begin
      state       <= S_IDLE;
      head_q      <= '0;
      slot_addr_q <= '0;
      dbeat_q     <= '0;
      d_addr_q    <= '0;
      d_len_q     <= '0;
      ferr_q      <= 1'b0;
      wr_addr_q   <= '0;
      buf_left_q  <= '0;
      nbw_q       <= '0;
      eop_q       <= 1'b0;
      wleft_q     <= '0;
      aw_addr_q   <= '0;
      aw_len_q    <= '0;
      st_err_q    <= 1'b0;
      err_q       <= ERR_NONE;
      err_idx_q   <= '0;
    end else begin
      case (state)
        S_IDLE: begin
          if (i_enable && !i_stop && (head_q != i_tail)) begin
            state       <= S_DAR;
            slot_addr_q <= slot_addr;
            dbeat_q     <= '0;
            ferr_q      <= 1'b0;
            st_err_q    <= 1'b0;
            eop_q       <= 1'b0;
            nbw_q       <= '0;
          end else begin
            state <= S_IDLE;
          end
        end
        S_DAR: begin
          if (i_arready) state <= S_DR;
          else state <= S_DAR;
        end
        S_DR: begin
          if (dbeat) begin
            dbeat_q <= dbeat_q + 2'd1;
            ferr_q  <= fetch_bad;
            if (dbeat_q == 2'd0) d_addr_q <= i_desc_rdata;
            else d_addr_q <= d_addr_q;
            if (dbeat_q == 2'd1) d_len_q <= i_desc_rdata[31:0];
            else d_len_q <= d_len_q;
            if (last_dbeat) begin
              if (fetch_bad) begin
                state     <= S_HALT;
                err_q     <= ERR_FETCH;
                err_idx_q <= head_q;
              end else if (dcode != ERR_NONE) begin
                state     <= S_SAW;
                st_err_q  <= 1'b1;
                err_q     <= dcode;
                err_idx_q <= head_q;
              end else begin
                state      <= S_DATA;
                wr_addr_q  <= d_addr_q[ADDR_W-1:0];
                buf_left_q <= d_len_q[16:3];
              end
            end else begin
              state <= S_DR;
            end
          end else begin
            state <= S_DR;
          end
        end
        S_DATA: begin
          if (go) begin
            state     <= S_DAW;
            aw_addr_q <= wr_addr_q;
            aw_len_q  <= 8'(n - 10'd1);
            wleft_q   <= n[5:0];
          end else if ((buf_left_q == 14'd0) || eop_q || derr_q) begin
            state <= S_WAITB;
          end else begin
            state <= S_DATA;
          end
        end
        S_DAW: begin
          if (i_awready) state <= S_DW;
          else state <= S_DAW;
        end
        S_DW: begin
          if (wbeat) begin
            wleft_q    <= wleft_q - 6'd1;
            wr_addr_q  <= wr_addr_q + ADDR_W'(8);
            buf_left_q <= buf_left_q - 14'd1;
            nbw_q      <= nbw_q + 14'd1;
            eop_q      <= eop_q || fifo_last;
            if (wleft_q == 6'd1) state <= S_DATA;
            else state <= S_DW;
          end else begin
            state <= S_DW;
          end
        end
        S_WAITB: begin
          if ((outb_q == 5'd0) && !data_b) begin
            state <= S_SAW;
            if (derr_q) begin
              st_err_q  <= 1'b1;
              err_q     <= ERR_DATA;
              err_idx_q <= head_q;
            end else begin
              st_err_q <= st_err_q;
            end
          end else begin
            state <= S_WAITB;
          end
        end
        S_SAW: begin
          if (i_awready) state <= S_SW;
          else state <= S_SAW;
        end
        S_SW: begin
          if (i_wready) state <= S_SB;
          else state <= S_SW;
        end
        S_SB: begin
          if (i_bvalid) begin
            if (i_bresp != 2'b00) begin
              state     <= S_HALT;
              err_q     <= ERR_STATUS;
              err_idx_q <= head_q;
            end else if (st_err_q) begin
              state <= S_HALT;
            end else begin
              state  <= S_IDLE;
              head_q <= head_q + 16'd1;
            end
          end else begin
            state <= S_SB;
          end
        end
        S_HALT: begin
          state <= S_HALT;
        end
        default: begin
          state <= S_HALT;
        end
      endcase
    end
  end

  // Data bursts awaiting their B, data errors, and the counters.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      outb_q  <= '0;
      derr_q  <= 1'b0;
      bytes_q <= '0;
      busy_q  <= '0;
    end else if (i_clr) begin
      outb_q  <= '0;
      derr_q  <= 1'b0;
      bytes_q <= '0;
      busy_q  <= '0;
    end else begin
      outb_q  <= outb_q + {4'd0, (wbeat && (wleft_q == 6'd1))} - {4'd0, data_b};
      if ((state == S_IDLE) && i_enable && !i_stop && (head_q != i_tail)) derr_q <= 1'b0;
      else derr_q <= derr_q || (data_b && (i_bresp != 2'b00));
      bytes_q <= wbeat ? (bytes_q + 64'd8) : bytes_q;
      busy_q  <= o_busy ? (busy_q + 64'd1) : busy_q;
    end
  end
endmodule
`default_nettype wire
