// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
/* ss_golden_dpi.c: the DPI-C face of the SlotShield golden model (design 1595).
 * The only file that includes svdpi.h. Every argument is a packed bit vector
 * (IEEE 1800-2017 Annex H.7.6, svBitVecVal* on this side); unpacked arrays are
 * refused by RyuSim (RyuSimAlt #849) and packed is the design choice (Q2286).
 * Byte order: byte i of a FIPS 203 byte array is bits [8i+7:8i] of the vector,
 * so bits [31:0] (byte 0 lowest) are word 0. Read with shifts, so the host's
 * endianness never matters. VERIFICATION ONLY. */
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include "svdpi.h"
#include "ss_fips202.h"
#include "ss_mlkem.h"

#define SS_GOLDEN_MAGIC 0x5353474D /* "SSGM": ss_golden_pkg::SS_GOLDEN_MAGIC */

static void from_sv(uint8_t *b, const svBitVecVal *v, size_t n) {
  for (size_t i = 0; i < n; i++) b[i] = (uint8_t)(v[i / 4] >> (8 * (i % 4)));
}

static void to_sv(svBitVecVal *v, const uint8_t *b, size_t n) {
  for (size_t w = 0; w < (n + 3) / 4; w++) v[w] = 0;
  for (size_t i = 0; i < n; i++) v[i / 4] |= (svBitVecVal)b[i] << (8 * (i % 4));
}

/* A polynomial is 256 coefficients of 12 bits, coefficient i at bits [12i+11:12i]: 96 words. */
#define SS_POLY_WORDS 96
#define SS_XOF_MAX    1344 /* ss_golden_pkg::SS_XOF_MAX */

static void poly_from_sv(ss_poly *f, const svBitVecVal *v) {
  for (unsigned i = 0; i < SS_MLKEM_N; i++) {
    unsigned bit = 12 * i, w = bit / 32, s = bit % 32;
    uint64_t pair = (uint64_t)v[w] | (w + 1 < SS_POLY_WORDS ? (uint64_t)v[w + 1] << 32 : 0);
    f->c[i] = (uint16_t)((pair >> s) & 0xfffu);
  }
}

static void poly_to_sv(svBitVecVal *v, const ss_poly *f) {
  for (unsigned w = 0; w < SS_POLY_WORDS; w++) v[w] = 0;
  for (unsigned i = 0; i < SS_MLKEM_N; i++) {
    unsigned bit = 12 * i, w = bit / 32, s = bit % 32;
    uint64_t x = (uint64_t)(f->c[i] & 0xfffu) << s;
    v[w] |= (svBitVecVal)x;
    if (w + 1 < SS_POLY_WORDS) v[w + 1] |= (svBitVecVal)(x >> 32);
  }
}

/* SHA3-256 of the empty string (FIPS 202 example value). The magic proves the C
 * is linked; a wrong digest (returns 1) points at Keccak before any ML-KEM case. */
int ss_golden_selftest(void) {
  static const uint8_t want[32] = {
    0xa7, 0xff, 0xc6, 0xf8, 0xbf, 0x1e, 0xd7, 0x66, 0x51, 0xc1, 0x47, 0x56, 0xa0, 0x61, 0xd6, 0x62,
    0xf5, 0x80, 0xff, 0x4d, 0xe4, 0x3b, 0x49, 0xfa, 0x82, 0xd8, 0x0a, 0x4b, 0x80, 0xf8, 0x43, 0x4a,
  };
  uint8_t got[32];
  ss_sha3_256(got, NULL, 0);
  return memcmp(got, want, 32) == 0 ? SS_GOLDEN_MAGIC : 1;
}

/* DPI marshalling check, no crypto: out byte i = in byte i XOR (i mod 256).
 * If this fails, the fault is in passing 19200-bit vectors, not in the model. */
void ss_golden_echo(const svBitVecVal *in, svBitVecVal *out) {
  static uint8_t b[SS_MLKEM768_DK_BYTES];
  from_sv(b, in, sizeof b);
  for (size_t i = 0; i < sizeof b; i++) b[i] ^= (uint8_t)i;
  to_sv(out, b, sizeof b);
}

void ss_golden_mlkem768_keygen(const svBitVecVal *d, const svBitVecVal *z, svBitVecVal *ek, svBitVecVal *dk) {
  uint8_t bd[32], bz[32], bek[SS_MLKEM768_EK_BYTES], bdk[SS_MLKEM768_DK_BYTES];
  from_sv(bd, d, 32);
  from_sv(bz, z, 32);
  ss_mlkem768_keygen_internal(bek, bdk, bd, bz);
  to_sv(ek, bek, sizeof bek);
  to_sv(dk, bdk, sizeof bdk);
}

void ss_golden_mlkem768_encaps(const svBitVecVal *ek, const svBitVecVal *m, svBitVecVal *c, svBitVecVal *k) {
  uint8_t bek[SS_MLKEM768_EK_BYTES], bm[32], bc[SS_MLKEM768_CT_BYTES], bk[32];
  from_sv(bek, ek, sizeof bek);
  from_sv(bm, m, 32);
  ss_mlkem768_encaps_internal(bk, bc, bek, bm);
  to_sv(c, bc, sizeof bc);
  to_sv(k, bk, 32);
}

void ss_golden_mlkem768_decaps(const svBitVecVal *dk, const svBitVecVal *c, svBitVecVal *k) {
  uint8_t bdk[SS_MLKEM768_DK_BYTES], bc[SS_MLKEM768_CT_BYTES], bk[32];
  from_sv(bdk, dk, sizeof bdk);
  from_sv(bc, c, sizeof bc);
  ss_mlkem768_decaps_internal(bk, bdk, bc);
  to_sv(k, bk, 32);
}

int ss_golden_mlkem768_ek_check(const svBitVecVal *ek) {
  uint8_t bek[SS_MLKEM768_EK_BYTES];
  from_sv(bek, ek, sizeof bek);
  return ss_mlkem768_ek_check(bek);
}

int ss_golden_mlkem768_dk_check(const svBitVecVal *dk) {
  uint8_t bdk[SS_MLKEM768_DK_BYTES];
  from_sv(bdk, dk, sizeof bdk);
  return ss_mlkem768_dk_check(bdk);
}

/* ss 3 (design 1629, plan 3.A): the building blocks the polynomial RTL is checked against. */
void ss_golden_ntt(const svBitVecVal *f, svBitVecVal *fh) {
  ss_poly p;
  poly_from_sv(&p, f);
  ss_mlkem_ntt(&p);
  poly_to_sv(fh, &p);
}

void ss_golden_ntt_inv(const svBitVecVal *fh, svBitVecVal *f) {
  ss_poly p;
  poly_from_sv(&p, fh);
  ss_mlkem_ntt_inv(&p);
  poly_to_sv(f, &p);
}

void ss_golden_basemul(const svBitVecVal *fh, const svBitVecVal *gh, svBitVecVal *hh) {
  ss_poly a, b, c;
  poly_from_sv(&a, fh);
  poly_from_sv(&b, gh);
  ss_mlkem_multiply_ntts(&c, &a, &b);
  poly_to_sv(hh, &c);
}

int ss_golden_compress(int x, int d) { return ss_mlkem_compress((uint16_t)x, (unsigned)d); }

int ss_golden_decompress(int y, int d) { return ss_mlkem_decompress((uint16_t)y, (unsigned)d); }

void ss_golden_cbd2(const svBitVecVal *b, svBitVecVal *f) {
  uint8_t bb[128];
  ss_poly p;
  from_sv(bb, b, sizeof bb);
  ss_mlkem_sample_cbd2(&p, bb);
  poly_to_sv(f, &p);
}

int ss_golden_sample_ntt_stream(const svBitVecVal *b, int n, svBitVecVal *a) {
  static uint8_t bb[SS_XOF_MAX];
  ss_poly p;
  size_t used = 0;
  memset(&p, 0, sizeof p);
  from_sv(bb, b, sizeof bb);
  if (n > 0 && n <= SS_XOF_MAX) used = ss_mlkem_sample_ntt_stream(&p, bb, (size_t)n);
  poly_to_sv(a, &p);
  return (int)used;
}

int ss_golden_sample_ntt_seed(const svBitVecVal *seed, svBitVecVal *stream, svBitVecVal *a) {
  static uint8_t bb[SS_XOF_MAX];
  uint8_t s[34];
  ss_poly p;
  size_t used;
  memset(&p, 0, sizeof p);
  from_sv(s, seed, sizeof s);
  ss_shake128(bb, sizeof bb, s, sizeof s);
  used = ss_mlkem_sample_ntt_stream(&p, bb, sizeof bb);
  to_sv(stream, bb, sizeof bb);
  poly_to_sv(a, &p);
  return (int)used;
}
