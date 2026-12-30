// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_seq_tb: the sequencer alone, before the rest of the engine exists (plan 7.B, the second early stop).
// SsMlkemSeq runs the real program ROM; the bench plays the six units: unit u's done comes the given
// number of cycles after its start. No data moves, so this bench says nothing about results, only about time.
//   +test=model   the units take the cycle model's times for a random rho (ss_mlkem_model_unit). job_cycles
//                 and sample_cycles must equal ss_mlkem_model_cycles, for every op. Prints SEQ_OCCUPANCY, the
//                 mean cycles from one job's start to the next's over keygen, encaps and decaps, and
//                 fails above OCC_LIMIT: design 1828's gate for eight engines.
//   +test=random  the units take random times (1 to 700 cycles, half of them under 12), which no real unit
//                 has: the sequencer must follow the wait masks whatever the times are.
// In both, every start is checked: the right micro-op, the right unit, and exactly the cycle that a replay
// of the wait masks (f_replay, written here from the rule and not from the RTL) says.
`include "ss_tb_defs.svh"

module ss_mlkem_seq_tb;
  import ss_tb_pkg::*;
  import ssMlkemPkg::*;
  import ssMlkemProgPkg::*;
  import ss_mlkem_model_pkg::*;

  localparam int unsigned N_JOBS    = 32;     // jobs of each op
  localparam int unsigned OCC_LIMIT = 6721;   // eight engines at 100 MHz and 110,000 jobs/s, less 10%

  logic        clk = 1'b0, rst_n = 1'b0;
  logic        rdy = 1'b0, err = 1'b0;
  logic [7:0]  op = OP_KEYGEN;
  logic [5:0]  done, start, busy;
  uop_t        uop;
  logic        job_begin, respond, wipe_en;
  logic [6:0]  wipe_addr;
  logic [31:0] job_cycles;
  logic [23:0] sample_cycles;

  always #5 clk = ~clk;
  ss_tb_watchdog #(.MAX_CYCLES(6_000_000)) u_wd (.i_clk(clk));

  SsMlkemSeq u_seq (
    .i_clk(clk), .i_rst_n(rst_n), .i_job_rdy(rdy), .i_job_op(op), .i_job_err(err), .i_done(done),
    .o_uop(uop), .o_start(start), .o_busy(busy), .o_job_begin(job_begin), .o_respond(respond),
    .o_wipe_en(wipe_en), .o_wipe_addr(wipe_addr), .o_job_cycles(job_cycles), .o_sample_cycles(sample_cycles)
  );

  // What the current job must do.
  int unsigned dur [PROG_LEN];      // each micro-op's unit cycles, start to done
  int unsigned at [PROG_LEN];       // and the cycle it must start in, from the job's first FETCH
  int unsigned want_job, want_smp;

  function automatic int unsigned f_first(input logic [7:0] o);
    case (o)
      OP_KEYGEN:  return PROG_START_KEYGEN;
      OP_ENCAPS:  return PROG_START_ENCAPS;
      OP_DECAPS:  return PROG_START_DECAPS;
      OP_EKCHECK: return PROG_START_EKCHECK;
      default:    return PROG_START_DKCHECK;
    endcase
  endfunction

  function automatic int unsigned f_unit(input uop_t u);
    case (u.kind)
      U_POLY: begin
        if (u.op == 4'(P_NTT) || u.op == 4'(P_INTT)) return 32'(UN_NTT);
        if (u.op == 4'(P_BM) || u.op == 4'(P_BMACC)) return 32'(UN_BM);
        return 32'(UN_EL);
      end
      U_CBD, U_SAMPLE, U_HASH: return 32'(UN_HIO);
      U_ENCODE, U_DECODE:      return 32'(UN_COD);
      default:                 return 32'(UN_MOV);
    endcase
  endfunction

  // Two starts are at least 2 cycles apart; a micro-op starts 2 cycles after the last done it waits for.
  function automatic void f_replay(input logic [7:0] o);
    int unsigned t = 0;
    int unsigned free [N_UNITS];
    want_smp = 0;
    for (int unsigned k = 0; k < N_UNITS; k++) free[k] = 0;
    for (int unsigned pc = f_first(o); pc < PROG_LEN; pc++) begin
      uop_t u = uop_t'(PROG[pc]);
      t = t + 2;
      for (int unsigned k = 0; k < N_UNITS; k++) if (u.wait_on[k] && (free[k] > t)) t = free[k];
      at[pc] = t;
      if (u.kind == U_RESPOND) begin
        want_job = t;
        return;
      end
      free[f_unit(u)] = t + dur[pc] + 2;
      if (u.kind == U_SAMPLE) want_smp = want_smp + dur[pc] + 2;
    end
  endfunction

  // The units: done dur cycles after start.
  int unsigned left [N_UNITS];
  int unsigned pc_n = 0, now = 0, n_start = 0;
  bit          bad_uop = 1'b0, bad_unit = 1'b0, bad_time = 1'b0;
  for (genvar g = 0; g < N_UNITS; g++) begin: l_unit
    assign done[g] = (left[g] == 1);
    always @(posedge clk or negedge rst_n) begin
      if (!rst_n) left[g] <= 0;
      else if (start[g]) left[g] <= dur[pc_n];
      else if (left[g] != 0) left[g] <= left[g] - 1;
    end
  end

  // Every start: which, where and when. `now` counts from the job's first FETCH; pc_n is the start expected next.
  always @(posedge clk) begin
    if (job_begin) begin
      now  <= 1;
      pc_n <= f_first(op);
    end else begin
      now  <= now + 1;
      if (start != '0) begin
        n_start  <= n_start + 1;
        pc_n     <= pc_n + 1;
        bad_uop  <= bad_uop || (uop !== uop_t'(PROG[pc_n]));
        bad_unit <= bad_unit || (start !== (6'd1 << f_unit(uop_t'(PROG[pc_n]))));
        bad_time <= bad_time || (now != at[pc_n]);
      end
    end
  end

  // One job; the next one is ready all the time, so the distance between two begins is the occupancy.
  int unsigned cyc = 0, begin_at = 0;
  always @(posedge clk) begin
    cyc <= cyc + 1;
    if (job_begin) begin_at <= cyc;
  end

  task automatic run_job(input logic [7:0] o, input string what);
    op  = o;
    rdy = 1'b1;
    while (!respond) @(negedge clk);
    `SS_CHECK_EQ(job_cycles, want_job, {what, ": job_cycles against the replay"})
    `SS_CHECK_EQ(32'(sample_cycles), want_smp, {what, ": sample_cycles against the replay"})
    `SS_CHECK_EQ(busy, 6'd0, {what, ": every unit is idle at RESPOND"})
    `SS_CHECK(!bad_uop, {what, ": the program's micro-ops, in order"})
    `SS_CHECK(!bad_unit, {what, ": each starts its own unit, and only that"})
    `SS_CHECK(!bad_time, {what, ": each starts in the cycle its wait mask allows"})
    @(negedge clk);
  endtask

  localparam logic [7:0] OPS [5] = '{OP_KEYGEN, OP_ENCAPS, OP_DECAPS, OP_EKCHECK, OP_DKCHECK};
  initial begin
    string       test;
    bit [255:0]  rho;
    int          smp, job;
    int unsigned sum, n, t0;
    if (!$value$plusargs("test=%s", test)) test = "model";
    tb_start("ss_mlkem_seq_tb", test);
    sum = 0;
    n   = 0;
    for (int unsigned i = 0; i < PROG_LEN; i++) begin
      dur[i] = 1;
      at[i]  = 0;
    end
    repeat (4) @(negedge clk);
    rst_n = 1'b1;
    // A bad packet: one RESPOND, no program.
    err = 1'b1;
    rdy = 1'b1;
    while (!respond) @(negedge clk);
    rdy = 1'b0;
    err = 1'b0;
    @(negedge clk);
    `SS_CHECK_EQ(n_start, 0, "a bad packet starts nothing")
    for (int unsigned i = 0; i < 5 * N_JOBS; i++) begin
      automatic logic [7:0] o = OPS[i % 5];
      for (int unsigned k = 0; k < 8; k++) rho[32*k +: 32] = $urandom;
      for (int unsigned pc = f_first(o); pc < PROG_LEN; pc++) begin
        automatic uop_t u = uop_t'(PROG[pc]);
        if (u.kind == U_RESPOND) break;
        if (test == "random") dur[pc] = ($urandom_range(1) == 0) ? $urandom_range(11, 1) : $urandom_range(700, 1);
        else dur[pc] = 32'(ss_mlkem_model_unit(int'(pc), rho));
      end
      f_replay(o);
      if (test != "random") begin
        void'(ss_mlkem_model_cycles(32'(o), rho, smp, job));
        `SS_CHECK_EQ(want_job, 32'(job), "the bench's replay and the C model agree on job_cycles")
        `SS_CHECK_EQ(want_smp, 32'(smp), "and on sample_cycles")
      end
      run_job(o, $sformatf("job %0d, op %0d", i, o));
      t0 = begin_at;
      rdy = 1'b1;
      // RESPOND at J, WIPE issued at J + 1, 128 wipe cycles from J + 2, END, then idle at J + LAT_NEXT (132).
      while (!(wipe_en && (wipe_addr == 7'd127))) @(negedge clk);
      `SS_CHECK_EQ(cyc - t0, job_cycles + LAT_NEXT - 32'd3, "the wipe ends LAT_NEXT - 3 cycles after RESPOND")
      if ((o == OP_KEYGEN) || (o == OP_ENCAPS) || (o == OP_DECAPS)) begin
        sum = sum + want_job + LAT_NEXT + 1;
        n   = n + 1;
      end
    end
    $display("SEQ_STARTS starts=%0d", n_start);
    if (test != "random") begin
      $display("SEQ_OCCUPANCY mean=%0d limit=%0d jobs=%0d", sum / n, OCC_LIMIT, n);
      `SS_CHECK(sum / n <= OCC_LIMIT, $sformatf("mean occupancy %0d is over the gate, %0d", sum / n, OCC_LIMIT))
    end
    tb_done();
  end
endmodule
