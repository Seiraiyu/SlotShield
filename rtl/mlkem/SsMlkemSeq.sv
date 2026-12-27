// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemSeq: the engine's sequencer (design 1738, "Why a sequencer stepping through a program";
// plan 5.B decision 8). NO DATA PORTS: its inputs are the op of a job SsMlkemFrame accepted (public
// by the job format), the ROM (ssMlkemProgPkg) and the running unit's done pulse, so it can't branch
// on a secret (CT1). Per micro-op: FETCH (the ROM word into o_uop), START (one cycle of o_start, which
// the engine routes to the unit by kind), then WAIT until i_done. A micro-op of unit latency L (done
// L cycles after start) takes L + LAT_SEQ (2) cycles. WIPE is run here: BUF_WORDS (512) cycles of
// o_wipe_en, every memory's word o_wipe_addr written zero. END returns to idle.
// The counters (public, the job format's response word 1), both saturating:
//   job_cycles     every cycle from the first FETCH of the job to the FETCH of RESPOND (excluded)
//   sample_cycles  every cycle of a SAMPLE micro-op: its FETCH, START and WAIT
// After reset, and after i_wipe_req (SsMlkemFrame finished an error response), the engine wipes
// before it takes a job, so no job's data, nor a bad packet's, outlives it.
`default_nettype none
module SsMlkemSeq (
  input  var logic              i_clk,
  input  var logic              i_rst_n,
  input  var logic              i_go,          // SsMlkemFrame: a good job is in IBUF
  input  var logic [7:0]        i_op,          // its op (OP_*), valid with i_go
  input  var logic              i_wipe_req,    // SsMlkemFrame: an error response went out
  input  var logic              i_done,        // the running unit's done
  output var ssMlkemPkg::uop_t  o_uop,         // the running micro-op
  output var logic              o_start,
  output var logic              o_idle,        // waiting for a job; memories wiped
  output var logic              o_job_begin,   // one cycle when a job's program starts
  output var logic              o_wipe_en,
  output var logic [8:0]        o_wipe_addr,
  output var logic [31:0]       o_job_cycles,
  output var logic [23:0]       o_sample_cycles
);
  import ssMlkemPkg::*;
  import ssMlkemProgPkg::*;

  typedef enum logic [2:0] {
    S_WIPE  = 3'd0,   // the wipe counter runs (after reset, an error, or the WIPE micro-op)
    S_IDLE  = 3'd1,
    S_FETCH = 3'd2,
    S_START = 3'd3,
    S_WAIT  = 3'd4
  } st_e;

  st_e        st_q;
  logic [7:0] pc_q;
  logic       prog_q;        // the wipe in progress is the WIPE micro-op (continue the program)
  logic       resp_q;        // RESPOND has been fetched: job_cycles has stopped
  uop_t       rom;
  logic       cnt_job, cnt_smp;
  logic [7:0] start_pc;

  always_comb begin
    rom = uop_t'(PROG[pc_q]);
    case (i_op)
      OP_KEYGEN:  start_pc = 8'(PROG_START_KEYGEN);
      OP_ENCAPS:  start_pc = 8'(PROG_START_ENCAPS);
      OP_DECAPS:  start_pc = 8'(PROG_START_DECAPS);
      OP_EKCHECK: start_pc = 8'(PROG_START_EKCHECK);
      default:    start_pc = 8'(PROG_START_DKCHECK);
    endcase
    o_start     = (st_q == S_START) && (o_uop.kind != U_WIPE) && (o_uop.kind != U_END);
    o_idle      = (st_q == S_IDLE);
    o_wipe_en   = (st_q == S_WIPE);
    cnt_job     = !resp_q && (((st_q == S_FETCH) && (rom.kind != U_RESPOND)) || (st_q == S_START) || (st_q == S_WAIT));
    cnt_smp     = ((st_q == S_FETCH) && (rom.kind == U_SAMPLE)) ||
                  (((st_q == S_START) || (st_q == S_WAIT)) && (o_uop.kind == U_SAMPLE));
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      st_q            <= S_WIPE;
      pc_q            <= '0;
      prog_q          <= 1'b0;
      resp_q          <= 1'b0;
      o_uop           <= '0;
      o_job_begin     <= 1'b0;
      o_wipe_addr     <= '0;
      o_job_cycles    <= '0;
      o_sample_cycles <= '0;
    end else begin
      o_job_begin <= 1'b0;
      case (st_q)
        S_WIPE: begin
          o_wipe_addr <= o_wipe_addr + 9'd1;
          if (o_wipe_addr == 9'(BUF_WORDS - 1)) begin
            st_q   <= prog_q ? S_FETCH : S_IDLE;
            pc_q   <= prog_q ? pc_q + 8'd1 : pc_q;
            prog_q <= 1'b0;
          end else begin
            st_q   <= S_WIPE;
            pc_q   <= pc_q;
            prog_q <= prog_q;
          end
        end
        S_IDLE: begin
          o_wipe_addr <= '0;
          if (i_go) begin
            st_q            <= S_FETCH;
            pc_q            <= start_pc;
            resp_q          <= 1'b0;
            o_job_begin     <= 1'b1;
          end else if (i_wipe_req) begin
            st_q <= S_WIPE;
          end else begin
            st_q <= S_IDLE;
          end
        end
        S_FETCH: begin
          st_q   <= S_START;
          o_uop  <= rom;
          resp_q <= resp_q || (rom.kind == U_RESPOND);
        end
        S_START: begin
          if (o_uop.kind == U_END) begin
            st_q <= S_IDLE;
          end else if (o_uop.kind == U_WIPE) begin
            st_q   <= S_WIPE;
            prog_q <= 1'b1;
          end else begin
            st_q <= S_WAIT;
          end
        end
        S_WAIT: begin
          if (i_done) begin
            st_q <= S_FETCH;
            pc_q <= pc_q + 8'd1;
          end else begin
            st_q <= S_WAIT;
          end
        end
        default: begin
          st_q <= S_WIPE;
        end
      endcase
      // A new job zeroes both counters; then each counts its cycles and stops at all-ones.
      if ((st_q == S_IDLE) && i_go) begin
        o_job_cycles    <= '0;
        o_sample_cycles <= '0;
      end else begin
        o_job_cycles    <= o_job_cycles + {31'b0, cnt_job && (o_job_cycles != JOB_CYCLES_MAX)};
        o_sample_cycles <= o_sample_cycles + {23'b0, cnt_smp && (o_sample_cycles != SAMPLE_CYCLES_MAX)};
      end
    end
  end
endmodule
`default_nettype wire
