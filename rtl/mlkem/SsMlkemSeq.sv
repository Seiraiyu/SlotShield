// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemSeq: the engine's sequencer (design 1828, "The overlapped engine"; plan 7.B). It starts the
// program's micro-ops in ROM order and doesn't wait for one to finish before it starts the next: a
// micro-op starts when every unit named in its wait mask is idle (ssMlkemPkg::unit_e). The generator
// (rtl/mlkem/tools/mlkem_sched.py) proves that the masks cover every hazard whatever the units' times are.
// NO DATA PORTS: its inputs are the ROM, the units' done pulses and the next job's op and error flag,
// which are public by the job format, so it can't branch on a secret (CT1).
//   FETCH  the ROM word at pc into uop_q
//   ISSUE  wait until (wait_on & o_busy) == 0, then o_uop, o_start and o_busy change together
// So two starts are at least 2 cycles apart, and a micro-op that waits for a unit starts 2 cycles after that
// unit's done: ssMlkemPkg::LAT_SEQ. o_uop is valid with o_start and for as long as the next start is away:
// each unit latches what it needs at its start.
// RESPOND waits for every unit, then o_respond hands the output bank over (SsMlkemBanks). WIPE then writes
// zero to the slots and the seed file (128 cycles; the banks wipe themselves). So the next job's
// first FETCH is LAT_NEXT + 1 (133) cycles after o_respond at the earliest.
// A bad packet (i_job_err) runs no program: S_ERR gives the o_respond that sends its header-only answer.
// The counters, both saturating, are complete in the cycle o_respond is high:
//   job_cycles     from the job's first FETCH to RESPOND's start
//   sample_cycles  for each SAMPLE, its unit's time plus LAT_SEQ (what it cost when units ran one at a time)
`default_nettype none
module SsMlkemSeq (
  input  var logic              i_clk,
  input  var logic              i_rst_n,
  input  var logic              i_job_rdy,     // the next input bank is full and its output bank is free
  input  var logic [7:0]        i_job_op,      // its op (OP_*)
  input  var logic              i_job_err,     // it is a bad packet: answer with a header only
  input  var logic [5:0]        i_done,        // each unit's done pulse (ssMlkemPkg::unit_e)
  output var ssMlkemPkg::uop_t  o_uop,         // the micro-op started last
  output var logic [5:0]        o_start,       // one-hot: this unit starts o_uop
  output var logic [5:0]        o_busy,        // from a unit's start to its done, both included
  output var logic              o_job_begin,   // one cycle when a job's program starts
  output var logic              o_respond,     // one cycle: the job is finished, hand over its banks
  output var logic              o_wipe_en,     // slots and seed file: write zero at o_wipe_addr
  output var logic [6:0]        o_wipe_addr,
  output var logic [31:0]       o_job_cycles,
  output var logic [23:0]       o_sample_cycles
);
  import ssMlkemPkg::*;
  import ssMlkemProgPkg::*;

  typedef enum logic [2:0] {
    S_WIPE  = 3'd0,   // after reset, and the WIPE micro-op
    S_IDLE  = 3'd1,
    S_ERR   = 3'd2,
    S_FETCH = 3'd3,
    S_ISSUE = 3'd4
  } st_e;

  st_e        st_q;
  logic [7:0] pc_q;
  logic       prog_q;        // the wipe in progress is the WIPE micro-op (continue the program)
  logic       resp_q;        // RESPOND has started: job_cycles has stopped
  uop_t       uop_q;         // the micro-op waiting to start
  logic [5:0] unit;          // its unit, one-hot; zero for RESPOND, WIPE and END
  logic       go;            // it starts: visible in the next cycle
  logic       smp_q, smp_tail_q;   // a SAMPLE runs; and the one cycle after its done
  logic       cnt_job, cnt_smp;
  logic [7:0] start_pc;

  always_comb begin
    case (i_job_op)
      OP_KEYGEN:  start_pc = 8'(PROG_START_KEYGEN);
      OP_ENCAPS:  start_pc = 8'(PROG_START_ENCAPS);
      OP_DECAPS:  start_pc = 8'(PROG_START_DECAPS);
      OP_EKCHECK: start_pc = 8'(PROG_START_EKCHECK);
      default:    start_pc = 8'(PROG_START_DKCHECK);
    endcase
    unit = '0;
    case (uop_q.kind)
      U_POLY: begin
        unit[UN_NTT] = (uop_q.op == 4'(P_NTT)) || (uop_q.op == 4'(P_INTT));
        unit[UN_BM]  = (uop_q.op == 4'(P_BM)) || (uop_q.op == 4'(P_BMACC));
        unit[UN_EL]  = (uop_q.op >= 4'(P_ADD)) && (uop_q.op <= 4'(P_DECOMP));
      end
      U_CBD, U_SAMPLE, U_HASH:             unit[UN_HIO] = 1'b1;
      U_ENCODE, U_DECODE:                  unit[UN_COD] = 1'b1;
      U_CMP, U_SELECT, U_MASK, U_COPY:     unit[UN_MOV] = 1'b1;
      default:                             unit = '0;
    endcase
    go        = (st_q == S_ISSUE) && ((uop_q.wait_on & o_busy) == 6'd0);
    o_wipe_en = (st_q == S_WIPE);
    cnt_job   = !resp_q && ((st_q == S_FETCH) || (st_q == S_ISSUE));
    cnt_smp   = smp_q || smp_tail_q;
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      st_q        <= S_WIPE;
      pc_q        <= '0;
      prog_q      <= 1'b0;
      resp_q      <= 1'b0;
      uop_q       <= '0;
      o_uop       <= '0;
      o_start     <= '0;
      o_busy      <= '0;
      o_job_begin <= 1'b0;
      o_respond   <= 1'b0;
      o_wipe_addr <= '0;
      smp_q       <= 1'b0;
      smp_tail_q  <= 1'b0;
    end else begin
      o_start     <= unit & {6{go}};
      o_busy      <= (o_busy & ~i_done) | (unit & {6{go}});
      o_job_begin <= 1'b0;
      o_respond   <= 1'b0;
      smp_tail_q  <= smp_q && i_done[UN_HIO];
      if (go && (uop_q.kind == U_SAMPLE)) begin
        smp_q <= 1'b1;
      end else begin
        smp_q <= smp_q && !i_done[UN_HIO];
      end
      case (st_q)
        S_WIPE: begin
          o_wipe_addr <= o_wipe_addr + 7'd1;
          if (o_wipe_addr == 7'(ssPolyPkg::N_WORD - 1)) begin
            st_q   <= prog_q ? S_FETCH : S_IDLE;
            prog_q <= 1'b0;
          end else begin
            st_q   <= S_WIPE;
          end
        end
        S_IDLE: begin
          o_wipe_addr <= '0;
          resp_q      <= 1'b0;
          pc_q        <= start_pc;
          // not in o_respond's cycle: the bank pointers move at its end
          if (i_job_rdy && !o_respond && i_job_err) begin
            st_q        <= S_ERR;
          end else if (i_job_rdy && !o_respond) begin
            st_q        <= S_FETCH;
            o_job_begin <= 1'b1;
          end else begin
            st_q        <= S_IDLE;
          end
        end
        S_ERR: begin
          st_q      <= S_IDLE;
          o_respond <= 1'b1;
        end
        S_FETCH: begin
          st_q  <= S_ISSUE;
          uop_q <= uop_t'(PROG[pc_q]);
          pc_q  <= pc_q + 8'd1;
        end
        S_ISSUE: begin
          if (!go) begin
            st_q   <= S_ISSUE;
          end else if (uop_q.kind == U_END) begin
            st_q   <= S_IDLE;
          end else if (uop_q.kind == U_WIPE) begin
            st_q   <= S_WIPE;
            prog_q <= 1'b1;
          end else begin
            st_q      <= S_FETCH;
            o_uop     <= uop_q;
            o_respond <= (uop_q.kind == U_RESPOND);
            resp_q    <= resp_q || (uop_q.kind == U_RESPOND);
          end
        end
        default: begin
          st_q <= S_WIPE;
        end
      endcase
    end
  end

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      o_job_cycles    <= '0;
      o_sample_cycles <= '0;
    end else if (st_q == S_IDLE) begin
      o_job_cycles    <= '0;
      o_sample_cycles <= '0;
    end else begin
      o_job_cycles    <= o_job_cycles + {31'b0, cnt_job && (o_job_cycles != JOB_CYCLES_MAX)};
      o_sample_cycles <= o_sample_cycles + {23'b0, cnt_smp && (o_sample_cycles != SAMPLE_CYCLES_MAX)};
    end
  end
endmodule
`default_nettype wire
