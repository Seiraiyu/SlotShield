// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ssMlkemPkg: the ML-KEM-768 engine's job format, buffer layout, micro-op encoding and cycle-model
// constants (design 1738, "Job format" and "The program"; plan ss 5.A). One source for the RTL
// (plan 5.B), the program generator rtl/mlkem/tools/mlkem_prog.py and the host header it writes,
// sw/include/ssmlkem_job.h. Everything here is public. A word is 64 bits, byte j at bits [8j+7:8j];
// every address below is a word address.
`default_nettype none
package ssMlkemPkg;
  // ---- Job format: one job per H2C packet, one completion per C2H packet ----
  // Request word 0: [15:0] REQ_MAGIC, [23:16] VERSION, [31:24] op, [63:32] tag (public by contract).
  // Response word 0: the same with RSP_MAGIC. Word 1: [7:0] status, [31:8] sample_cycles,
  // [63:32] job_cycles, both counters saturating.
  localparam bit [15:0] REQ_MAGIC = 16'h4A53;   // bytes "SJ"
  localparam bit [15:0] RSP_MAGIC = 16'h5253;   // bytes "SR"
  localparam bit [7:0]  VERSION   = 8'd1;

  localparam bit [7:0] OP_KEYGEN  = 8'd1;
  localparam bit [7:0] OP_ENCAPS  = 8'd2;
  localparam bit [7:0] OP_DECAPS  = 8'd3;
  localparam bit [7:0] OP_EKCHECK = 8'd4;
  localparam bit [7:0] OP_DKCHECK = 8'd5;

  localparam bit [7:0] ST_OK         = 8'h00;
  localparam bit [7:0] ST_EK_INVALID = 8'h01;   // FIPS 203 7.2 modulus check failed
  localparam bit [7:0] ST_DK_INVALID = 8'h02;   // FIPS 203 7.3 hash check failed
  localparam bit [7:0] ST_BAD_HEADER = 8'h80;   // magic or version
  localparam bit [7:0] ST_BAD_OP     = 8'h81;
  localparam bit [7:0] ST_BAD_LENGTH = 8'h82;   // tlast early or late for the op
  localparam bit [7:0] ST_ENGINE_FAULT = 8'h83; // the job's engine was reset, or no engine is on: run it again

  localparam bit [23:0] SAMPLE_CYCLES_MAX = 24'hFF_FFFF;    // saturated value
  localparam bit [31:0] JOB_CYCLES_MAX    = 32'hFFFF_FFFF;  // saturated value

  // Packet lengths in words, header included.
  localparam int unsigned REQ_WORDS_KEYGEN  = 9;     //   72 bytes: header, d, z
  localparam int unsigned REQ_WORDS_ENCAPS  = 153;   // 1224 bytes: header, ek, m
  localparam int unsigned REQ_WORDS_DECAPS  = 437;   // 3496 bytes: header, dk, c
  localparam int unsigned REQ_WORDS_EKCHECK = 149;   // 1192 bytes: header, ek
  localparam int unsigned REQ_WORDS_DKCHECK = 301;   // 2408 bytes: header, dk
  localparam int unsigned RSP_WORDS_KEYGEN  = 450;   // 3600 bytes: header (2), ek, dk
  localparam int unsigned RSP_WORDS_ENCAPS  = 142;   // 1136 bytes: header, c, K
  localparam int unsigned RSP_WORDS_DECAPS  = 6;     //   48 bytes: header, K
  localparam int unsigned RSP_WORDS_CHECK   = 2;     //   16 bytes: header only (checks, errors)

  // ---- Memories ----
  localparam int unsigned BUF_WORDS  = 512;   // IBUF and OBUF
  localparam int unsigned SEED_WORDS = 32;    // the seed file
  localparam int unsigned N_SLOTS    = 12;    // polynomial slots (design 1828; ten before the overlap)

  // IBUF: word 0 is the request header.
  localparam int unsigned IB_KG_D   = 1;      // KEYGEN: d
  localparam int unsigned IB_KG_Z   = 5;      //         z
  localparam int unsigned IB_EK     = 1;      // ENCAPS, EKCHECK: ek = ByteEncode_12(t-hat) || rho
  localparam int unsigned IB_EK_RHO = 145;    //         rho inside ek
  localparam int unsigned IB_EN_M   = 149;    // ENCAPS: m
  localparam int unsigned IB_DK     = 1;      // DECAPS, DKCHECK: dk = dk_pke || ek || h || z
  localparam int unsigned IB_DK_EK  = 145;    //         ek inside dk
  localparam int unsigned IB_DK_RHO = 289;    //         rho inside that ek
  localparam int unsigned IB_DK_H   = 293;    //         h = H(ek)
  localparam int unsigned IB_DK_Z   = 297;    //         z
  localparam int unsigned IB_DE_C   = 301;    // DECAPS: c, right after z, so z || c is one region
  // OBUF: words 0-1 are the response header, which SsMlkemSend builds.
  localparam int unsigned OB_PAYLOAD  = 2;
  localparam int unsigned OB_KG_EK    = 2;    // KEYGEN: ek
  localparam int unsigned OB_KG_RHO   = 146;  //         rho inside ek
  localparam int unsigned OB_KG_DK    = 150;  //         dk: dk_pke
  localparam int unsigned OB_KG_DK_EK = 294;  //             ek
  localparam int unsigned OB_KG_DK_H  = 442;  //             H(ek)
  localparam int unsigned OB_KG_DK_Z  = 446;  //             z
  localparam int unsigned OB_EN_C     = 2;    // ENCAPS: c
  localparam int unsigned OB_EN_K     = 138;  //         K
  localparam int unsigned OB_DE_K     = 2;    // DECAPS: K
  localparam int unsigned OB_DE_CP    = 6;    //         c', the re-encryption (scratch, never sent)
  // Seed file: 4 words each. rho || sigma, m || h and K || r are each one 8-word region.
  localparam int unsigned SD_RHO   = 0;
  localparam int unsigned SD_SIGMA = 4;
  localparam int unsigned SD_M     = 8;       // m (ENCAPS) or m' (DECAPS)
  localparam int unsigned SD_H     = 12;
  localparam int unsigned SD_K     = 16;      // K or K'
  localparam int unsigned SD_R     = 20;      // r or r'
  localparam int unsigned SD_KBAR  = 24;      // K-bar (DECAPS); H(ek) scratch for the hash check before it

  // ---- Micro-ops (design 1738, "The program") ----
  typedef enum logic [3:0] {
    U_END     = 4'd0,
    U_POLY    = 4'd1,
    U_CBD     = 4'd2,
    U_SAMPLE  = 4'd3,
    U_HASH    = 4'd4,
    U_ENCODE  = 4'd5,
    U_DECODE  = 4'd6,
    U_CMP     = 4'd7,
    U_SELECT  = 4'd8,
    U_MASK    = 4'd9,
    U_COPY    = 4'd10,
    U_RESPOND = 4'd11,
    U_WIPE    = 4'd12
  } uop_kind_e;

  typedef enum logic [3:0] {
    P_NTT    = 4'd0,
    P_INTT   = 4'd1,
    P_BM     = 4'd2,
    P_BMACC  = 4'd3,
    P_ADD    = 4'd4,
    P_SUB    = 4'd5,
    P_COMP   = 4'd6,
    P_DECOMP = 4'd7
  } poly_op_e;

  typedef enum logic [1:0] {
    SP_IBUF = 2'd0,
    SP_OBUF = 2'd1,
    SP_SEED = 2'd2,
    SP_SLOT = 2'd3
  } space_e;

  typedef enum logic [1:0] {
    FL_NONE   = 2'd0,
    FL_EK     = 2'd1,
    FL_DK     = 2'd2,
    FL_REJECT = 2'd3
  } flag_e;

  // The units that run side by side (design 1828, "How it works"): bit positions in wait_on, o_start and
  // o_busy. mlkem_sched.py's UNITS is the same list.
  localparam int unsigned N_UNITS = 6;
  typedef enum logic [2:0] {
    UN_NTT = 3'd0,   // POLY NTT, INTT
    UN_BM  = 3'd1,   // POLY BM, BMACC
    UN_EL  = 3'd2,   // POLY ADD, SUB, COMP, DECOMP
    UN_HIO = 3'd3,   // HASH, CBD, SAMPLE
    UN_COD = 3'd4,   // ENCODE, DECODE
    UN_MOV = 3'd5    // CMP, SELECT, MASK, COPY
  } unit_e;

  // One micro-op. wait_on is its wait mask: it starts when every unit named there is idle, its own
  // included (RESPOND and WIPE name all six). Field use by kind (a, b, d are operands: a space and an address):
  //   POLY    op = poly_op_e; a = f, b = g, d = result (BMACC: d += f o g); tail0 = d of COMP, DECOMP
  //   CBD     a = 32-byte seed (n = 4); tail0 = nonce N (tail_len 1); d = slot
  //   SAMPLE  a = rho (n = 4); tail0, tail1 = the two index bytes (tail_len 2); d = slot
  //   HASH    op = ssKeccakPkg::mode_e; absorbs n words at a, then the tail bytes; d = output,
  //           b_addr = output words
  //   ENCODE  op = d (1, 4, 10, 12); a = slot; d = 4*op words
  //   DECODE  op = d; a = 4*op words; d = slot; at d = 12 a modulus failure sets flag (FL_NONE: ignored)
  //   CMP     flag |= (n words at a != n words at b)
  //   SELECT  d = flag ? b : a, n words, by mask arithmetic
  //   MASK    d = flag ? 0 : d, n words, by mask arithmetic
  //   COPY    d = a, n words
  //   RESPOND, WIPE, END: no fields
  typedef struct packed {
    logic [5:0] wait_on;
    uop_kind_e  kind;
    logic [3:0] op;
    space_e     a_sp;
    logic [8:0] a_addr;
    space_e     b_sp;
    logic [8:0] b_addr;
    space_e     d_sp;
    logic [8:0] d_addr;
    logic [8:0] n;
    logic [1:0] tail_len;
    logic [7:0] tail0;
    logic [7:0] tail1;
    flag_e      flag;
  } uop_t;
  localparam int unsigned UOP_BITS = 76;

  // ---- Cycle model (plan 7.B: pinned from the RTL; every engine job checks it exactly) ----
  // A unit takes a fixed number of cycles from start to done, except SAMPLE, whose time depends on rho
  // only. mlkem_sched.py's replay() and ss_mlkem_prog_exec.c turn those times and the wait masks into
  // job_cycles. POLY micro-ops take ss 3's unit formulas at ENG_RD_LAT: NTT 526, BM 145, ELEM 137.
  localparam int unsigned LAT_SEQ    = 2;    // two starts are at least this far apart (FETCH, ISSUE), and a
                                             // unit's done to the next start that waited for it
  localparam int unsigned LAT_HASH_C = 4;    // SsMlkemHashIo: start to the Keccak command (FIFO fill)
  // ENG_RD_LAT: poly read data at a unit, ssPolyPkg::RD_LAT + SsMlkemPolyFile's address and data registers
  localparam int unsigned ENG_RD_LAT = 4;
  localparam int unsigned LAT_ENC_C  = 6;    // ENCODE: 128 poly words plus this (SsMlkemCodecCtrl)
  localparam int unsigned LAT_DEC_C  = 5;    // DECODE: 128 poly words plus this
  localparam int unsigned LAT_MOVE_C = 4;    // CMP, SELECT, MASK, COPY: n words plus this (SsMlkemCmp)
  // The time line around a job, all public (ss_mlkem_timeline.svh predicts every answer with it):
  localparam int unsigned LAT_FULL     = 2;    // a request's last beat to its bank counting as full
  localparam int unsigned LAT_NEXT     = 132;  // RESPOND's pulse to the sequencer looking for the next job
  localparam int unsigned LAT_NEXT_ERR = 1;    // the same after a bad packet, which ran no program
  localparam int unsigned LAT_SEND_C   = 3;    // SsMlkemSend leaving idle to its first beat
  localparam int unsigned LAT_BANK     = 513;  // an answer's last beat, or RESPOND, to the bank wiped and free
  localparam int unsigned LAT_E2E_C    = 7;    // idle engine: last request beat to last response beat is J + W + this
endpackage
`default_nettype wire
