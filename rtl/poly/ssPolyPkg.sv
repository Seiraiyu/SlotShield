// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ssPolyPkg: constants, op codes, latencies and the branch-free mod-q helpers of the ss 3
// polynomial units (design 1629, "Modular arithmetic"). Coefficients are plain integers in
// [0, q), as in the golden model: no Montgomery form, no lazy reduction. A polynomial is 128
// words of 24 bits, word i = {c[2i+1], c[2i]}. Every helper is mask arithmetic: no if, no ?:.
`default_nettype none
package ssPolyPkg;

  localparam int unsigned N_COEF = 256;            // coefficients per polynomial
  localparam int unsigned N_WORD = 128;            // words per polynomial
  localparam bit [12:0]   Q      = 13'd3329;
  localparam bit [12:0]   BARRETT_M = 13'd5039;    // floor(2^24 / q), SsModMul
  localparam bit [21:0]   COMP_M = 22'd2580335;    // ceil(2^34 / 2q), SsPolyElem's Compress_d

  // Latencies (design 1629 "Control interface"; plan 3.A decision 5). A unit's o_done is high
  // exactly *_CYCLES cycles after the cycle in which i_start was high.
  localparam int unsigned MUL_LAT       = 5;                                 // SsModMul, operands to product
  localparam int unsigned RD_LAT        = 2;                                 // SsPolyRam, address to data (3.B dec. 11)
  localparam int unsigned ELEM_LAT      = 4;                                 // SsPolyElem datapath
  localparam int unsigned ELEM_CYCLES   = N_WORD + RD_LAT + ELEM_LAT + 1;    // 135
  localparam int unsigned CBD_CYCLES    = N_WORD + 3;                        // 131, plus one per input stall
  localparam int unsigned SNTT_CYCLES_C = 3;                                 // SampleNTT: groups consumed + 3
  localparam int unsigned BF_LAT        = MUL_LAT + 2;                       // 7: SsNttBf, operands to results
  localparam int unsigned NTT_LAYER     = N_WORD / 2 + RD_LAT + BF_LAT;      // 73: 64 reads, then drain
  localparam int unsigned NTT_CYCLES    = 7 * NTT_LAYER + 1;                 // 512, NTT or INTT
  localparam int unsigned BM_LAT        = 2 * MUL_LAT + 2;                   // 12: SsPolyBasemul datapath
  localparam int unsigned BM_CYCLES     = N_WORD + RD_LAT + BM_LAT + 1;      // 143, either op
  localparam bit [11:0]   INTT_F        = 12'd3303;   // 128^-1 mod q (FIPS 203 Algorithm 10, last line)
  localparam bit [11:0]   INTT_FZ       = 12'd1652;   // 3303 * zeta^BitRev7(1) mod q = 3303 * 1729 mod q

  // SsPolyElem's operations, d folded in. Public: chosen by the sequencer, never by data.
  typedef enum logic [2:0] {
    ELEM_ADD      = 3'd0,
    ELEM_SUB      = 3'd1,
    ELEM_COMP1    = 3'd2,
    ELEM_COMP4    = 3'd3,
    ELEM_COMP10   = 3'd4,
    ELEM_DECOMP1  = 3'd5,
    ELEM_DECOMP4  = 3'd6,
    ELEM_DECOMP10 = 3'd7
  } elem_op_e;

  // SsNttBf's three butterflies (plan 3.B decision 3). Public: chosen by the layer and the op.
  typedef enum logic [1:0] {
    BF_CT      = 2'd0,   // NTT:            a + zeta b,    a - zeta b
    BF_GS      = 2'd1,   // INTT, len < 128: a + b,        zeta (b - a)
    BF_GS_LAST = 2'd2    // INTT, len = 128: 3303 (a + b), 1652 (b - a)
  } bf_mode_e;

  // The d of a compress or decompress op (1 for add and sub, where it is unused).
  function automatic logic [3:0] f_elem_d(input elem_op_e op);
    case (op)
      ELEM_COMP4, ELEM_DECOMP4:   return 4'd4;
      ELEM_COMP10, ELEM_DECOMP10: return 4'd10;
      default:                    return 4'd1;
    endcase
  endfunction

  // x mod q for x in [0, 2q): subtract q, then add it back under the sign mask.
  function automatic logic [11:0] f_csubq(input logic [12:0] x_sec);
    logic [13:0] y_sec;
    logic [13:0] r_sec;
    y_sec = {1'b0, x_sec} - {1'b0, Q};
    r_sec = y_sec + ({1'b0, Q} & {14{y_sec[13]}});
    return r_sec[11:0];
  endfunction

  // (a + b) mod q for a, b in [0, q).
  function automatic logic [11:0] f_addq(input logic [11:0] a_sec, input logic [11:0] b_sec);
    return f_csubq({1'b0, a_sec} + {1'b0, b_sec});
  endfunction

  // (a - b) mod q for a, b in [0, q): the difference, plus q under its sign mask.
  function automatic logic [11:0] f_subq(input logic [11:0] a_sec, input logic [11:0] b_sec);
    logic [13:0] y_sec;
    logic [13:0] r_sec;
    y_sec = {2'b0, a_sec} - {2'b0, b_sec};
    r_sec = y_sec + ({1'b0, Q} & {14{y_sec[13]}});
    return r_sec[11:0];
  endfunction

  // SamplePolyCBD_2 for one nibble b3b2b1b0 (FIPS 203 Algorithm 8): (b0 + b1) - (b2 + b3) mod q.
  // v is in [-2, 2] as 3-bit two's complement; sign-extend, then add q under the sign mask.
  function automatic logic [11:0] f_cbd2(input logic [3:0] n_sec);
    logic [2:0]  v_sec;
    logic [12:0] r_sec;
    v_sec = ({2'b0, n_sec[0]} + {2'b0, n_sec[1]}) - ({2'b0, n_sec[2]} + {2'b0, n_sec[3]});
    r_sec = {{10{v_sec[2]}}, v_sec} + (Q & {13{v_sec[2]}});
    return r_sec[11:0];
  endfunction

  // A 24-bit two-way select on a PUBLIC select bit (a bank or half chosen by an address or a
  // layer), as mask arithmetic, so no secret word ever sits on a line with a ?: (plan 3.B).
  function automatic logic [23:0] f_sel24(input logic s, input logic [23:0] d0_sec, input logic [23:0] d1_sec);
    return (d0_sec & {24{~s}}) | (d1_sec & {24{s}});
  endfunction

endpackage
`default_nettype wire
