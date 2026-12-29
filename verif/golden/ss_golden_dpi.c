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

/* ---- FIPS 202 entry points (design 1630, "Golden model additions"; plan ss 2.A) ----
 * Narrow arguments only: int, and packed bit [63:0] or [1599:0] (Annex H.7.6). A
 * 64-bit word is two svBitVecVal, bits [31:0] first; byte j is bits [8j+7:8j]. */

static const unsigned MODE_RATE[4] = {136, 72, 168, 136}; /* SHA3-256, SHA3-512, SHAKE128, SHAKE256 */
static const uint8_t MODE_PAD[4] = {0x06, 0x06, 0x1F, 0x1F};

/* Keccak-f[1600] on a packed state: lane L = x + 5y is bits [64L+63:64L],
 * which is svBitVecVal words 2L (low half) and 2L+1 (high half). */
void ss_golden_keccak_f1600(const svBitVecVal *s_in, svBitVecVal *s_out) {
  uint64_t a[25];
  for (int l = 0; l < 25; l++) a[l] = (uint64_t)s_in[2 * l] | (uint64_t)s_in[2 * l + 1] << 32;
  ss_keccak_f1600(a);
  for (int l = 0; l < 25; l++) {
    s_out[2 * l] = (svBitVecVal)a[l];
    s_out[2 * l + 1] = (svBitVecVal)(a[l] >> 32);
  }
}

/* A small table of streaming sponges, fed one 64-bit word at a time: the same
 * loop feeds this model and the DUT. A handle is an index; -1 means none. */
#define SS_SPONGES 8
static ss_keccak_ctx sponge_ctx[SS_SPONGES];
static uint8_t sponge_pad[SS_SPONGES];
static int sponge_used[SS_SPONGES];

static ss_keccak_ctx *sponge_of(int h) {
  return (h >= 0 && h < SS_SPONGES && sponge_used[h]) ? &sponge_ctx[h] : NULL;
}

int ss_golden_sponge_new(int mode) {
  if (mode < 0 || mode > 3) return -1;
  for (int h = 0; h < SS_SPONGES; h++)
    if (!sponge_used[h]) {
      sponge_used[h] = 1;
      sponge_pad[h] = MODE_PAD[mode];
      ss_keccak_init(&sponge_ctx[h], MODE_RATE[mode]);
      return h;
    }
  return -1;
}

/* Absorb the low nbytes (0..8) of w; out-of-range arguments do nothing. */
void ss_golden_sponge_absorb(int h, const svBitVecVal *w, int nbytes) {
  ss_keccak_ctx *c = sponge_of(h);
  uint8_t b[8];
  if (!c || nbytes < 0 || nbytes > 8) return;
  from_sv(b, w, 8);
  ss_keccak_absorb(c, b, (size_t)nbytes);
}

void ss_golden_sponge_finish(int h) {
  ss_keccak_ctx *c = sponge_of(h);
  if (c) ss_keccak_finish(c, sponge_pad[h]);
}

/* The next 8 output bytes; zero for a bad handle. */
void ss_golden_sponge_squeeze(int h, svBitVecVal *w) {
  ss_keccak_ctx *c = sponge_of(h);
  uint8_t b[8] = {0};
  if (c) ss_keccak_squeeze(c, b, 8);
  to_sv(w, b, 8);
}

void ss_golden_sponge_free(int h) {
  if (h >= 0 && h < SS_SPONGES) sponge_used[h] = 0;
}

/* The call recorder (ss_fips202.c), read back one word at a time. */
void ss_golden_trace_begin(void) { ss_trace_begin(); }

int ss_golden_trace_end(void) { return ss_trace_end(); }

void ss_golden_trace_call(int i, int *mode, int *in_bytes, int *out_bytes) {
  const ss_trace_call *t = ss_trace_get(i);
  *mode = t ? t->mode : -1;
  *in_bytes = t ? (int)t->in_n : 0;
  *out_bytes = t ? (int)t->out_n : 0;
}

/* Word k of buf (n bytes), zero past the end. */
static void trace_word(const uint8_t *buf, unsigned n, int k, svBitVecVal *w) {
  uint8_t b[8] = {0};
  for (unsigned i = 0; k >= 0 && i < 8; i++) {
    unsigned at = 8u * (unsigned)k + i;
    if (buf && at < n) b[i] = buf[at];
  }
  to_sv(w, b, 8);
}

void ss_golden_trace_in_word(int i, int k, svBitVecVal *w) {
  const ss_trace_call *t = ss_trace_get(i);
  trace_word(t ? t->in : NULL, t ? t->in_n : 0, k, w);
}

void ss_golden_trace_out_word(int i, int k, svBitVecVal *w) {
  const ss_trace_call *t = ss_trace_get(i);
  trace_word(t ? t->out : NULL, t ? t->out_n : 0, k, w);
}

/* ss 3.C: the polynomial trace (plan ss 3.C). Not ss_golden_trace_*: those are the Keccak
 * call recorder's (design 1630). */
void ss_golden_ptrace_begin(void) { ss_ptrace_begin(); }

int ss_golden_ptrace_end(void) { return ss_ptrace_end(); }

/* Record i: kind (-1 when i is out of range), d, the inputs, the output and the byte counts. */
void ss_golden_ptrace_get(int i, int *kind, int *d, svBitVecVal *f, svBitVecVal *g, svBitVecVal *a,
                          svBitVecVal *out, int *nbytes, int *used) {
  static const ss_poly zero;
  const ss_ptrace_rec *r = ss_ptrace_get(i);
  *kind = r ? r->kind : -1;
  *d = r ? (int)r->d : 0;
  poly_to_sv(f, r ? &r->f : &zero);
  poly_to_sv(g, r ? &r->g : &zero);
  poly_to_sv(a, r ? &r->a : &zero);
  poly_to_sv(out, r ? &r->out : &zero);
  *nbytes = r ? (int)r->nbytes : 0;
  *used = r ? (int)r->used : 0;
}

/* Record i's bytes, the first SS_XOF_MAX (CBD's 128 are bytes 0..127); zeros past nbytes. */
void ss_golden_ptrace_bytes(int i, svBitVecVal *b) {
  static uint8_t buf[SS_XOF_MAX];
  const ss_ptrace_rec *r = ss_ptrace_get(i);
  size_t n = r ? (r->nbytes < SS_XOF_MAX ? r->nbytes : SS_XOF_MAX) : 0;
  memset(buf, 0, sizeof buf);
  if (n) memcpy(buf, r->bytes, n);
  to_sv(b, buf, SS_XOF_MAX);
}

/* ss 5 (plan 5.B Task 5): ByteEncode_d and ByteDecode_d (FIPS 203 Algorithms 5 and 6) for the codec
 * bench. b is always 384 bytes; ByteEncode_d fills the first 32*d and zeroes the rest. */
void ss_golden_byte_encode(const svBitVecVal *f, int d, svBitVecVal *b) {
  ss_poly p;
  uint8_t out[384] = {0};
  poly_from_sv(&p, f);
  ss_mlkem_byte_encode(out, &p, (unsigned)d);
  to_sv(b, out, sizeof out);
}

void ss_golden_byte_decode(const svBitVecVal *b, int d, svBitVecVal *f) {
  ss_poly p;
  uint8_t in[384];
  from_sv(in, b, sizeof in);
  ss_mlkem_byte_decode(&p, in, (unsigned)d);
  poly_to_sv(f, &p);
}
