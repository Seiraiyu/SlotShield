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
  // Algorithm 7 on the first n bytes of b: returns the bytes consumed, or 0 if b ran out first.
  import "DPI-C" function int  ss_golden_sample_ntt_stream(
    input bit [8*SS_XOF_MAX-1:0] b, input int n, output bit [SS_POLY_BITS-1:0] a);
  // SampleNTT(seed): squeezes SS_XOF_MAX bytes of SHAKE128(seed) into stream and samples them.
  import "DPI-C" function int  ss_golden_sample_ntt_seed(
    input bit [8*SS_RHO_IN_BYTES-1:0] seed, output bit [8*SS_XOF_MAX-1:0] stream,
    output bit [SS_POLY_BITS-1:0] a);

endpackage
