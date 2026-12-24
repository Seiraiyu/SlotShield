// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsKatStub: the stand-in DUT that proves the UVM KAT env without RTL (design 1595).
// VERIFICATION CODE, NOT PRODUCT RTL: it calls the golden model through DPI-C and is
// never synthesised. It takes one byte-framed job on the request stream
// (ss_kat_stub_pkg), computes the answer with the golden model, waits a fixed delay
// for the op, and sends the response frame. Plusargs make it misbehave on purpose:
//   +stub_flip=<n>  flip bit 0 of the first output byte of job n (0 = the first job)
//   +stub_leak      one extra cycle when bit 0 of the job's first secret output byte is
//                   set (keygen dk, encaps/decaps K): a secret-dependent latency
//   +stub_glitch    withdraw the response for one cycle the first time it is stalled
module SsKatStub
  import ss_golden_pkg::*;
  import ss_kat_vec_pkg::*;
  import ss_kat_stub_pkg::*;
(
  input  logic       i_clk,
  input  logic       i_rst_n,
  input  logic       i_req_valid,
  output logic       o_req_ready,
  input  logic [7:0] i_req_data,
  output logic       o_rsp_valid,
  input  logic       i_rsp_ready,
  output logic [7:0] o_rsp_data
);
  typedef enum logic [2:0] {S_OP, S_RX, S_CALC, S_WAIT, S_TX} state_e;

  state_e      state;
  bit [7:0]    rx [0:REQ_MAX-1];
  bit [7:0]    tx [0:RSP_MAX];   // tx[0] is the op echo
  logic [7:0]  op;
  int unsigned idx, n, delay, job;
  bit          secret_bit;
  bit          glitched, drop;
  int unsigned flip_job;
  bit          flip_on, leak_on, glitch_on;

  initial begin
    flip_on   = $value$plusargs("stub_flip=%d", flip_job);
    leak_on   = $test$plusargs("stub_leak");
    glitch_on = $test$plusargs("stub_glitch");
  end

  assign o_req_ready = (state == S_OP) || (state == S_RX);
  assign o_rsp_valid = (state == S_TX) && !drop;
  assign o_rsp_data  = tx[idx];

  function automatic field_t take(int unsigned off, int unsigned nb);
    field_t v = '0;
    for (int unsigned i = 0; i < nb; i++) v[8*i +: 8] = rx[off + i];
    return v;
  endfunction

  function automatic void put(int unsigned off, field_t v, int unsigned nb);
    for (int unsigned i = 0; i < nb; i++) tx[off + i] = v[8*i +: 8];
  endfunction

  // The golden model's answer for the received job, into tx[]. Returns the bit +stub_leak keys on.
  function automatic bit compute();
    bit [8*SS_EK_BYTES-1:0] ek;
    bit [8*SS_DK_BYTES-1:0] dk;
    bit [8*SS_CT_BYTES-1:0] ct;
    bit [8*SS_K_BYTES-1:0]  k;
    // TEMP (plan ss 1.B Task 15): a wrong answer, to see the env go red. Removed in Task 16.
    for (int unsigned i = 1; i <= RSP_MAX; i++) tx[i] = 8'h00;
    tx[0] = op;
    return 1'b0;
    tx[0] = op;
    case (op)
      8'd1: begin
        ss_golden_mlkem768_keygen(take(0, 32), take(32, 32), ek, dk);
        put(1, field_t'(ek), SS_EK_BYTES);
        put(1 + SS_EK_BYTES, field_t'(dk), SS_DK_BYTES);
        return dk[0];
      end
      8'd2: begin
        ss_golden_mlkem768_encaps(take(0, SS_EK_BYTES), take(SS_EK_BYTES, 32), ct, k);
        put(1, field_t'(ct), SS_CT_BYTES);
        put(1 + SS_CT_BYTES, field_t'(k), SS_K_BYTES);
        return k[0];
      end
      8'd3: begin
        ss_golden_mlkem768_decaps(take(0, SS_DK_BYTES), take(SS_DK_BYTES, SS_CT_BYTES), k);
        put(1, field_t'(k), SS_K_BYTES);
        return k[0];
      end
      8'd4: begin
        tx[1] = (ss_golden_mlkem768_ek_check(take(0, SS_EK_BYTES)) != 0) ? 8'd1 : 8'd0;
        return 1'b0;
      end
      default: begin
        tx[1] = (ss_golden_mlkem768_dk_check(take(0, SS_DK_BYTES)) != 0) ? 8'd1 : 8'd0;
        return 1'b0;
      end
    endcase
  endfunction

  // tx[] is written only in S_CALC and read only in S_TX, so its blocking writes can't race.
  always @(posedge i_clk or negedge i_rst_n) begin
    if (!i_rst_n) begin
      state    <= S_OP;
      op       <= '0;
      idx      <= 0;
      n        <= 0;
      delay    <= 0;
      job      <= 0;
      glitched <= 1'b0;
      drop     <= 1'b0;
    end else begin
      drop <= 1'b0;
      case (state)
        S_OP: if (i_req_valid) begin
          if (req_bytes(i_req_data) == 0) begin
            $error("SsKatStub: unknown op 'h%02h", i_req_data);
            ss_tb_pkg::tb_add(0, 1);
          end else begin
            op    <= i_req_data;
            n     <= req_bytes(i_req_data);
            idx   <= 0;
            state <= S_RX;
          end
        end
        S_RX: if (i_req_valid) begin
          rx[idx] <= i_req_data;
          idx     <= idx + 1;
          if (idx == n - 1) state <= S_CALC;
        end
        S_CALC: begin
          secret_bit = compute();
          if (flip_on && job == flip_job) tx[1] = tx[1] ^ 8'h01;
          delay <= delay_of(op) + ((leak_on && secret_bit) ? 1 : 0);
          job   <= job + 1;
          n     <= 1 + rsp_bytes(op);
          idx   <= 0;
          state <= S_WAIT;
        end
        S_WAIT: if (delay == 0) state <= S_TX; else delay <= delay - 1;
        S_TX: begin
          if (o_rsp_valid && i_rsp_ready) begin
            idx <= idx + 1;
            if (idx == n - 1) state <= S_OP;
          end else if (glitch_on && !glitched && o_rsp_valid && !i_rsp_ready) begin
            drop     <= 1'b1;   // +stub_glitch: withdraw the stalled byte for one cycle, once
            glitched <= 1'b1;
          end
        end
        default: state <= S_OP;
      endcase
    end
  end

  // Stream protocol (ss_stream_if): a byte offered and not taken stays offered, unchanged.
  // Each failure calls $error (RyuSim exits 1: RyuSimAlt #888) and counts an error in
  // TB_RESULT (plan ss 1.B, decision 9).
  a_rsp_hold: assert property (@(posedge i_clk) disable iff (!i_rst_n)
      (o_rsp_valid && !i_rsp_ready) |=> (o_rsp_valid && $stable(o_rsp_data)))
    else begin
      $error("SsKatStub: response withdrawn or changed while stalled");
      ss_tb_pkg::tb_add(0, 1);
    end

  a_req_hold: assert property (@(posedge i_clk) disable iff (!i_rst_n)
      (i_req_valid && !o_req_ready) |=> (i_req_valid && $stable(i_req_data)))
    else begin
      $error("SsKatStub: request withdrawn or changed while stalled (the bench's driver)");
      ss_tb_pkg::tb_add(0, 1);
    end
endmodule
