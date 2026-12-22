// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsPcieAxiResp: the minimal AXI4 slave behind PF_PCIE's BAR in the env 2.B
// regeneration build (design 1537, "PF_PCIE regeneration"). Ours. It keeps the PCIe
// user side alive through synthesis and gives ss 4 something to read on enumeration:
//   0x000  ID       read-only   0x5353_5043_0000_0001 ("SSPC", version 1)
//   0x008  SCRATCH  read/write  byte strobes honoured
//   other           reads 0; writes accepted and dropped
// Only address bits [11:3] decode, so the 4 KiB window aliases across the BAR. Every
// response is OKAY. INCR and FIXED bursts are honoured; WRAP is treated as INCR
// (PF_PCIE's master issues INCR). One write and one read burst in flight at a time.
// DATA_W must be at least 64. No secrets pass through it (not engine RTL).
`default_nettype none
module SsPcieAxiResp #(
  parameter int unsigned ADDR_W = 32,
  parameter int unsigned DATA_W = 64,
  parameter int unsigned ID_W   = 4
) (
  input  var logic                i_clk,
  input  var logic                i_rst_n,
  input  var logic                i_awvalid,
  output var logic                o_awready,
  input  var logic [ID_W-1:0]     i_awid,
  input  var logic [ADDR_W-1:0]   i_awaddr,
  input  var logic [7:0]          i_awlen,     // unused: the write burst ends on WLAST
  input  var logic [2:0]          i_awsize,
  input  var logic [1:0]          i_awburst,
  input  var logic                i_wvalid,
  output var logic                o_wready,
  input  var logic [DATA_W-1:0]   i_wdata,
  input  var logic [DATA_W/8-1:0] i_wstrb,
  input  var logic                i_wlast,
  output var logic                o_bvalid,
  input  var logic                i_bready,
  output var logic [ID_W-1:0]     o_bid,
  output var logic [1:0]          o_bresp,
  input  var logic                i_arvalid,
  output var logic                o_arready,
  input  var logic [ID_W-1:0]     i_arid,
  input  var logic [ADDR_W-1:0]   i_araddr,
  input  var logic [7:0]          i_arlen,
  input  var logic [2:0]          i_arsize,
  input  var logic [1:0]          i_arburst,
  output var logic                o_rvalid,
  input  var logic                i_rready,
  output var logic [ID_W-1:0]     o_rid,
  output var logic [DATA_W-1:0]   o_rdata,
  output var logic [1:0]          o_rresp,
  output var logic                o_rlast
);
  localparam bit [63:0] ID_VALUE = 64'h5353_5043_0000_0001;
  localparam bit [1:0] RESP_OKAY = 2'b00;
  localparam bit [1:0] BURST_FIXED = 2'b00;
  localparam bit [8:0] IDX_ID = 9'd0;
  localparam bit [8:0] IDX_SCRATCH = 9'd1;
  localparam bit [1:0] W_ADDR = 2'd0;
  localparam bit [1:0] W_DATA = 2'd1;
  localparam bit [1:0] W_RESP = 2'd2;
  localparam bit R_ADDR = 1'b0;
  localparam bit R_DATA = 1'b1;

  logic [DATA_W-1:0] scratch;

  // The word at index idx (address bits [11:3]).
  function automatic logic [DATA_W-1:0] f_read(input logic [8:0] idx, input logic [DATA_W-1:0] scr);
    case (idx)
      IDX_ID:      f_read = DATA_W'(ID_VALUE);
      IDX_SCRATCH: f_read = scr;
      default:     f_read = '0;
    endcase
  endfunction

  // The next beat's address: +2^size for INCR (and WRAP), unchanged for FIXED.
  function automatic logic [ADDR_W-1:0] f_next(
    input logic [ADDR_W-1:0] a, input logic [2:0] size, input logic [1:0] burst
  );
    if (burst == BURST_FIXED) f_next = a;
    else f_next = a + (ADDR_W'(1) << size);
  endfunction

  // WSTRB widened to a bit mask: byte b of the word is written when strobe b is set.
  function automatic logic [DATA_W-1:0] f_mask(input logic [DATA_W/8-1:0] strb);
    for (int b = 0; b < DATA_W / 8; b++) f_mask[8*b +: 8] = {8{strb[b]}};
  endfunction

  logic [DATA_W-1:0] wmask;
  assign wmask = f_mask(i_wstrb);

  // ── write channel ──────────────────────────────────────────────────────────
  logic [1:0]        wstate;
  logic [ADDR_W-1:0] waddr;
  logic [2:0]        wsize;
  logic [1:0]        wburst;

  assign o_awready = (wstate == W_ADDR);
  assign o_wready  = (wstate == W_DATA);
  assign o_bvalid  = (wstate == W_RESP);
  assign o_bresp   = RESP_OKAY;

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      wstate  <= W_ADDR;
      waddr   <= '0;
      wsize   <= '0;
      wburst  <= '0;
      o_bid   <= '0;
      scratch <= '0;
    end else begin
      case (wstate)
        W_ADDR: begin
          if (i_awvalid) begin
            wstate <= W_DATA;
            waddr  <= i_awaddr;
            wsize  <= i_awsize;
            wburst <= i_awburst;
            o_bid  <= i_awid;
          end else begin
            wstate <= W_ADDR;
          end
        end
        W_DATA: begin
          if (i_wvalid) begin
            if (waddr[11:3] == IDX_SCRATCH) scratch <= (scratch & ~wmask) | (i_wdata & wmask);
            else scratch <= scratch;
            waddr <= f_next(waddr, wsize, wburst);
            if (i_wlast) wstate <= W_RESP;
            else wstate <= W_DATA;
          end else begin
            wstate <= W_DATA;
          end
        end
        W_RESP: begin
          if (i_bready) wstate <= W_ADDR;
          else wstate <= W_RESP;
        end
        default: wstate <= W_ADDR;
      endcase
    end
  end

  // ── read channel ───────────────────────────────────────────────────────────
  logic              rstate;
  logic [ADDR_W-1:0] raddr;
  logic [2:0]        rsize;
  logic [1:0]        rburst;
  logic [7:0]        rleft;    // beats left after the one on the bus

  assign o_arready = (rstate == R_ADDR);
  assign o_rvalid  = (rstate == R_DATA);
  assign o_rdata   = f_read(raddr[11:3], scratch);
  assign o_rresp   = RESP_OKAY;
  assign o_rlast   = (rleft == 8'd0);

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      rstate <= R_ADDR;
      raddr  <= '0;
      rsize  <= '0;
      rburst <= '0;
      rleft  <= '0;
      o_rid  <= '0;
    end else begin
      case (rstate)
        R_ADDR: begin
          if (i_arvalid) begin
            rstate <= R_DATA;
            raddr  <= i_araddr;
            rsize  <= i_arsize;
            rburst <= i_arburst;
            rleft  <= i_arlen;
            o_rid  <= i_arid;
          end else begin
            rstate <= R_ADDR;
          end
        end
        R_DATA: begin
          if (i_rready) begin
            if (rleft == 8'd0) rstate <= R_ADDR;
            else rstate <= R_DATA;
            raddr <= f_next(raddr, rsize, rburst);
            rleft <= rleft - 8'd1;
          end else begin
            rstate <= R_DATA;
          end
        end
        default: rstate <= R_ADDR;
      endcase
    end
  end
endmodule
`default_nettype wire
