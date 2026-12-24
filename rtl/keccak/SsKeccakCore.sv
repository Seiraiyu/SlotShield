// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsKeccakCore: SHA3-256, SHA3-512, SHAKE128 and SHAKE256 as one sponge (FIPS 202 sections 4, 5.1,
// 6.1, 6.2; design 1630 "The core's interface", "Datapath and control"). STATUS: KAT-green (plan
// 2.C: every byte-aligned NIST FIPS 202 case and every Keccak call of the 127 NIST ML-KEM-768 cases).
//
// A job: a command (the mode; accepted only when idle), the message as 64-bit words (byte j at bits
// [8j+7:8j]; the last word flagged i_in_last with i_in_bytes valid bytes, 0..8), then an unbounded
// output stream, one rate lane per beat, until the caller pulses i_stop. i_stop at any point ends the
// job and clears the state; the core takes a new command the next cycle. A transfer in the same cycle
// as i_stop is void, and the caller never makes one.
//
// Timing (the contract with ss 3, design 1630 K4). With no input gaps and no output back-pressure,
// from the cycle the command is accepted to the cycle the last wanted word is taken, both counted:
//   cycles = 1 + w + [last word full] + 24 b + o + 24 s
// w words sent, b = ceil((message bytes + 1) / rate) blocks absorbed, o words taken,
// s = ceil(o / rate lanes) - 1 squeeze permutations. Each input gap and each back-pressured beat adds
// one cycle. Exactly 24 cycles (the permutation) lie between the cycle the last word is taken and the
// cycle the first beat is offered, 25 if that word was full (the core inserts the empty padding word
// itself); and 24 between a block's last beat taken and the next block's first beat.
//
// Constant time (design 1630): every condition, select and index here reads only the mode, the
// lengths (i_in_last, i_in_bytes), the handshakes, i_stop and counters. Data (_sec) reaches only
// XORs, ANDs with public masks, and the permutation.
`default_nettype none
module SsKeccakCore (
  input  var logic                i_clk,
  input  var logic                i_rst_n,
  input  var logic                i_cmd_valid,
  output var logic                o_cmd_ready,
  input  var ssKeccakPkg::mode_e  i_cmd_mode,
  input  var logic                i_in_valid,
  output var logic                o_in_ready,
  input  var logic [63:0]         i_in_data_sec,
  input  var logic                i_in_last,
  input  var logic [3:0]          i_in_bytes,
  output var logic                o_out_valid,
  input  var logic                i_out_ready,
  output var logic [63:0]         o_out_data_sec,
  input  var logic                i_stop
);
  import ssKeccakPkg::*;

  typedef enum logic [2:0] {
    ST_IDLE    = 3'd0,   // waiting for a command; the state is zero
    ST_ABSORB  = 3'd1,   // taking message words
    ST_PAD     = 3'd2,   // inserting the empty last word after a full one
    ST_PERM    = 3'd3,   // 24 rounds
    ST_SQUEEZE = 3'd4    // offering rate lanes
  } state_e;

  state_e      st_q;
  mode_e       mode_q;
  logic [4:0]  lane_q;     // the rate lane the next word goes into, or the next beat comes from
  logic        fin_q;      // the permutation in progress ends the absorb phase
  logic        pad_q;      // a full last word ended a block: the empty last word follows the permutation

  logic [4:0]  rl;         // rate lanes of the job's mode
  logic        take_in, take_out, lane_end, last_short, last_full, pad_now, fin_now;
  logic [2:0]  pad_pos;    // byte of lane_q that takes the domain byte
  logic [63:0] in_mask;    // the valid bytes of this word
  logic [63:0] dom_word;   // the domain byte in place, or zero
  logic        bad_st;     // st_q is none of the five states (unreachable): clear and go idle
  logic        f_clear, f_load, f_start, f_busy, f_last, f_done;
  logic [1599:0] f_state_sec, f_load_sec;
  logic [63:0] word_sec;   // this cycle's word, masked; zero if none is taken
  logic [63:0] st_sec  [25];
  logic [63:0] abs_sec [25];
  logic [63:0] rate_sec [MAX_RATE_LANES];   // the lanes a squeeze can offer

  always_comb begin
    case (st_q)
      ST_IDLE, ST_ABSORB, ST_PAD, ST_PERM, ST_SQUEEZE: bad_st = 1'b0;
      default:                                         bad_st = 1'b1;
    endcase
  end

  always_comb begin
    rl          = f_rate_lanes(mode_q);
    o_cmd_ready = (st_q == ST_IDLE);
    o_in_ready  = (st_q == ST_ABSORB);
    o_out_valid = (st_q == ST_SQUEEZE);
    take_in     = o_in_ready && i_in_valid;
    take_out    = o_out_valid && i_out_ready;
    lane_end    = (lane_q == rl - 5'd1);
    last_short  = take_in && i_in_last && (i_in_bytes < 4'd8);
    last_full   = take_in && i_in_last && (i_in_bytes >= 4'd8);
    pad_now     = (st_q == ST_PAD);
    fin_now     = last_short || pad_now;
    pad_pos     = pad_now ? 3'd0 : i_in_bytes[2:0];
    in_mask     = last_short ? ((64'd1 << {i_in_bytes[2:0], 3'b000}) - 64'd1) : {64{1'b1}};
    dom_word    = ({56'd0, f_domain(mode_q)} << {pad_pos, 3'b000}) & {64{fin_now}};
    word_sec    = i_in_data_sec & in_mask & {64{take_in}};
    f_clear     = i_stop || ((st_q == ST_IDLE) && i_cmd_valid) || bad_st;
    f_load      = take_in || pad_now;
    f_start     = (st_q == ST_PERM) && !f_busy;
  end

  // Only the rate lanes (0..20) take a word or the padding, and only they are squeezed: lane_q never
  // passes rl - 1 <= 20. The capacity lanes (21..24) pass through, so the absorb logic and the squeeze
  // mux span a fixed, public range of 21 lanes rather than all 25.
  generate
    for (genvar gi = 0; gi < 25; gi++) begin: l_lane
      assign st_sec[gi] = f_state_sec[64 * gi +: 64];
      if (gi < MAX_RATE_LANES) begin: l_rate
        logic hit;   // the word and domain byte go into this lane
        logic tail;  // pad10*1's last 1 goes into this lane's top bit
        assign hit          = (lane_q == gi);
        assign tail         = fin_now && (rl - 5'd1 == gi);
        assign abs_sec[gi]  = st_sec[gi] ^ ((word_sec ^ dom_word) & {64{hit}}) ^ {tail, 63'd0};
        assign rate_sec[gi] = st_sec[gi];
      end else begin: l_cap
        assign abs_sec[gi] = st_sec[gi];
      end
    end
  endgenerate

  assign f_load_sec = {abs_sec[24], abs_sec[23], abs_sec[22], abs_sec[21], abs_sec[20],
                        abs_sec[19], abs_sec[18], abs_sec[17], abs_sec[16], abs_sec[15],
                        abs_sec[14], abs_sec[13], abs_sec[12], abs_sec[11], abs_sec[10],
                        abs_sec[9],  abs_sec[8],  abs_sec[7],  abs_sec[6],  abs_sec[5],
                        abs_sec[4],  abs_sec[3],  abs_sec[2],  abs_sec[1],  abs_sec[0]};
  assign o_out_data_sec = rate_sec[lane_q];   // lane_q <= 20 whenever o_out_valid

  SsKeccakF1600 u_perm (
    .i_clk(i_clk), .i_rst_n(i_rst_n), .i_clear(f_clear), .i_load(f_load), .i_load_sec(f_load_sec),
    .i_start(f_start), .o_busy(f_busy), .o_last(f_last), .o_done(f_done), .o_state_sec(f_state_sec)
  );

  always_ff @(posedge i_clk, negedge i_rst_n) begin
    if (!i_rst_n) begin
      st_q   <= ST_IDLE;
      mode_q <= MODE_SHA3_256;
      lane_q <= '0;
      fin_q  <= 1'b0;
      pad_q  <= 1'b0;
    end else if (i_stop) begin
      st_q   <= ST_IDLE;
      mode_q <= mode_q;
      lane_q <= '0;
      fin_q  <= 1'b0;
      pad_q  <= 1'b0;
    end else begin
      case (st_q)
        ST_IDLE: begin
          st_q   <= i_cmd_valid ? ST_ABSORB : ST_IDLE;
          mode_q <= i_cmd_valid ? i_cmd_mode : mode_q;
          lane_q <= '0;
          fin_q  <= 1'b0;
          pad_q  <= 1'b0;
        end
        ST_ABSORB: begin
          mode_q <= mode_q;
          if (!take_in) begin
            st_q   <= ST_ABSORB;
            lane_q <= lane_q;
            fin_q  <= fin_q;
            pad_q  <= pad_q;
          end else if (last_short) begin
            st_q   <= ST_PERM;           // the padded block is loaded: permute, then squeeze
            lane_q <= '0;
            fin_q  <= 1'b1;
            pad_q  <= 1'b0;
          end else if (lane_end) begin
            st_q   <= ST_PERM;           // a full block: permute, then more words or the pad word
            lane_q <= '0;
            fin_q  <= 1'b0;
            pad_q  <= last_full;
          end else if (last_full) begin
            st_q   <= ST_PAD;            // the empty last word goes in the next lane
            lane_q <= lane_q + 5'd1;
            fin_q  <= 1'b0;
            pad_q  <= 1'b0;
          end else begin
            st_q   <= ST_ABSORB;
            lane_q <= lane_q + 5'd1;
            fin_q  <= 1'b0;
            pad_q  <= 1'b0;
          end
        end
        ST_PAD: begin
          st_q   <= ST_PERM;
          mode_q <= mode_q;
          lane_q <= '0;
          fin_q  <= 1'b1;
          pad_q  <= 1'b0;
        end
        ST_PERM: begin
          mode_q <= mode_q;
          lane_q <= '0;
          fin_q  <= fin_q;
          pad_q  <= pad_q;
          if (!f_last) begin
            st_q <= ST_PERM;
          end else if (fin_q) begin
            st_q <= ST_SQUEEZE;
          end else if (pad_q) begin
            st_q <= ST_PAD;
          end else begin
            st_q <= ST_ABSORB;
          end
        end
        ST_SQUEEZE: begin
          mode_q <= mode_q;
          fin_q  <= fin_q;
          pad_q  <= 1'b0;
          if (!take_out) begin
            st_q   <= ST_SQUEEZE;
            lane_q <= lane_q;
          end else if (lane_end) begin
            st_q   <= ST_PERM;           // the next squeeze block
            lane_q <= '0;
          end else begin
            st_q   <= ST_SQUEEZE;
            lane_q <= lane_q + 5'd1;
          end
        end
        default: begin
          st_q   <= ST_IDLE;             // unreachable: bad_st clears the state in this same cycle
          mode_q <= mode_q;
          lane_q <= '0;
          fin_q  <= 1'b0;
          pad_q  <= 1'b0;
        end
      endcase
    end
  end
endmodule
`default_nettype wire
