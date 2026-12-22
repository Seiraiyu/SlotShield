// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
/* ss_fips202.h: Keccak-f[1600] and the FIPS 202 functions ML-KEM uses.
 * SlotShield golden model (design 1595). VERIFICATION ONLY: not constant-time,
 * not hardened, never shipped in the driver, library or provider.
 * Written from FIPS 202 (August 2015); not copied from any implementation.
 * */
#ifndef SS_FIPS202_H
#define SS_FIPS202_H

#include <stddef.h>
#include <stdint.h>

/* A sponge (FIPS 202 §4). Lane (x, y) is s[x + 5*y]. Byte i of the state is
 * byte i % 8 (little-endian) of lane i / 8, as FIPS 202 §B.1 specifies. */
typedef struct {
  uint64_t s[25];
  unsigned rate; /* r/8 bytes: 168 SHAKE128, 136 SHA3-256 and SHAKE256, 72 SHA3-512 */
  unsigned pos;  /* next byte of the rate to absorb or squeeze */
} ss_keccak_ctx;

void ss_keccak_f1600(uint64_t s[25]);                              /* §3.3, 24 rounds */
void ss_keccak_init(ss_keccak_ctx *c, unsigned rate);
void ss_keccak_absorb(ss_keccak_ctx *c, const uint8_t *in, size_t n);
void ss_keccak_finish(ss_keccak_ctx *c, uint8_t pad);              /* 0x06 SHA3, 0x1F SHAKE */
void ss_keccak_squeeze(ss_keccak_ctx *c, uint8_t *out, size_t n);  /* call again to continue */

void ss_sha3_256(uint8_t out[32], const uint8_t *in, size_t n);
void ss_sha3_512(uint8_t out[64], const uint8_t *in, size_t n);
void ss_shake128(uint8_t *out, size_t outn, const uint8_t *in, size_t n);
void ss_shake256(uint8_t *out, size_t outn, const uint8_t *in, size_t n);

#endif
