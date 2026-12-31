// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ssDmaPkg: constants shared by the ss 4 scatter-gather DMA (design 1670, "Register map" and
// "Descriptor and ring format"; design 1765 for v3's interrupt registers; design 1828 for v4's
// interrupt hold-off and ERR_STARVED): the descriptor layout,
// status bits, error codes, register word indices, AXI IDs, and the burst-size rule. The UVM
// register model (plan 4.A, gate part) and the host tool (plan 4.B) take their offsets from here.
`default_nettype none
package ssDmaPkg;
  // Beats are 64 bits; every length and address is a multiple of 8 bytes (design 1670).
  localparam int unsigned BEAT_BYTES = 8;
  localparam int unsigned DESC_BYTES = 32;
  localparam int unsigned MAX_LEN = 65536;          // bytes per descriptor
  localparam int unsigned MAX_BURST_BEATS = 32;     // 256 bytes, a typical PCIe max payload

  // AXI IDs on the DMA port (low two bits; the rest are zero). Reads: one per purpose, so
  // SsDmaAxiMux routes R beats by ID alone. Writes: one per channel.
  localparam bit [1:0] ID_H2C_DESC = 2'd0;
  localparam bit [1:0] ID_H2C_DATA = 2'd1;
  localparam bit [1:0] ID_C2H_DESC = 2'd2;
  localparam bit [1:0] WID_H2C     = 2'd0;
  localparam bit [1:0] WID_C2H     = 2'd1;

  // Status word (descriptor bytes 0x10-0x13), written by the card.
  localparam bit [31:0] ST_DONE = 32'h8000_0000;
  localparam bit [31:0] ST_ERR  = 32'h4000_0000;
  localparam bit [31:0] ST_EOP  = 32'h2000_0000;

  // ERR register codes.
  localparam bit [7:0] ERR_NONE   = 8'd0;
  localparam bit [7:0] ERR_LEN    = 8'd1;   // length 0, over 65536, or not a multiple of 8
  localparam bit [7:0] ERR_ADDR   = 8'd2;   // address not 8-aligned or above the AXI address space
  localparam bit [7:0] ERR_FETCH  = 8'd3;   // error response on the descriptor read
  localparam bit [7:0] ERR_DATA   = 8'd4;   // error response on a data read or write
  localparam bit [7:0] ERR_STATUS = 8'd5;   // error response on the status write
  localparam bit [7:0] ERR_STARVED = 8'd6;  // C2H finished a burst with zeros: its data never came (v4)

  // BAR0 word indices (byte offset / 8). Channel blocks: H2C at 0x100, C2H at 0x200.
  localparam bit [8:0] R_ID      = 9'h000;  // 0x000
  localparam bit [8:0] R_SCRATCH = 9'h001;  // 0x008
  localparam bit [8:0] R_LINK    = 9'h002;  // 0x010
  localparam bit [8:0] R_CTRL    = 9'h004;  // 0x020
  localparam bit [8:0] R_STATUS  = 9'h005;  // 0x028
  localparam bit [8:0] R_CYCLES  = 9'h006;  // 0x030
  localparam bit [8:0] R_IRQ_EN   = 9'h007;  // 0x038 (v3, ss 6.B)
  localparam bit [8:0] R_IRQ_PEND = 9'h008;  // 0x040 (v3, ss 6.B)
  localparam bit [8:0] R_IRQ_HOLD = 9'h009;  // 0x048 (v4, ss 7.C): [9:0] microseconds
  // The engine cluster (v4, ss 7.D; design 1828, "Registers"). ENG_COUNT is 0 when the image has none, and then
  // the others read 0 too. Bit or byte k is engine k. ENG_JOBS is eight registers, 0x340 to 0x378.
  localparam bit [8:0] R_ENG_COUNT  = 9'h060;  // 0x300: engines in this image
  localparam bit [8:0] R_ENG_EN     = 9'h061;  // 0x308: RW, 1 = takes new jobs; survives the soft reset
  localparam bit [8:0] R_ENG_STATUS = 9'h062;  // 0x310: [7:0] busy, [15:8] off after three deadlines in a row
  localparam bit [8:0] R_ENG_RESET  = 9'h063;  // 0x318: write 1 to reset; reads 0
  localparam bit [8:0] R_ENG_FAULTS = 9'h064;  // 0x320: a byte each: deadlines passed, saturating
  localparam bit [8:0] R_ENG_JOBS   = 9'h068;  // 0x340: [31:0] answers computed since the soft reset
  localparam bit [5:0] R_H2C_BLK = 6'h04;   // index[8:3] of 0x100-0x13F
  localparam bit [5:0] R_C2H_BLK = 6'h08;   // index[8:3] of 0x200-0x23F
  localparam bit [2:0] C_BASE    = 3'd0;    // +0x00 RING_BASE
  localparam bit [2:0] C_LOG2    = 3'd1;    // +0x08 RING_LOG2
  localparam bit [2:0] C_TAIL    = 3'd2;    // +0x10 TAIL
  localparam bit [2:0] C_HEAD    = 3'd3;    // +0x18 HEAD
  localparam bit [2:0] C_BYTES   = 3'd4;    // +0x20 BYTES
  localparam bit [2:0] C_BUSY    = 3'd5;    // +0x28 BUSY_CYCLES
  localparam bit [2:0] C_ERR     = 3'd6;    // +0x30 ERR
  // IRQ_EN and IRQ_PEND bits (v3, ss 6.B; design 1765, "Completion interrupts in the DMA").
  localparam bit [1:0] IRQ_C2H  = 2'b01;    // [0] C2H wrote a status with EOP
  localparam bit [1:0] IRQ_HALT = 2'b10;    // [1] a channel halted
  localparam bit [63:0] ID_VALUE = 64'h5353_5043_0000_0004;  // "SSPC", version 4 (IRQ_HOLD)

  // What SsCluster tells SsDmaRegs. All zero where there is no cluster.
  typedef struct packed {
    logic [3:0]       count;
    logic [7:0]       busy;
    logic [7:0]       off;
    logic [7:0][7:0]  faults;
    logic [7:0][31:0] jobs;
  } eng_t;

  // Beats in the next burst: the beats left, capped at MAX_BURST_BEATS and at the 4 KiB boundary
  // (AXI4 forbids crossing it). addr_w is the address's bits [11:3]. Public inputs only.
  function automatic logic [9:0] f_burst(input logic [8:0] addr_w, input logic [13:0] left);
    logic [9:0] to4k;
    logic [13:0] n;
    to4k = 10'd512 - {1'b0, addr_w};
    n = left;
    if (n > 14'(MAX_BURST_BEATS)) n = 14'(MAX_BURST_BEATS);
    else n = n;
    if (n > {4'd0, to4k}) n = {4'd0, to4k};
    else n = n;
    f_burst = n[9:0];
  endfunction

  // A descriptor's checks: the error code, ERR_NONE when it is good. ADDR_BITS is the AXI
  // address width; any address bit at or above it is an error, for the buffer's first byte and for
  // its last (a buffer may not run past 2^ADDR_BITS and wrap to address 0).
  function automatic logic [7:0] f_check(input logic [63:0] addr, input logic [31:0] len,
                                        input int unsigned addr_bits);
    logic [63:0] hi_mask;
    logic [63:0] last;
    hi_mask = (addr_bits >= 64) ? 64'd0 : ~((64'd1 << addr_bits) - 64'd1);
    last    = addr + {32'd0, len} - 64'd1;
    if (len == 32'd0 || len > 32'(MAX_LEN) || len[2:0] != 3'd0) f_check = ERR_LEN;
    else if (addr[2:0] != 3'd0 || (addr & hi_mask) != 64'd0 || (last & hi_mask) != 64'd0) f_check = ERR_ADDR;
    else f_check = ERR_NONE;
  endfunction
endpackage
`default_nettype wire
