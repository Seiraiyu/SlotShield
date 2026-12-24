// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_axi4_sva: AXI4 protocol checks for one port (plan 4.A; design 1670, "Testing approach").
// Ours, written from the AMBA AXI4 specification (ARM IHI 0022): handshake stability (A3.2.1),
// no burst crossing 4 KiB (A3.4.1), WLAST and RLAST on the right beat (A3.4.1), burst length and
// size limits, and the number of reads in flight. Assumes the responder returns reads in order,
// which this bench's responders do (the DMA's IDs are in-order by design; SsDmaRegs serves one
// burst at a time). Every check reports through $error (RyuSimAlt #888) and counts an error in
// ss_tb_pkg so the run's TB_RESULT goes red as well.
module ss_axi4_sva #(
  parameter int unsigned ID_W       = 4,
  parameter int unsigned MAX_BEATS  = 256,
  parameter int unsigned MAX_RD_OUT = 255,
  parameter bit          SIZE8_INCR = 1'b1    // every burst is INCR with 8-byte beats
) (
  input logic            clk,
  input logic            rst_n,
  input logic            awvalid,
  input logic            awready,
  input logic [ID_W-1:0] awid,
  input logic [31:0]     awaddr,
  input logic [7:0]      awlen,
  input logic [2:0]      awsize,
  input logic [1:0]      awburst,
  input logic            wvalid,
  input logic            wready,
  input logic [63:0]     wdata,
  input logic [7:0]      wstrb,
  input logic            wlast,
  input logic            bvalid,
  input logic            bready,
  input logic [ID_W-1:0] bid,
  input logic [1:0]      bresp,
  input logic            arvalid,
  input logic            arready,
  input logic [ID_W-1:0] arid,
  input logic [31:0]     araddr,
  input logic [7:0]      arlen,
  input logic [2:0]      arsize,
  input logic [1:0]      arburst,
  input logic            rvalid,
  input logic            rready,
  input logic [ID_W-1:0] rid,
  input logic [63:0]     rdata,
  input logic [1:0]      rresp,
  input logic            rlast
);
  function automatic void bad(string what);
    ss_tb_pkg::check(1'b0, what, `__FILE__, `__LINE__);
  endfunction

  // Handshake stability: once VALID is up it stays up, with its payload unchanged, until READY.
  a_aw_stable: assert property (@(posedge clk) disable iff (!rst_n)
    (awvalid && !awready) |=> (awvalid && $stable({awid, awaddr, awlen, awsize, awburst})))
    else begin $error("AXI AW changed while waiting"); bad("AXI AW stability"); end
  a_w_stable: assert property (@(posedge clk) disable iff (!rst_n)
    (wvalid && !wready) |=> (wvalid && $stable({wdata, wstrb, wlast})))
    else begin $error("AXI W changed while waiting"); bad("AXI W stability"); end
  a_b_stable: assert property (@(posedge clk) disable iff (!rst_n)
    (bvalid && !bready) |=> (bvalid && $stable({bid, bresp})))
    else begin $error("AXI B changed while waiting"); bad("AXI B stability"); end
  a_ar_stable: assert property (@(posedge clk) disable iff (!rst_n)
    (arvalid && !arready) |=> (arvalid && $stable({arid, araddr, arlen, arsize, arburst})))
    else begin $error("AXI AR changed while waiting"); bad("AXI AR stability"); end
  a_r_stable: assert property (@(posedge clk) disable iff (!rst_n)
    (rvalid && !rready) |=> (rvalid && $stable({rid, rdata, rresp, rlast})))
    else begin $error("AXI R changed while waiting"); bad("AXI R stability"); end

  // Burst shape, checked on each address handshake.
  always @(posedge clk) begin
    if (rst_n && arvalid && arready) begin
      if (int'(araddr[11:0]) + ((int'(arlen) + 1) << arsize) > 4096) begin
        $error("AXI AR crosses 4 KiB: addr %h len %0d", araddr, arlen); bad("AR 4 KiB");
      end
      if (int'(arlen) + 1 > MAX_BEATS) begin $error("AXI AR len %0d", arlen); bad("AR length"); end
      if (SIZE8_INCR && (arsize != 3'd3 || arburst != 2'b01)) begin
        $error("AXI AR size %0d burst %0d", arsize, arburst); bad("AR size/burst");
      end
    end
    if (rst_n && awvalid && awready) begin
      if (int'(awaddr[11:0]) + ((int'(awlen) + 1) << awsize) > 4096) begin
        $error("AXI AW crosses 4 KiB: addr %h len %0d", awaddr, awlen); bad("AW 4 KiB");
      end
      if (int'(awlen) + 1 > MAX_BEATS) begin $error("AXI AW len %0d", awlen); bad("AW length"); end
      if (SIZE8_INCR && (awsize != 3'd3 || awburst != 2'b01)) begin
        $error("AXI AW size %0d burst %0d", awsize, awburst); bad("AW size/burst");
      end
    end
  end

  // WLAST and RLAST positions, and reads in flight. Bursts complete in address order.
  int unsigned aw_lens [$];
  int unsigned ar_lens [$];
  int unsigned w_beat = 0;
  int unsigned r_beat = 0;
  always @(posedge clk) begin
    if (!rst_n) begin
      aw_lens.delete();
      ar_lens.delete();
      w_beat = 0;
      r_beat = 0;
    end else begin
      if (awvalid && awready) aw_lens.push_back(awlen);
      if (arvalid && arready) ar_lens.push_back(arlen);
      if (wvalid && wready) begin
        if (aw_lens.size() == 0) begin
          $error("AXI W beat with no AW"); bad("W before AW");
        end else begin
          if (wlast != (w_beat == aw_lens[0])) begin
            $error("AXI WLAST %0b on beat %0d of a %0d-beat burst", wlast, w_beat, aw_lens[0] + 1);
            bad("WLAST position");
          end
          if (wlast) begin
            void'(aw_lens.pop_front());
            w_beat = 0;
          end else begin
            w_beat++;
          end
        end
      end
      if (rvalid && rready) begin
        if (ar_lens.size() == 0) begin
          $error("AXI R beat with no AR"); bad("R before AR");
        end else begin
          if (rlast != (r_beat == ar_lens[0])) begin
            $error("AXI RLAST %0b on beat %0d of a %0d-beat burst", rlast, r_beat, ar_lens[0] + 1);
            bad("RLAST position");
          end
          if (rlast) begin
            void'(ar_lens.pop_front());
            r_beat = 0;
          end else begin
            r_beat++;
          end
        end
      end
      if (ar_lens.size() > MAX_RD_OUT) begin
        $error("AXI %0d reads in flight, at most %0d", ar_lens.size(), MAX_RD_OUT); bad("reads in flight");
      end
    end
  end
endmodule
