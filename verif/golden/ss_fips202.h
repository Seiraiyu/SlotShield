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
  int trace_id;  /* this sponge's slot in the call recorder, or -1 (design 1630) */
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

/* FIPS 202 mode codes, as ssKeccakPkg::mode_e and the SSKH files (design 1630). */
#define SS_MODE_SHA3_256 0
#define SS_MODE_SHA3_512 1
#define SS_MODE_SHAKE128 2
#define SS_MODE_SHAKE256 3
int ss_keccak_mode(unsigned rate, uint8_t pad); /* the mode code, or -1 */

/* The Keccak call recorder (design 1630, "Golden model additions"). While armed,
 * every sponge started by ss_keccak_init is one call: its mode, every byte it
 * absorbed and every byte squeezed from it. Off, it costs one test per call and
 * changes no output. */
#define SS_TRACE_CALLS 64
#define SS_TRACE_BYTES 2400
typedef struct {
  int mode;          /* SS_MODE_*, or -1 until the sponge is finished */
  unsigned in_n;     /* bytes absorbed */
  unsigned out_n;    /* bytes squeezed */
  uint8_t in[SS_TRACE_BYTES];
  uint8_t out[SS_TRACE_BYTES];
} ss_trace_call;

void ss_trace_begin(void);                  /* arm, and forget earlier calls */
int ss_trace_end(void);                     /* disarm: calls recorded, or -1 on overflow */
const ss_trace_call *ss_trace_get(int i);   /* NULL when i is out of range */

#endif
