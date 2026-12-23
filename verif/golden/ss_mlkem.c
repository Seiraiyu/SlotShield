// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
/* ss_mlkem.c: ML-KEM-768 (FIPS 203, August 2024), one function per algorithm,
 * on plain integers mod q (no Montgomery form, no lazy reduction), so it reads
 * side by side with the standard. SlotShield golden model (design 1595).
 * VERIFICATION ONLY: not constant-time (decaps compares with memcmp, sampling
 * branches on data), not hardened, never shipped in the driver, library or
 * provider. Written from FIPS 203; not copied from any implementation.
 * */
#include <stdlib.h>
#include <string.h>
#include "ss_fips202.h"
#include "ss_mlkem.h"

#define N  SS_MLKEM_N
#define Q  SS_MLKEM_Q
#define K  SS_MLKEM_K
#define DU 10
#define DV 4
#define POLY12 384 /* bytes of ByteEncode_12 of one polynomial */

static uint16_t mod_q(int32_t x) { int32_t r = x % Q; return (uint16_t)(r < 0 ? r + Q : r); }
static uint16_t mul_q(uint16_t a, uint16_t b) { return (uint16_t)(((uint32_t)a * b) % Q); }
static unsigned bit_at(const uint8_t *b, unsigned i) { return (b[i / 8] >> (i % 8)) & 1u; }

/* BitRev7 (§4.3) and zeta^e with zeta = 17, the primitive 256th root of unity mod q. */
static unsigned bitrev7(unsigned i) {
  unsigned r = 0;
  for (unsigned b = 0; b < 7; b++) r |= ((i >> b) & 1u) << (6 - b);
  return r;
}
static uint16_t zeta_pow(unsigned e) {
  static uint16_t pow_tab[256];
  static int ready = 0;
  if (!ready) {
    uint32_t r = 1;
    for (unsigned i = 0; i < 256; i++) { pow_tab[i] = (uint16_t)r; r = (r * 17u) % Q; }
    ready = 1;
  }
  return pow_tab[e];
}

static void poly_zero(ss_poly *f) { memset(f, 0, sizeof *f); }
/* The polynomial trace (plan ss 3.C). ptrace_n counts records since ss_ptrace_begin. */
static ss_ptrace_rec ptrace[SS_PTRACE_MAX];
static int ptrace_armed, ptrace_n, ptrace_overflow;

void ss_ptrace_begin(void) {
  ptrace_armed = 1;
  ptrace_n = 0;
  ptrace_overflow = 0;
}

int ss_ptrace_end(void) {
  ptrace_armed = 0;
  return ptrace_overflow ? -1 : ptrace_n;
}

const ss_ptrace_rec *ss_ptrace_get(int i) { return (i >= 0 && i < ptrace_n) ? &ptrace[i] : NULL; }

/* The next record, cleared, or NULL when the trace is off or full. */
static ss_ptrace_rec *ptrace_new(int kind, unsigned d) {
  ss_ptrace_rec *r;
  if (!ptrace_armed) return NULL;
  if (ptrace_n >= SS_PTRACE_MAX) {
    ptrace_overflow = 1;
    return NULL;
  }
  r = &ptrace[ptrace_n++];
  memset(r, 0, sizeof *r);
  r->kind = kind;
  r->d = d;
  return r;
}

/* r += a (SsPolyElem ELEM_ADD). */
static void poly_add(ss_poly *r, const ss_poly *a) {
  ss_ptrace_rec *t = ptrace_new(SS_PT_ADD, 0);
  if (t) { t->f = *r; t->g = *a; }
  for (unsigned i = 0; i < N; i++) r->c[i] = mod_q((int32_t)r->c[i] + a->c[i]);
  if (t) t->out = *r;
}

/* r = a - b (SsPolyElem ELEM_SUB). */
static void poly_sub(ss_poly *r, const ss_poly *a, const ss_poly *b) {
  ss_ptrace_rec *t = ptrace_new(SS_PT_SUB, 0);
  if (t) { t->f = *a; t->g = *b; }
  for (unsigned i = 0; i < N; i++) r->c[i] = mod_q((int32_t)a->c[i] - b->c[i]);
  if (t) t->out = *r;
}

/* The hash functions of §4.1. */
static void prf_eta2(uint8_t out[128], const uint8_t s[32], uint8_t b) { /* PRF_2(s, b) = SHAKE256(s||b, 8*64*2) */
  uint8_t in[33];
  memcpy(in, s, 32);
  in[32] = b;
  ss_shake256(out, 128, in, 33);
}

/* Algorithm 5: ByteEncode_d. Bit j of coefficient i is bit i*d + j of the output. */
void ss_mlkem_byte_encode(uint8_t *b, const ss_poly *f, unsigned d) {
  memset(b, 0, 32 * d);
  for (unsigned i = 0; i < N; i++)
    for (unsigned j = 0; j < d; j++) {
      unsigned bit = i * d + j;
      b[bit / 8] |= (uint8_t)(((f->c[i] >> j) & 1u) << (bit % 8));
    }
}

/* Algorithm 6: ByteDecode_d, mod 2^d for d < 12 and mod q for d = 12. */
void ss_mlkem_byte_decode(ss_poly *f, const uint8_t *b, unsigned d) {
  uint32_t m = (d < 12) ? (1u << d) : Q;
  for (unsigned i = 0; i < N; i++) {
    uint32_t a = 0;
    for (unsigned j = 0; j < d; j++) a |= (uint32_t)bit_at(b, i * d + j) << j;
    f->c[i] = (uint16_t)(a % m);
  }
}

/* (4.7) Compress_d(x) = round((2^d / q) * x) mod 2^d = floor((2^(d+1) x + q) / 2q) mod 2^d. */
uint16_t ss_mlkem_compress(uint16_t x, unsigned d) {
  return (uint16_t)(((((uint32_t)x << (d + 1)) + Q) / (2u * Q)) & ((1u << d) - 1u));
}

/* (4.8) Decompress_d(y) = round((q / 2^d) * y) = floor((q y + 2^(d-1)) / 2^d). */
uint16_t ss_mlkem_decompress(uint16_t y, unsigned d) {
  return (uint16_t)(((uint32_t)Q * y + (1u << (d - 1))) >> d);
}

/* Compress_d and Decompress_d of every coefficient (SsPolyElem ELEM_COMP<d>, ELEM_DECOMP<d>). */
static void poly_compress(ss_poly *f, unsigned d) {
  ss_ptrace_rec *t = ptrace_new(SS_PT_COMPRESS, d);
  if (t) t->f = *f;
  for (unsigned x = 0; x < N; x++) f->c[x] = ss_mlkem_compress(f->c[x], d);
  if (t) t->out = *f;
}

static void poly_decompress(ss_poly *f, unsigned d) {
  ss_ptrace_rec *t = ptrace_new(SS_PT_DECOMPRESS, d);
  if (t) t->f = *f;
  for (unsigned x = 0; x < N; x++) f->c[x] = ss_mlkem_decompress(f->c[x], d);
  if (t) t->out = *f;
}

/* Algorithm 7's loop with the XOF replaced by the bytes b[0..n): returns the bytes consumed
 * (a multiple of 3), or 0 if b ran out before 256 coefficients were accepted. */
size_t ss_mlkem_sample_ntt_stream(ss_poly *a, const uint8_t *b, size_t n) {
  unsigned j = 0;
  size_t p = 0;
  while (j < N) {
    if (p + 3 > n) return 0;
    uint16_t d1 = (uint16_t)(b[p] + 256u * (b[p + 1] & 15u));
    uint16_t d2 = (uint16_t)((b[p + 1] >> 4) + 16u * b[p + 2]);
    p += 3;
    if (d1 < Q) a->c[j++] = d1;
    if (d2 < Q && j < N) a->c[j++] = d2;
  }
  return p;
}

/* Algorithm 7: SampleNTT(B), B = rho || j || i. SHAKE128 is squeezed one block at a time
 * until the stream sampler has enough bytes. Squeezing is a stream, so this equals the
 * standard's three bytes per loop iteration. */
void ss_mlkem_sample_ntt(ss_poly *a, const uint8_t b[34]) {
  static uint8_t buf[SS_SAMPLE_NTT_MAX];
  ss_keccak_ctx xof;
  size_t have = 0;
  ss_keccak_init(&xof, 168);
  ss_keccak_absorb(&xof, b, 34);
  ss_keccak_finish(&xof, 0x1F);
  size_t used;
  do {
    ss_keccak_squeeze(&xof, buf + have, 168);
    have += 168;
    used = ss_mlkem_sample_ntt_stream(a, buf, have);
  } while (used == 0 && have < SS_SAMPLE_NTT_MAX);
  /* 24 blocks give 2688 candidates for 256 coefficients; running out has probability far below
   * 2^-200. If it ever happens, a is incomplete, so stop rather than return a wrong model. */
  if (used == 0) abort();
  {
    ss_ptrace_rec *t = ptrace_new(SS_PT_SAMPLE_NTT, 0);
    if (t) {
      memcpy(t->bytes, buf, have);
      t->nbytes = (unsigned)have;
      t->used = (unsigned)used;
      t->out = *a;
    }
  }
}

/* Algorithm 8: SamplePolyCBD_eta for eta = 2: f[i] = (b[4i] + b[4i+1]) - (b[4i+2] + b[4i+3]). */
void ss_mlkem_sample_cbd2(ss_poly *f, const uint8_t b[128]) {
  ss_ptrace_rec *t = ptrace_new(SS_PT_CBD, 0);
  if (t) { memcpy(t->bytes, b, 128); t->nbytes = 128; }
  for (unsigned i = 0; i < N; i++) {
    int x = (int)(bit_at(b, 4 * i) + bit_at(b, 4 * i + 1));
    int y = (int)(bit_at(b, 4 * i + 2) + bit_at(b, 4 * i + 3));
    f->c[i] = mod_q(x - y);
  }
  if (t) t->out = *f;
}

/* Algorithm 9: NTT. */
void ss_mlkem_ntt(ss_poly *f) {
  ss_ptrace_rec *rec = ptrace_new(SS_PT_NTT, 0);
  if (rec) rec->f = *f;
  unsigned i = 1;
  for (unsigned len = 128; len >= 2; len /= 2)
    for (unsigned start = 0; start < N; start += 2 * len) {
      uint16_t zeta = zeta_pow(bitrev7(i++));
      for (unsigned j = start; j < start + len; j++) {
        uint16_t t = mul_q(zeta, f->c[j + len]);
        f->c[j + len] = mod_q((int32_t)f->c[j] - t);
        f->c[j] = mod_q((int32_t)f->c[j] + t);
      }
    }
  if (rec) rec->out = *f;
}

/* Algorithm 10: NTT^-1, ending with the multiply by 128^-1 = 3303 mod q. */
void ss_mlkem_ntt_inv(ss_poly *f) {
  ss_ptrace_rec *rec = ptrace_new(SS_PT_INTT, 0);
  if (rec) rec->f = *f;
  unsigned i = 127;
  for (unsigned len = 2; len <= 128; len *= 2)
    for (unsigned start = 0; start < N; start += 2 * len) {
      uint16_t zeta = zeta_pow(bitrev7(i--));
      for (unsigned j = start; j < start + len; j++) {
        uint16_t t = f->c[j];
        f->c[j] = mod_q((int32_t)t + f->c[j + len]);
        f->c[j + len] = mul_q(zeta, mod_q((int32_t)f->c[j + len] - t));
      }
    }
  for (unsigned j = 0; j < N; j++) f->c[j] = mul_q(f->c[j], 3303);
  if (rec) rec->out = *f;
}

/* Algorithms 11 and 12: MultiplyNTTs, one BaseCaseMultiply per coefficient pair,
 * with gamma = zeta^(2 BitRev7(i) + 1). */
void ss_mlkem_multiply_ntts(ss_poly *h, const ss_poly *f, const ss_poly *g) {
  ss_ptrace_rec *t = ptrace_new(SS_PT_BASEMUL, 0);
  if (t) { t->f = *f; t->g = *g; }
  for (unsigned i = 0; i < 128; i++) {
    uint16_t gamma = zeta_pow(2 * bitrev7(i) + 1);
    uint16_t a0 = f->c[2 * i], a1 = f->c[2 * i + 1], b0 = g->c[2 * i], b1 = g->c[2 * i + 1];
    h->c[2 * i]     = mod_q((int32_t)mul_q(a0, b0) + mul_q(mul_q(a1, b1), gamma));
    h->c[2 * i + 1] = mod_q((int32_t)mul_q(a0, b1) + mul_q(a1, b0));
  }
  if (t) t->out = *h;
}

/* t += f-hat o g-hat (SsPolyBasemul with i_acc): records BASEMUL_ACC, and inside it the
 * BASEMUL and the ADD. */
static void mul_acc(ss_poly *acc, const ss_poly *f, const ss_poly *g) {
  ss_poly p;
  ss_ptrace_rec *t = ptrace_new(SS_PT_BASEMUL_ACC, 0);
  if (t) { t->f = *f; t->g = *g; t->a = *acc; }
  ss_mlkem_multiply_ntts(&p, f, g);
  poly_add(acc, &p);
  if (t) t->out = *acc;
}

/* A-hat[i][j] = SampleNTT(rho || j || i), as in Algorithms 13 (line 6) and 14 (line 6). */
static void gen_matrix(ss_poly a[K][K], const uint8_t rho[32]) {
  uint8_t seed[34];
  memcpy(seed, rho, 32);
  for (unsigned i = 0; i < K; i++)
    for (unsigned j = 0; j < K; j++) {
      seed[32] = (uint8_t)j;
      seed[33] = (uint8_t)i;
      ss_mlkem_sample_ntt(&a[i][j], seed);
    }
}

/* Algorithm 13: K-PKE.KeyGen(d). ek_PKE is 1184 bytes, dk_PKE 1152. */
static void kpke_keygen(uint8_t ek[1184], uint8_t dkp[1152], const uint8_t d[32]) {
  uint8_t in[33], rs[64], buf[128];
  ss_poly a[K][K], s[K], e[K], t;
  uint8_t n = 0;
  memcpy(in, d, 32);
  in[32] = K;                          /* (rho, sigma) = G(d || k), with k as one byte */
  ss_sha3_512(rs, in, 33);
  const uint8_t *rho = rs, *sigma = rs + 32;
  gen_matrix(a, rho);
  for (unsigned i = 0; i < K; i++) { prf_eta2(buf, sigma, n++); ss_mlkem_sample_cbd2(&s[i], buf); }
  for (unsigned i = 0; i < K; i++) { prf_eta2(buf, sigma, n++); ss_mlkem_sample_cbd2(&e[i], buf); }
  for (unsigned i = 0; i < K; i++) { ss_mlkem_ntt(&s[i]); ss_mlkem_ntt(&e[i]); }
  for (unsigned i = 0; i < K; i++) {   /* t-hat = A-hat o s-hat + e-hat */
    t = e[i];
    for (unsigned j = 0; j < K; j++) mul_acc(&t, &a[i][j], &s[j]);
    ss_mlkem_byte_encode(ek + POLY12 * i, &t, 12);
  }
  memcpy(ek + POLY12 * K, rho, 32);
  for (unsigned i = 0; i < K; i++) ss_mlkem_byte_encode(dkp + POLY12 * i, &s[i], 12);
}

/* Algorithm 14: K-PKE.Encrypt(ek_PKE, m, r). c = c1 (960 bytes) || c2 (128). */
static void kpke_encrypt(uint8_t c[1088], const uint8_t ek[1184], const uint8_t m[32], const uint8_t r[32]) {
  ss_poly t[K], a[K][K], y[K], e1[K], e2, u, v, mu;
  uint8_t buf[128];
  uint8_t n = 0;
  for (unsigned i = 0; i < K; i++) ss_mlkem_byte_decode(&t[i], ek + POLY12 * i, 12);
  gen_matrix(a, ek + POLY12 * K);
  for (unsigned i = 0; i < K; i++) { prf_eta2(buf, r, n++); ss_mlkem_sample_cbd2(&y[i], buf); }
  for (unsigned i = 0; i < K; i++) { prf_eta2(buf, r, n++); ss_mlkem_sample_cbd2(&e1[i], buf); }
  prf_eta2(buf, r, n++);
  ss_mlkem_sample_cbd2(&e2, buf);
  for (unsigned i = 0; i < K; i++) ss_mlkem_ntt(&y[i]);
  for (unsigned i = 0; i < K; i++) {   /* u = NTT^-1(A-hat^T o y-hat) + e1 */
    poly_zero(&u);
    for (unsigned j = 0; j < K; j++) mul_acc(&u, &a[j][i], &y[j]);
    ss_mlkem_ntt_inv(&u);
    poly_add(&u, &e1[i]);
    poly_compress(&u, DU);
    ss_mlkem_byte_encode(c + 32 * DU * i, &u, DU);
  }
  poly_zero(&v);                       /* v = NTT^-1(t-hat^T o y-hat) + e2 + mu */
  for (unsigned j = 0; j < K; j++) mul_acc(&v, &t[j], &y[j]);
  ss_mlkem_ntt_inv(&v);
  poly_add(&v, &e2);
  ss_mlkem_byte_decode(&mu, m, 1);     /* mu = Decompress_1(ByteDecode_1(m)) */
  poly_decompress(&mu, 1);
  poly_add(&v, &mu);
  poly_compress(&v, DV);
  ss_mlkem_byte_encode(c + 32 * DU * K, &v, DV);
}

/* Algorithm 15: K-PKE.Decrypt(dk_PKE, c). */
static void kpke_decrypt(uint8_t m[32], const uint8_t dkp[1152], const uint8_t c[1088]) {
  ss_poly u[K], v, s, w;
  for (unsigned i = 0; i < K; i++) {
    ss_mlkem_byte_decode(&u[i], c + 32 * DU * i, DU);
    poly_decompress(&u[i], DU);
    ss_mlkem_ntt(&u[i]);
  }
  ss_mlkem_byte_decode(&v, c + 32 * DU * K, DV);
  poly_decompress(&v, DV);
  poly_zero(&w);                       /* w = v' - NTT^-1(s-hat^T o NTT(u')) */
  for (unsigned i = 0; i < K; i++) {
    ss_mlkem_byte_decode(&s, dkp + POLY12 * i, 12);
    mul_acc(&w, &s, &u[i]);
  }
  ss_mlkem_ntt_inv(&w);
  poly_sub(&w, &v, &w);
  poly_compress(&w, 1);
  ss_mlkem_byte_encode(m, &w, 1);
}

/* Algorithm 16: dk = dk_PKE (1152) || ek (1184) || H(ek) (32) || z (32). */
void ss_mlkem768_keygen_internal(uint8_t ek[1184], uint8_t dk[2400], const uint8_t d[32], const uint8_t z[32]) {
  kpke_keygen(ek, dk, d);
  memcpy(dk + 1152, ek, 1184);
  ss_sha3_256(dk + 2336, ek, 1184);
  memcpy(dk + 2368, z, 32);
}

/* Algorithm 17: (K, r) = G(m || H(ek)); c = K-PKE.Encrypt(ek, m, r). */
void ss_mlkem768_encaps_internal(uint8_t k[32], uint8_t c[1088], const uint8_t ek[1184], const uint8_t m[32]) {
  uint8_t in[64], kr[64];
  memcpy(in, m, 32);
  ss_sha3_256(in + 32, ek, 1184);
  ss_sha3_512(kr, in, 64);
  memcpy(k, kr, 32);
  kpke_encrypt(c, ek, m, kr + 32);
}

/* Algorithm 18: decrypt, re-encrypt, and return K-bar = J(z || c) if c' != c
 * (implicit rejection). */
void ss_mlkem768_decaps_internal(uint8_t k[32], const uint8_t dk[2400], const uint8_t c[1088]) {
  const uint8_t *dkp = dk, *ekp = dk + 1152, *h = dk + 2336, *z = dk + 2368;
  uint8_t mp[32], in[64], kr[64], cp[1088], zc[32 + 1088], kbar[32];
  kpke_decrypt(mp, dkp, c);
  memcpy(in, mp, 32);
  memcpy(in + 32, h, 32);
  ss_sha3_512(kr, in, 64);             /* (K', r') = G(m' || h) */
  memcpy(zc, z, 32);
  memcpy(zc + 32, c, 1088);
  ss_shake256(kbar, 32, zc, sizeof zc); /* J(s) = SHAKE256(s, 8*32) */
  kpke_encrypt(cp, ekp, mp, kr + 32);
  memcpy(k, memcmp(c, cp, 1088) == 0 ? kr : kbar, 32);
}

/* §7.2 modulus check: ByteEncode_12(ByteDecode_12(ek[0:384k])) == ek[0:384k].
 * The type (length) check is the fixed width of the argument. */
int ss_mlkem768_ek_check(const uint8_t ek[1184]) {
  uint8_t test[POLY12];
  ss_poly f;
  for (unsigned i = 0; i < K; i++) {
    ss_mlkem_byte_decode(&f, ek + POLY12 * i, 12);
    ss_mlkem_byte_encode(test, &f, 12);
    if (memcmp(test, ek + POLY12 * i, POLY12) != 0) return 0;
  }
  return 1;
}

/* §7.3 hash check: H(dk[384k : 768k+32]) == dk[768k+32 : 768k+64]. */
int ss_mlkem768_dk_check(const uint8_t dk[2400]) {
  uint8_t h[32];
  ss_sha3_256(h, dk + 1152, 1184);
  return memcmp(h, dk + 2336, 32) == 0;
}
