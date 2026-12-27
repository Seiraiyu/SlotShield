/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_checks.c: see ss_checks.h. */
#include "ss_checks.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ss_mlkem.h"
#include "ss_vectors.h"
#include "ssmlkem_job.h"

#define EK SS_EK_BYTES
#define DK SS_DK_BYTES
#define CT SS_CT_BYTES

void ss_tally_check(struct ss_tally *t, int ok, const char *what, unsigned long id) {
  t->checks++;
  if (ok) return;
  t->errors++;
  if (t->errors <= 20) printf("CHECK FAILED %s (case %lu)\n", what, id);
}

static uint64_t xs(uint64_t *s) { /* xorshift64: test inputs only, not a cryptographic RNG */
  *s ^= *s << 13;
  *s ^= *s >> 7;
  *s ^= *s << 17;
  return *s;
}

static void fill(uint8_t *b, size_t n, uint64_t *s) {
  for (size_t i = 0; i < n; i++) b[i] = (uint8_t)xs(s);
}

int ss_check_nist(ss_ctx *c, const char *dir, struct ss_tally *t) {
  static uint8_t ek[EK], dk[DK], ct[CT], k[32];
  struct ss_vecs v;
  int missing = 0;
  if (ss_vecs_load(&v, dir, "mlkem768_keygen.hex", 1) == 0) {
    for (unsigned i = 0; i < v.count; i++) {
      const uint8_t *r = ss_vec(&v, i);
      unsigned long tc = ss_le32(r);
      ss_tally_check(t, ss_mlkem768_keygen(c, r + 8, r + 40, ek, dk) == SS_OK, "keygen status", tc);
      ss_tally_check(t, memcmp(ek, r + 72, EK) == 0 && memcmp(dk, r + 72 + EK, DK) == 0, "keygen ek, dk equal NIST", tc);
      t->cases++;
    }
    ss_vecs_free(&v);
  } else {
    missing++;
  }
  if (ss_vecs_load(&v, dir, "mlkem768_encaps.hex", 2) == 0) {
    for (unsigned i = 0; i < v.count; i++) {
      const uint8_t *r = ss_vec(&v, i), *e = r + 8, *m = e + EK, *cc = m + 32, *kk = cc + CT;
      unsigned long tc = ss_le32(r);
      ss_tally_check(t, ss_mlkem768_encaps(c, e, m, ct, k) == SS_OK, "encaps status", tc);
      ss_tally_check(t, memcmp(ct, cc, CT) == 0 && memcmp(k, kk, 32) == 0, "encaps c, K equal NIST", tc);
      t->cases++;
    }
    ss_vecs_free(&v);
  } else {
    missing++;
  }
  if (ss_vecs_load(&v, dir, "mlkem768_decaps.hex", 3) == 0) {
    for (unsigned i = 0; i < v.count; i++) {
      const uint8_t *r = ss_vec(&v, i), *d = r + 72, *cc = d + DK, *kk = cc + CT;
      unsigned long tc = ss_le32(r);
      ss_tally_check(t, ss_mlkem768_decaps(c, d, cc, k) == SS_OK, "decaps status (implicit rejection included)", tc);
      ss_tally_check(t, memcmp(k, kk, 32) == 0, "decaps K equals NIST", tc);
      t->cases++;
    }
    ss_vecs_free(&v);
  } else {
    missing++;
  }
  if (ss_vecs_load(&v, dir, "mlkem768_ekcheck.hex", 4) == 0) {
    for (unsigned i = 0; i < v.count; i++) {
      const uint8_t *r = ss_vec(&v, i);
      ss_tally_check(t, ss_mlkem768_check_ek(c, r + 8) == (r[7] ? SS_OK : SS_EK_INVALID), "ek check equals NIST", ss_le32(r));
      t->cases++;
    }
    ss_vecs_free(&v);
  } else {
    missing++;
  }
  if (ss_vecs_load(&v, dir, "mlkem768_dkcheck.hex", 5) == 0) {
    for (unsigned i = 0; i < v.count; i++) {
      const uint8_t *r = ss_vec(&v, i);
      ss_tally_check(t, ss_mlkem768_check_dk(c, r + 8) == (r[7] ? SS_OK : SS_DK_INVALID), "dk check equals NIST", ss_le32(r));
      t->cases++;
    }
    ss_vecs_free(&v);
  } else {
    missing++;
  }
  ss_tally_check(t, missing == 0, "every vector file loaded", 0);
  return missing ? -1 : 0;
}

void ss_check_chains(ss_ctx *c, unsigned long n, uint64_t seed, struct ss_tally *t) {
  static uint8_t d[32], z[32], m[32], ek[EK], dk[DK], ct[CT], k[32], k2[32];
  static uint8_t gek[EK], gdk[DK], gct[CT], gk[32], ct2[CT], ek2[EK], dk2[DK];
  uint64_t s = seed ? seed : 1;
  for (unsigned long i = 0; i < n; i++) {
    fill(d, 32, &s);
    fill(z, 32, &s);
    fill(m, 32, &s);
    ss_tally_check(t, ss_mlkem768_keygen(c, d, z, ek, dk) == SS_OK, "chain keygen status", i);
    ss_mlkem768_keygen_internal(gek, gdk, d, z);
    ss_tally_check(t, memcmp(ek, gek, EK) == 0 && memcmp(dk, gdk, DK) == 0, "chain keygen equals golden", i);
    ss_tally_check(t, ss_mlkem768_encaps(c, ek, m, ct, k) == SS_OK, "chain encaps status", i);
    ss_mlkem768_encaps_internal(gk, gct, ek, m);
    ss_tally_check(t, memcmp(ct, gct, CT) == 0 && memcmp(k, gk, 32) == 0, "chain encaps equals golden", i);
    ss_tally_check(t, ss_mlkem768_decaps(c, dk, ct, k2) == SS_OK && memcmp(k2, k, 32) == 0, "chain decaps recovers K", i);
    memcpy(ct2, ct, CT);
    ct2[xs(&s) % CT] ^= (uint8_t)(1u << (xs(&s) % 8));
    ss_tally_check(t, ss_mlkem768_decaps(c, dk, ct2, k2) == SS_OK, "tampered decaps is SS_OK (implicit rejection)", i);
    ss_mlkem768_decaps_internal(gk, dk, ct2);
    ss_tally_check(t, memcmp(k2, gk, 32) == 0, "tampered decaps K equals golden (K-bar)", i);
    ss_tally_check(t, ss_mlkem768_check_ek(c, ek) == SS_OK && ss_mlkem768_check_dk(c, dk) == SS_OK, "good ek, dk pass their checks", i);
    if (i % 8 == 7) {
      memcpy(ek2, ek, EK);
      ek2[0] = 0xff;
      ek2[1] |= 0x0f; /* the first 12-bit coefficient becomes 4095 >= q */
      ss_tally_check(t, ss_mlkem768_ek_check(ek2) == 0, "the bad ek fails the golden check", i);
      ss_tally_check(t, ss_mlkem768_encaps(c, ek2, m, ct, k) == SS_EK_INVALID, "encaps of a bad ek is SS_EK_INVALID", i);
      ss_tally_check(t, ss_mlkem768_check_ek(c, ek2) == SS_EK_INVALID, "check_ek of a bad ek is SS_EK_INVALID", i);
      memcpy(dk2, dk, DK);
      dk2[DK - 64] ^= 1; /* H(ek) inside dk */
      ss_tally_check(t, ss_mlkem768_decaps(c, dk2, ct, k) == SS_DK_INVALID, "decaps with a bad dk is SS_DK_INVALID", i);
      ss_tally_check(t, ss_mlkem768_check_dk(c, dk2) == SS_DK_INVALID, "check_dk of a bad dk is SS_DK_INVALID", i);
    }
    t->cases++;
  }
}

/* One raw job: len bytes, header word hdr, the rest zero. The response's status byte, or -1 when
   the completion isn't one 16-byte SR packet with the header's tag. */
static int raw_status(ss_ctx *c, uint64_t hdr, uint32_t len) {
  static uint8_t req[SS_MAX_JOB_BYTES], rsp[SS_MAX_JOB_BYTES];
  struct ss_job j = {7, (uintptr_t)req, (uintptr_t)rsp, len, sizeof rsp};
  struct ss_cpl k;
  memset(req, 0, len);
  memset(rsp, 0, 16);
  for (unsigned b = 0; b < 8; b++) req[b] = (uint8_t)(hdr >> (8 * b));
  if (ss_submit(c, &j, 1) != 1 || ss_reap(c, &k, 1, 1, 5000000000ull) != 1) return -1;
  if (k.user_tag != 7 || k.err != 0 || k.len != 16 || (rsp[0] | rsp[1] << 8) != SSMLKEM_RSP_MAGIC ||
      ss_le32(rsp + 4) != (uint32_t)(hdr >> 32))
    return -1;
  return rsp[8];
}

void ss_check_statuses(ss_ctx *c, uint64_t seed, struct ss_tally *t) {
  static const struct {
    uint32_t magic, version, op, len;
    int status;
    const char *what;
  } bad[] = {
      {0x1234u, SSMLKEM_VERSION, SSMLKEM_OP_KEYGEN, 72, SSMLKEM_ST_BAD_HEADER, "a bad magic is BAD_HEADER"},
      {SSMLKEM_REQ_MAGIC, SSMLKEM_VERSION + 1, SSMLKEM_OP_KEYGEN, 72, SSMLKEM_ST_BAD_HEADER, "a bad version is BAD_HEADER"},
      {SSMLKEM_REQ_MAGIC, SSMLKEM_VERSION, 0, 72, SSMLKEM_ST_BAD_OP, "op 0 is BAD_OP"},
      {SSMLKEM_REQ_MAGIC, SSMLKEM_VERSION, 6, 72, SSMLKEM_ST_BAD_OP, "op 6 is BAD_OP"},
      {SSMLKEM_REQ_MAGIC, SSMLKEM_VERSION, SSMLKEM_OP_KEYGEN, 64, SSMLKEM_ST_BAD_LENGTH, "a keygen one word short is BAD_LENGTH"},
      {SSMLKEM_REQ_MAGIC, SSMLKEM_VERSION, SSMLKEM_OP_KEYGEN, 80, SSMLKEM_ST_BAD_LENGTH, "a keygen one word long is BAD_LENGTH"},
      {SSMLKEM_REQ_MAGIC, SSMLKEM_VERSION, SSMLKEM_OP_DECAPS, 72, SSMLKEM_ST_BAD_LENGTH, "a decaps with a keygen's length is BAD_LENGTH"},
  };
  static uint8_t d[32], z[32], m[32], ek[EK], dk[DK], ct[CT], k[32], k2[32], gek[EK], gdk[DK];
  uint64_t s = seed ? seed : 1;
  for (unsigned i = 0; i < sizeof bad / sizeof bad[0]; i++) {
    uint64_t hdr = bad[i].magic | (uint64_t)bad[i].version << 16 | (uint64_t)bad[i].op << 24 |
                   (uint64_t)(0x51000000u + i) << 32;
    ss_tally_check(t, raw_status(c, hdr, bad[i].len) == bad[i].status, bad[i].what, i);
  }
  fill(d, 32, &s);
  fill(z, 32, &s);
  fill(m, 32, &s);
  ss_mlkem768_keygen_internal(gek, gdk, d, z);
  ss_tally_check(t, ss_mlkem768_keygen(c, d, z, ek, dk) == SS_OK && memcmp(ek, gek, EK) == 0 && memcmp(dk, gdk, DK) == 0,
                 "a good keygen after them equals golden", 0);
  memcpy(gek, ek, EK);
  gek[0] = 0xff;
  gek[1] |= 0x0f; /* the first 12-bit coefficient becomes 4095 >= q */
  ss_tally_check(t, ss_mlkem768_encaps(c, gek, m, ct, k) == SS_EK_INVALID, "encaps of a bad ek is SS_EK_INVALID", 0);
  memcpy(gdk, dk, DK);
  gdk[DK - 64] ^= 1; /* H(ek) inside dk */
  ss_tally_check(t, ss_mlkem768_encaps(c, ek, m, ct, k) == SS_OK, "a good encaps", 0);
  ss_tally_check(t, ss_mlkem768_decaps(c, gdk, ct, k2) == SS_DK_INVALID, "decaps with a bad dk is SS_DK_INVALID", 0);
  ss_tally_check(t, ss_mlkem768_decaps(c, dk, ct, k2) == SS_OK && memcmp(k, k2, 32) == 0, "a good decaps after them recovers K", 0);
  t->cases++;
}

void ss_check_batch(ss_ctx *c, unsigned n, uint64_t seed, struct ss_tally *t) {
  struct ss_mlkem768_op *ops = calloc(n, sizeof *ops);
  uint8_t *in = calloc(n, 64), *ek = calloc(n, EK), *dk = calloc(n, DK);
  static uint8_t gek[EK], gdk[DK];
  uint64_t s = seed ? seed : 1;
  if (!ops || !in || !ek || !dk) {
    ss_tally_check(t, 0, "batch memory", 0);
  } else {
    fill(in, (size_t)n * 64, &s);
    for (unsigned i = 0; i < n; i++)
      ops[i] = (struct ss_mlkem768_op){SS_OP_KEYGEN, in + 64 * i, in + 64 * i + 32, ek + (size_t)EK * i, dk + (size_t)DK * i, 0};
    ss_tally_check(t, ss_mlkem768_batch(c, ops, n) == 0, "a batch's transport succeeds", 0);
    for (unsigned i = 0; i < n; i++) {
      ss_mlkem768_keygen_internal(gek, gdk, in + 64 * i, in + 64 * i + 32);
      ss_tally_check(t, ops[i].result == SS_OK && memcmp(ek + (size_t)EK * i, gek, EK) == 0 &&
                            memcmp(dk + (size_t)DK * i, gdk, DK) == 0,
                     "each batched keygen equals golden", i);
    }
    t->cases += n;
  }
  free(ops);
  free(in);
  free(ek);
  free(dk);
}
