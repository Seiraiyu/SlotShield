// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
/* ss_fips202.c: Keccak-f[1600], SHA3-256/512, SHAKE128/256 (FIPS 202).
 * SlotShield golden model (design 1595). VERIFICATION ONLY: not constant-time,
 * not hardened, never shipped. Written from FIPS 202; not copied from any
 * implementation. */
#include <string.h>
#include "ss_fips202.h"

/* ι round constants RC[ir] (FIPS 202 §3.2.5, Algorithm 6). */
static const uint64_t RC[24] = {
  0x0000000000000001ull, 0x0000000000008082ull, 0x800000000000808Aull, 0x8000000080008000ull,
  0x000000000000808Bull, 0x0000000080000001ull, 0x8000000080008081ull, 0x8000000000008009ull,
  0x000000000000008Aull, 0x0000000000000088ull, 0x0000000080008009ull, 0x000000008000000Aull,
  0x000000008000808Bull, 0x800000000000008Bull, 0x8000000000008089ull, 0x8000000000008003ull,
  0x8000000000008002ull, 0x8000000000000080ull, 0x000000000000800Aull, 0x800000008000000Aull,
  0x8000000080008081ull, 0x8000000000008080ull, 0x0000000080000001ull, 0x8000000080008008ull,
};

/* ρ offsets for lane (x, y), indexed x + 5*y (FIPS 202 §3.2.2, Table 2). */
static const unsigned RHO[25] = {
   0,  1, 62, 28, 27,
  36, 44,  6, 55, 20,
   3, 10, 43, 25, 39,
  41, 45, 15, 21,  8,
  18,  2, 61, 56, 14,
};

static uint64_t rotl(uint64_t v, unsigned r) { return r ? (v << r) | (v >> (64 - r)) : v; }

void ss_keccak_f1600(uint64_t a[25]) {
  for (int round = 0; round < 24; round++) {
    uint64_t c[5], d[5], b[25];
    /* θ (§3.2.1) */
    for (int x = 0; x < 5; x++) c[x] = a[x] ^ a[x + 5] ^ a[x + 10] ^ a[x + 15] ^ a[x + 20];
    for (int x = 0; x < 5; x++) d[x] = c[(x + 4) % 5] ^ rotl(c[(x + 1) % 5], 1);
    for (int i = 0; i < 25; i++) a[i] ^= d[i % 5];
    /* ρ then π (§3.2.2, §3.2.3): lane (x, y) rotated moves to (y, 2x + 3y) */
    for (int x = 0; x < 5; x++)
      for (int y = 0; y < 5; y++)
        b[y + 5 * ((2 * x + 3 * y) % 5)] = rotl(a[x + 5 * y], RHO[x + 5 * y]);
    /* χ (§3.2.4) */
    for (int x = 0; x < 5; x++)
      for (int y = 0; y < 5; y++)
        a[x + 5 * y] = b[x + 5 * y] ^ (~b[(x + 1) % 5 + 5 * y] & b[(x + 2) % 5 + 5 * y]);
    /* ι (§3.2.5) */
    a[0] ^= RC[round];
  }
}

/* The call recorder (design 1630). trace_n counts calls since ss_trace_begin. */
static ss_trace_call trace[SS_TRACE_CALLS];
static int trace_armed, trace_n, trace_overflow;

void ss_trace_begin(void) {
  trace_armed = 1;
  trace_n = 0;
  trace_overflow = 0;
}

int ss_trace_end(void) {
  trace_armed = 0;
  return trace_overflow ? -1 : trace_n;
}

const ss_trace_call *ss_trace_get(int i) { return (i >= 0 && i < trace_n) ? &trace[i] : NULL; }

int ss_keccak_mode(unsigned rate, uint8_t pad) {
  if (pad == 0x06 && rate == 136) return SS_MODE_SHA3_256;
  if (pad == 0x06 && rate == 72) return SS_MODE_SHA3_512;
  if (pad == 0x1F && rate == 168) return SS_MODE_SHAKE128;
  if (pad == 0x1F && rate == 136) return SS_MODE_SHAKE256;
  return -1;
}

static void trace_bytes(int id, int out, const uint8_t *b, size_t n) {
  if (id < 0 || n == 0) return;
  ss_trace_call *t = &trace[id];
  unsigned *len = out ? &t->out_n : &t->in_n;
  uint8_t *buf = out ? t->out : t->in;
  if (*len + n > SS_TRACE_BYTES) {
    trace_overflow = 1;
    return;
  }
  memcpy(buf + *len, b, n);
  *len += (unsigned)n;
}

static void xor_byte(uint64_t s[25], unsigned i, uint8_t v) { s[i / 8] ^= (uint64_t)v << (8 * (i % 8)); }

void ss_keccak_init(ss_keccak_ctx *c, unsigned rate) {
  memset(c->s, 0, sizeof c->s);
  c->rate = rate;
  c->pos = 0;
  c->trace_id = -1;
  if (trace_armed) {
    if (trace_n < SS_TRACE_CALLS) {
      c->trace_id = trace_n++;
      trace[c->trace_id].mode = -1;
      trace[c->trace_id].in_n = 0;
      trace[c->trace_id].out_n = 0;
    } else {
      trace_overflow = 1;
    }
  }
}

void ss_keccak_absorb(ss_keccak_ctx *c, const uint8_t *in, size_t n) {
  trace_bytes(c->trace_id, 0, in, n);
  for (size_t i = 0; i < n; i++) {
    xor_byte(c->s, c->pos++, in[i]);
    if (c->pos == c->rate) { ss_keccak_f1600(c->s); c->pos = 0; }
  }
}

/* The domain bits and pad10*1 (§5.1, §6.1, §6.2): SHA3 appends 01, SHAKE 1111,
 * so the first padding byte is 0x06 or 0x1F, and the last rate byte gets 0x80. */
void ss_keccak_finish(ss_keccak_ctx *c, uint8_t pad) {
  if (c->trace_id >= 0) trace[c->trace_id].mode = ss_keccak_mode(c->rate, pad);
  xor_byte(c->s, c->pos, pad);
  xor_byte(c->s, c->rate - 1, 0x80);
  ss_keccak_f1600(c->s);
  c->pos = 0;
}

void ss_keccak_squeeze(ss_keccak_ctx *c, uint8_t *out, size_t n) {
  for (size_t i = 0; i < n; i++) {
    if (c->pos == c->rate) { ss_keccak_f1600(c->s); c->pos = 0; }
    out[i] = (uint8_t)(c->s[c->pos / 8] >> (8 * (c->pos % 8)));
    c->pos++;
  }
  trace_bytes(c->trace_id, 1, out, n);
}

static void sponge(uint8_t *out, size_t outn, const uint8_t *in, size_t n, unsigned rate, uint8_t pad) {
  ss_keccak_ctx c;
  ss_keccak_init(&c, rate);
  ss_keccak_absorb(&c, in, n);
  ss_keccak_finish(&c, pad);
  ss_keccak_squeeze(&c, out, outn);
}

void ss_sha3_256(uint8_t out[32], const uint8_t *in, size_t n) { sponge(out, 32, in, n, 136, 0x06); }
void ss_sha3_512(uint8_t out[64], const uint8_t *in, size_t n) { sponge(out, 64, in, n, 72, 0x06); }
void ss_shake128(uint8_t *out, size_t outn, const uint8_t *in, size_t n) { sponge(out, outn, in, n, 168, 0x1F); }
void ss_shake256(uint8_t *out, size_t outn, const uint8_t *in, size_t n) { sponge(out, outn, in, n, 136, 0x1F); }
