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
