// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_golden_pkg: the SystemVerilog face of the SlotShield golden model (design 1595).
// The C is in verif/golden/*.c; a job lists those three files in its `dpi` key.
// Byte order (the one convention to know): byte i of a FIPS 203 byte array is
// bits [8i+7:8i] of the packed vector. Byte 0 is the least significant byte.
// Packed vectors only (Annex H.7.6): RyuSim refuses unpacked DPI arrays
// (RyuSimAlt #849) and packed is the design choice anyway (Q2286).
// VERIFICATION ONLY: the model is not constant-time and never ships.
package ss_golden_pkg;

  localparam int unsigned SS_SEED_BYTES = 32;    // d, z, m
  localparam int unsigned SS_EK_BYTES   = 1184;  // ML-KEM-768 encapsulation key
  localparam int unsigned SS_DK_BYTES   = 2400;  // ML-KEM-768 decapsulation key
  localparam int unsigned SS_CT_BYTES   = 1088;  // ML-KEM-768 ciphertext
  localparam int unsigned SS_K_BYTES    = 32;    // shared secret
  localparam int unsigned SS_MAX_BYTES  = SS_DK_BYTES;
  localparam int          SS_GOLDEN_MAGIC = 32'h5353474D;  // "SSGM", from ss_golden_selftest()

  // ss 3 (design 1629, plan 3.A): polynomials. A polynomial is 256 coefficients of 12 bits,
  // coefficient i at bits [12i+11:12i]; that is also word i/2 of an RTL bank.
  localparam int unsigned SS_POLY_BITS    = 12 * 256;
  localparam int unsigned SS_CBD_BYTES    = 128;   // SamplePolyCBD_2 input: 64 * eta bytes
  localparam int unsigned SS_XOF_MAX      = 1344;  // 8 SHAKE128 blocks: the longest stream a bench feeds
  localparam int unsigned SS_RHO_IN_BYTES = 34;    // SampleNTT seed: rho || j || i

  import "DPI-C" function int  ss_golden_selftest();
  import "DPI-C" function void ss_golden_echo(
    input bit [8*SS_MAX_BYTES-1:0] in, output bit [8*SS_MAX_BYTES-1:0] out);
  import "DPI-C" function void ss_golden_mlkem768_keygen(
    input bit [8*SS_SEED_BYTES-1:0] d, input bit [8*SS_SEED_BYTES-1:0] z,
    output bit [8*SS_EK_BYTES-1:0] ek, output bit [8*SS_DK_BYTES-1:0] dk);
  import "DPI-C" function void ss_golden_mlkem768_encaps(
    input bit [8*SS_EK_BYTES-1:0] ek, input bit [8*SS_SEED_BYTES-1:0] m,
    output bit [8*SS_CT_BYTES-1:0] c, output bit [8*SS_K_BYTES-1:0] k);
  import "DPI-C" function void ss_golden_mlkem768_decaps(
    input bit [8*SS_DK_BYTES-1:0] dk, input bit [8*SS_CT_BYTES-1:0] c,
    output bit [8*SS_K_BYTES-1:0] k);
  import "DPI-C" function int  ss_golden_mlkem768_ek_check(input bit [8*SS_EK_BYTES-1:0] ek);
  import "DPI-C" function int  ss_golden_mlkem768_dk_check(input bit [8*SS_DK_BYTES-1:0] dk);

  import "DPI-C" function void ss_golden_ntt(
    input bit [SS_POLY_BITS-1:0] f, output bit [SS_POLY_BITS-1:0] fh);
  import "DPI-C" function void ss_golden_ntt_inv(
    input bit [SS_POLY_BITS-1:0] fh, output bit [SS_POLY_BITS-1:0] f);
  import "DPI-C" function void ss_golden_basemul(
    input bit [SS_POLY_BITS-1:0] fh, input bit [SS_POLY_BITS-1:0] gh, output bit [SS_POLY_BITS-1:0] hh);
  import "DPI-C" function int  ss_golden_compress(input int x, input int d);
  import "DPI-C" function int  ss_golden_decompress(input int y, input int d);
  import "DPI-C" function void ss_golden_cbd2(
    input bit [8*SS_CBD_BYTES-1:0] b, output bit [SS_POLY_BITS-1:0] f);
  // ss 5 (plan 5.B Task 5): ByteEncode_d and ByteDecode_d (Algorithms 5, 6), d = 1, 4, 10, 12. b is
  // 384 bytes; ByteEncode_d fills the first 32*d. ByteDecode_12 reduces every value mod q.
  import "DPI-C" function void ss_golden_byte_encode(
    input bit [SS_POLY_BITS-1:0] f, input int d, output bit [8*384-1:0] b);
  import "DPI-C" function void ss_golden_byte_decode(
    input bit [8*384-1:0] b, input int d, output bit [SS_POLY_BITS-1:0] f);
  // Algorithm 7 on the first n bytes of b: returns the bytes consumed, or 0 if b ran out first.
  import "DPI-C" function int  ss_golden_sample_ntt_stream(
    input bit [8*SS_XOF_MAX-1:0] b, input int n, output bit [SS_POLY_BITS-1:0] a);
  // SampleNTT(seed): squeezes SS_XOF_MAX bytes of SHAKE128(seed) into stream and samples them.
  import "DPI-C" function int  ss_golden_sample_ntt_seed(
    input bit [8*SS_RHO_IN_BYTES-1:0] seed, output bit [8*SS_XOF_MAX-1:0] stream,
    output bit [SS_POLY_BITS-1:0] a);

  // ---- FIPS 202 (design 1630, "Golden model additions"; plan ss 2.A) ----
  // Mode codes: the SSKH files' mode byte, the C's SS_MODE_*, and ssKeccakPkg::mode_e (2.B).
  localparam int SS_MODE_SHA3_256 = 0;
  localparam int SS_MODE_SHA3_512 = 1;
  localparam int SS_MODE_SHAKE128 = 2;
  localparam int SS_MODE_SHAKE256 = 3;

  // Keccak-f[1600] on a packed state: lane (x, y) is bits [64*(x+5y) +: 64].
  import "DPI-C" function void ss_golden_keccak_f1600(input bit [1599:0] s_in, output bit [1599:0] s_out);
  // A streaming sponge, fed as the Keccak core is: 64-bit words, byte j at bits [8j+7:8j].
  import "DPI-C" function int  ss_golden_sponge_new(input int mode);   // a handle, or -1 if none is free
  import "DPI-C" function void ss_golden_sponge_absorb(input int h, input bit [63:0] w, input int nbytes);
  import "DPI-C" function void ss_golden_sponge_finish(input int h);   // pad and permute
  import "DPI-C" function void ss_golden_sponge_squeeze(input int h, output bit [63:0] w);
  import "DPI-C" function void ss_golden_sponge_free(input int h);
  // The Keccak call recorder: bracket one ML-KEM call with begin/end, then read the calls back.
  import "DPI-C" function void ss_golden_trace_begin();
  import "DPI-C" function int  ss_golden_trace_end();                  // calls recorded, or -1 on overflow
  import "DPI-C" function void ss_golden_trace_call(input int i, output int mode, output int in_bytes,
                                                    output int out_bytes);
  import "DPI-C" function void ss_golden_trace_in_word(input int i, input int k, output bit [63:0] w);
  import "DPI-C" function void ss_golden_trace_out_word(input int i, input int k, output bit [63:0] w);

  // ---- The polynomial trace (design 1629 "UVM KAT-green"; plan ss 3.C) ----
  // Bracket one ML-KEM call with begin/end, then read its records by index. Kinds: the C's SS_PT_*.
  // Not ss_golden_trace_*: those names are the Keccak call recorder's (ss 2.A).
  localparam int SS_PT_NTT         = 0;
  localparam int SS_PT_INTT        = 1;
  localparam int SS_PT_BASEMUL     = 2;
  localparam int SS_PT_BASEMUL_ACC = 3;
  localparam int SS_PT_ADD         = 4;
  localparam int SS_PT_SUB         = 5;
  localparam int SS_PT_COMPRESS    = 6;
  localparam int SS_PT_DECOMPRESS  = 7;
  localparam int SS_PT_CBD         = 8;
  localparam int SS_PT_SAMPLE_NTT  = 9;
  localparam int SS_PT_KINDS       = 10;
  import "DPI-C" function void ss_golden_ptrace_begin();
  import "DPI-C" function int  ss_golden_ptrace_end();                 // records, or -1 on overflow
  import "DPI-C" function void ss_golden_ptrace_get(input int i, output int kind, output int d,
    output bit [SS_POLY_BITS-1:0] f, output bit [SS_POLY_BITS-1:0] g, output bit [SS_POLY_BITS-1:0] a,
    output bit [SS_POLY_BITS-1:0] out, output int nbytes, output int used);
  import "DPI-C" function void ss_golden_ptrace_bytes(input int i, output bit [8*SS_XOF_MAX-1:0] b);
endpackage
