// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsDmaH2c: the host-to-card channel of the ss 4 DMA (design 1670, "Data flow" steps 2-4).
// One descriptor at a time: fetch it from the H2C ring (a 4-beat read, ID_H2C_DESC), check it,
// read its buffer in bursts (ID_H2C_DATA) into its own read buffer, stream the beats out with
// TLAST on the last beat of an EOP descriptor, then write the status word back into the slot
// (after every data beat has arrived) and advance HEAD.
// Reads are credit-based: a burst is issued only when the read buffer has room for it on top of
// every beat already in flight, so the R channel is never back-pressured. Up to MAX_RD_OUT bursts
// are in flight on one AXI ID, so they return in order.
// Constant time: every decision reads descriptors, ring registers and handshakes only. Payload is
// i_rdata_sec / o_tdata_sec and never reaches a condition. Descriptor words arrive on i_desc_rdata,
// the public copy SsDmaAxiMux makes (design 1670, "Secrets and constant time").
// Errors: a bad descriptor gets an ERR status and halts the channel; an error response on the
// fetch halts it with no status write; one on a data read stops issuing, drains, writes an ERR
// status and halts; one on the status write halts. Only i_clr (soft reset) leaves S_HALT.
`default_nettype none
module SsDmaH2c #(
  parameter int unsigned ADDR_W     = 32,
  parameter int unsigned MAX_RD_OUT = 4,
  parameter int unsigned BUF_DEPTH  = 128,
  parameter int unsigned BUF_AW     = 7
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
  input  var logic              i_rvalid,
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

  localparam bit [2:0] S_IDLE = 3'd0;
  localparam bit [2:0] S_DAR  = 3'd1;   // descriptor read address
  localparam bit [2:0] S_DR   = 3'd2;   // descriptor beats
  localparam bit [2:0] S_DATA = 3'd3;   // buffer reads
  localparam bit [2:0] S_SAW  = 3'd4;   // status write address
  localparam bit [2:0] S_SW   = 3'd5;   // status write data
  localparam bit [2:0] S_SB   = 3'd6;   // status write response
  localparam bit [2:0] S_HALT = 3'd7;

  logic [2:0]        state;
  logic [15:0]       head_q;
  logic [ADDR_W-1:0] slot_addr_q;     // the descriptor's address in the ring
  logic [1:0]        dbeat_q;
  logic [63:0]       d_addr_q;
  logic [31:0]       d_len_q;
  logic              d_eop_q;
  logic              ferr_q;          // an error response on a descriptor beat
  logic [ADDR_W-1:0] rd_addr_q;       // next buffer address to read
  logic [13:0]       rd_left_q;       // beats not yet requested
  logic [13:0]       rx_left_q;       // beats not yet received
  logic [13:0]       nbeats_q;        // the descriptor's beats
  logic [2:0]        outb_q;          // bursts in flight
  logic [BUF_AW:0]   infl_q;          // beats in flight
  logic              derr_q;          // an error response on a data beat
  logic              st_err_q;        // the status word carries ERR
  logic [7:0]        err_q;
  logic [15:0]       err_idx_q;
  logic [63:0]       bytes_q;
  logic [63:0]       busy_q;
  logic              ar_v_q;
  logic [ADDR_W-1:0] ar_addr_q;
  logic [7:0]        ar_len_q;
  logic [1:0]        ar_id_q;

  logic [15:0]       ring_mask;
  logic [15:0]       slot;
  logic [ADDR_W-1:0] slot_addr;
  logic [9:0]        nb;               // beats in the next data burst
  logic [BUF_AW:0]   buf_count;
  logic [BUF_AW+1:0] free_beats;
  logic              can;              // issue a data burst this cycle
  logic              dbeat;            // a descriptor beat taken
  logic              beat;             // a data beat taken
  logic              last_dbeat;
  logic              fetch_bad;
  logic [7:0]        dcode;
  logic [31:0]       st_word;
  logic              buf_ready;

  assign ring_mask = (16'd1 << i_ring_log2) - 16'd1;
  assign slot      = head_q & ring_mask;
  assign slot_addr = i_ring_base[ADDR_W-1:0] + ADDR_W'({slot, 5'b0_0000});
  assign nb        = f_burst(rd_addr_q[11:3], rd_left_q);
  assign free_beats = (BUF_AW + 2)'(BUF_DEPTH) - {1'b0, buf_count} - {1'b0, infl_q};
  assign can = (state == S_DATA) && !ar_v_q && (rd_left_q != 14'd0) && !derr_q && !i_stop
            && (outb_q < 3'(MAX_RD_OUT)) && (free_beats >= (BUF_AW + 2)'(nb));
  assign dbeat      = (state == S_DR) && i_rvalid;
  assign beat       = (state == S_DATA) && i_rvalid;
  assign last_dbeat = dbeat && i_rlast;
  assign fetch_bad  = ferr_q || (i_rresp != 2'b00);
  assign dcode      = f_check(d_addr_q, d_len_q, ADDR_W);
  assign st_word    = ST_DONE | (st_err_q ? ST_ERR : 32'd0) | (d_eop_q ? ST_EOP : 32'd0)
                    | {15'd0, nbeats_q - rx_left_q, 3'b000};

  assign o_rready  = (state == S_DR) || (state == S_DATA);
  assign o_arvalid = ar_v_q;
  assign o_araddr  = ar_addr_q;
  assign o_arlen   = ar_len_q;
  assign o_arid    = ar_id_q;
  assign o_awvalid = (state == S_SAW);
  assign o_awaddr  = slot_addr_q + ADDR_W'(16);
  assign o_wvalid  = (state == S_SW);
  assign o_wdata   = {32'd0, st_word};
  assign o_wstrb   = 8'h0F;
  assign o_bready  = 1'b1;

  assign o_head        = head_q;
  assign o_bytes       = bytes_q;
  assign o_busy_cycles = busy_q;
  assign o_err         = err_q;
  assign o_err_idx     = err_idx_q;
  assign o_busy        = (state != S_IDLE) && (state != S_HALT);
  assign o_halted      = (state == S_HALT);
  // Quiet in S_DATA only when the FSM stays there: nothing in flight and beats still to request
  // (i_stop holds them back). With rx_left_q == 0 or derr_q it goes to S_SAW on the next edge, so a
  // soft reset landing then would drop AWVALID unaccepted, or leave an AW with no W (PR #48 review).
  assign o_quiet       = (state == S_IDLE) || (state == S_HALT)
                      || ((state == S_DATA) && !ar_v_q && (outb_q == 3'd0) && (rx_left_q != 14'd0) && !derr_q);

  // The read buffer: credit guarantees room for every beat that arrives.
  SsDmaFifo #(.DEPTH(BUF_DEPTH), .AW(BUF_AW)) u_rdbuf (
    .i_clk(i_clk),
    .i_rst_n(i_rst_n),
    .i_clr(i_clr),
    .i_valid(beat),
    .o_ready(buf_ready),
    .i_data_sec(i_rdata_sec),
    .i_last((rx_left_q == 14'd1) && d_eop_q),
    .o_valid(o_tvalid),
    .i_ready(i_tready),
    .o_data_sec(o_tdata_sec),
    .o_last(o_tlast),
    .o_count(buf_count)
  );

  // The state machine and the descriptor.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      state       <= S_IDLE;
      head_q      <= '0;
      slot_addr_q <= '0;
      dbeat_q     <= '0;
      d_addr_q    <= '0;
      d_len_q     <= '0;
      d_eop_q     <= 1'b0;
      ferr_q      <= 1'b0;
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
      d_eop_q     <= 1'b0;
      ferr_q      <= 1'b0;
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
            if (dbeat_q == 2'd1) begin
              d_len_q <= i_desc_rdata[31:0];
              d_eop_q <= i_desc_rdata[32];
            end else begin
              d_len_q <= d_len_q;
              d_eop_q <= d_eop_q;
            end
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
                state <= S_DATA;
              end
            end else begin
              state <= S_DR;
            end
          end else begin
            state <= S_DR;
          end
        end
        S_DATA: begin
          if (!ar_v_q && (outb_q == 3'd0) && ((rx_left_q == 14'd0) || derr_q)) begin
            state <= S_SAW;
            if (derr_q) begin
              st_err_q  <= 1'b1;
              err_q     <= ERR_DATA;
              err_idx_q <= head_q;
            end else begin
              st_err_q <= st_err_q;
            end
          end else begin
            state <= S_DATA;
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

  // The data phase: what is left to request and to receive, and what is in flight.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      rd_addr_q <= '0;
      rd_left_q <= '0;
      rx_left_q <= '0;
      nbeats_q  <= '0;
      outb_q    <= '0;
      infl_q    <= '0;
      derr_q    <= 1'b0;
    end else if (i_clr) begin
      rd_addr_q <= '0;
      rd_left_q <= '0;
      rx_left_q <= '0;
      nbeats_q  <= '0;
      outb_q    <= '0;
      infl_q    <= '0;
      derr_q    <= 1'b0;
    end else if (last_dbeat) begin
      // A good descriptor loads the counts; a bad one loads zero, so its status says 0 bytes.
      rd_addr_q <= d_addr_q[ADDR_W-1:0];
      if (!fetch_bad && (dcode == ERR_NONE)) begin
        rd_left_q <= d_len_q[16:3];
        rx_left_q <= d_len_q[16:3];
        nbeats_q  <= d_len_q[16:3];
      end else begin
        rd_left_q <= '0;
        rx_left_q <= '0;
        nbeats_q  <= '0;
      end
      outb_q <= '0;
      infl_q <= '0;
      derr_q <= 1'b0;
    end else begin
      rd_addr_q <= can ? (rd_addr_q + ADDR_W'({nb, 3'b000})) : rd_addr_q;
      rd_left_q <= can ? (rd_left_q - {4'd0, nb}) : rd_left_q;
      rx_left_q <= beat ? (rx_left_q - 14'd1) : rx_left_q;
      nbeats_q  <= nbeats_q;
      outb_q    <= outb_q + {2'd0, can} - {2'd0, (beat && i_rlast)};
      infl_q    <= infl_q + (can ? (BUF_AW + 1)'(nb) : '0) - {{BUF_AW{1'b0}}, beat};
      derr_q    <= derr_q || (beat && (i_rresp != 2'b00));
    end
  end

  // The AR channel: held until accepted (AXI4 A3.2.1).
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
    end else if ((state == S_IDLE) && i_enable && !i_stop && (head_q != i_tail)) begin
      ar_v_q    <= 1'b1;
      ar_addr_q <= slot_addr;
      ar_len_q  <= 8'd3;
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

  // Counters for BAR0.
  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      bytes_q <= '0;
      busy_q  <= '0;
    end else if (i_clr) begin
      bytes_q <= '0;
      busy_q  <= '0;
    end else begin
      bytes_q <= beat ? (bytes_q + 64'd8) : bytes_q;
      busy_q  <= o_busy ? (busy_q + 64'd1) : busy_q;
    end
  end
endmodule
`default_nettype wire
