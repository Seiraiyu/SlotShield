// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
/* ss_mlkem_prog_test.c: mlkem-prog's checks (design 1738, "Program-level KAT"; plan ss 5.A).
 *
 *   ss-mlkem-prog-test <vectors dir> <chains> <seed> [--corrupt]
 *
 * 1. every NIST ACVP ML-KEM-768 case in verif/kat/vectors through the program, byte for byte, and
 *    through the golden model's own ML-KEM functions too: the program is built from the golden
 *    model's building blocks and the chains below trust its full functions, so NIST is the
 *    independent reference for both, and a golden/NIST disagreement fails the run by itself;
 * 2. <chains> random keygen -> encaps -> decaps -> tampered-decaps chains against the golden model
 *    (verif/golden/ss_mlkem.c), every 8th with a bad ek and a bad dk;
 * 3. every framing error, and a good job after them;
 * 4. the cycle model: per kind, job_cycles - sample_cycles is one value; tampered decaps = decaps.
 * Prints PROG_CHECK FAILED for a failed check (the first 20), PROG_CYCLES per kind and one
 * PROG_RESULT line; exits 1 on any error or on no checks. --corrupt flips one index byte of
 * ENCAPS's first SAMPLE micro-op (job neg-mlkem-prog), and the run must fail. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../../golden/ss_mlkem.h"
#include "ss_mlkem_prog_exec.h"

#define EKB SS_MLKEM768_EK_BYTES
#define DKB SS_MLKEM768_DK_BYTES
#define CTB SS_MLKEM768_CT_BYTES

enum { KG, EN, DE, DET, EKC, DKC, NKINDS };
static const char *const KIND[NKINDS] = {"keygen", "encaps", "decaps", "decaps-tampered", "ekcheck", "dkcheck"};

static unsigned long checks, errors, cases;
static unsigned long kjobs[NKINDS];
static uint32_t kfixed[NKINDS], kmin[NKINDS], kmax[NKINDS];

static uint8_t req[SSMLKEM_REQ_WORDS_DECAPS * 8];
static uint8_t rsp[SSMLKEM_RSP_WORDS_KEYGEN * 8];

static void check(int ok, const char *what, unsigned long id) {
  checks++;
  if (ok) return;
  errors++;
  if (errors <= 20) printf("PROG_CHECK FAILED %s (case %lu)\n", what, id);
}

static uint32_t le32(const uint8_t *b) {
  return (uint32_t)b[0] | (uint32_t)b[1] << 8 | (uint32_t)b[2] << 16 | (uint32_t)b[3] << 24;
}

static uint64_t get64(const uint8_t *b) {
  uint64_t v = 0;
  for (unsigned j = 0; j < 8; j++) v |= (uint64_t)b[j] << (8 * j);
  return v;
}

static void put64(uint8_t *b, uint64_t v) {
  for (unsigned j = 0; j < 8; j++) b[j] = (uint8_t)(v >> (8 * j));
}

static int all_zero(const uint8_t *b, size_t n) {
  for (size_t i = 0; i < n; i++)
    if (b[i] != 0) return 0;
  return 1;
}

static uint64_t hdr(unsigned op, uint32_t tag) {
  return SSMLKEM_REQ_MAGIC | (uint64_t)SSMLKEM_VERSION << 16 | (uint64_t)op << 24 | (uint64_t)tag << 32;
}

/* One job: the header, then n payload bytes. Returns the response length. */
static size_t job(unsigned op, uint32_t tag, const uint8_t *p, size_t n) {
  put64(req, hdr(op, tag));
  memcpy(req + 8, p, n);
  return ss_mlkem_prog_job(req, 8 + n, rsp);
}

/* Checks the response's length and header; returns its status. */
static unsigned header(size_t len, unsigned words, unsigned op, uint32_t tag, unsigned long id) {
  uint64_t w0 = get64(rsp), w1 = get64(rsp + 8);
  check(len == (size_t)words * 8, "response length", id);
  check((w0 & 0xFFFFu) == SSMLKEM_RSP_MAGIC && ((w0 >> 16) & 0xFFu) == SSMLKEM_VERSION &&
            ((w0 >> 24) & 0xFFu) == op && (w0 >> 32) == tag,
        "response header word 0 (magic, version, op, tag)", id);
  check(((w1 >> 8) & 0xFFFFFFu) < SSMLKEM_SAMPLE_CYCLES_MAX && (w1 >> 32) < SSMLKEM_JOB_CYCLES_MAX,
        "cycle counters below saturation", id);
  return (unsigned)(w1 & 0xFFu);
}

/* The cycle model per kind: job_cycles - sample_cycles must be one value. */
static void record(int kind, unsigned long id) {
  uint64_t w1 = get64(rsp + 8);
  uint32_t jc = (uint32_t)(w1 >> 32), sc = (uint32_t)((w1 >> 8) & 0xFFFFFFu);
  check(jc > sc, "job_cycles above sample_cycles", id);
  if (kjobs[kind]++ == 0) {
    kfixed[kind] = jc - sc;
    kmin[kind] = kmax[kind] = jc;
    return;
  }
  check(jc - sc == kfixed[kind], "job_cycles - sample_cycles is one value per kind", id);
  if (jc < kmin[kind]) kmin[kind] = jc;
  if (jc > kmax[kind]) kmax[kind] = jc;
}

/* ---- NIST vectors (verif/kat/vectors; format: verif/kat/tools/acvp2hex.py) ---- */
typedef struct {
  const uint8_t *rec;
  unsigned count, len;
} vecs;

static int load(const char *dir, const char *name, unsigned code, vecs *v) {
  char path[4096], line[1024];
  size_t cap = (size_t)1 << 20, n = 0, want;
  uint8_t *b = malloc(cap);
  FILE *f;
  snprintf(path, sizeof path, "%s/%s", dir, name);
  f = fopen(path, "r");
  if (f == NULL || b == NULL) {
    printf("cannot read %s\n", path);
    check(0, "read a vector file", code);
    if (f != NULL) fclose(f);
    free(b);
    return 0;
  }
  while (fgets(line, sizeof line, f) != NULL) {
    const char *p = line;
    while (*p == ' ' || *p == '\t') p++;
    if (p[0] == '/' && p[1] == '/') continue;
    for (;;) {
      unsigned x;
      int used;
      if (sscanf(p, " %2x%n", &x, &used) != 1) break;
      if (n == cap) {
        uint8_t *nb = realloc(b, cap * 2);
        if (nb == NULL) break;
        b = nb;
        cap *= 2;
      }
      b[n++] = (uint8_t)x;
      p += used;
    }
  }
  fclose(f);
  want = n >= 16 ? 16 + (size_t)le32(b + 8) * le32(b + 12) + 4 : 0;
  if (n < 20 || memcmp(b, "SSKV", 4) != 0 || b[4] != 1 || b[5] != code || n != want ||
      memcmp(b + n - 4, "END!", 4) != 0) {
    printf("%s: not an SSKV v1 file of function %u\n", path, code);
    check(0, "vector file format", code);
    free(b);
    return 0;
  }
  v->rec = b + 16;
  v->count = le32(b + 8);
  v->len = le32(b + 12);
  printf("%s: %u cases\n", name, v->count);
  return 1;
}

static void nist(const char *dir) {
  static uint8_t gek[EKB], gdk[DKB], gc[CTB], gk[32];
  vecs v;
  if (load(dir, "mlkem768_keygen.hex", 1, &v))
    for (unsigned i = 0; i < v.count; i++) {
      const uint8_t *r = v.rec + (size_t)i * v.len, *dz = r + 8, *ek = r + 72, *dk = ek + EKB;
      uint32_t tc = le32(r);
      size_t len = job(SSMLKEM_OP_KEYGEN, tc, dz, 64);
      check(header(len, SSMLKEM_RSP_WORDS_KEYGEN, SSMLKEM_OP_KEYGEN, tc, tc) == SSMLKEM_ST_OK, "keygen status", tc);
      check(memcmp(rsp + 16, ek, EKB) == 0, "keygen ek equals NIST", tc);
      check(memcmp(rsp + 16 + EKB, dk, DKB) == 0, "keygen dk equals NIST", tc);
      record(KG, tc);
      ss_mlkem768_keygen_internal(gek, gdk, dz, dz + 32);
      check(memcmp(gek, ek, EKB) == 0 && memcmp(gdk, dk, DKB) == 0, "golden keygen equals NIST", tc);
      cases++;
    }
  if (load(dir, "mlkem768_encaps.hex", 2, &v))
    for (unsigned i = 0; i < v.count; i++) {
      const uint8_t *r = v.rec + (size_t)i * v.len, *ek = r + 8, *c = ek + EKB + 32, *k = c + CTB;
      uint32_t tc = le32(r);
      size_t len = job(SSMLKEM_OP_ENCAPS, tc, ek, EKB + 32); /* ek || m */
      check(header(len, SSMLKEM_RSP_WORDS_ENCAPS, SSMLKEM_OP_ENCAPS, tc, tc) == SSMLKEM_ST_OK, "encaps status", tc);
      check(memcmp(rsp + 16, c, CTB) == 0, "encaps c equals NIST", tc);
      check(memcmp(rsp + 16 + CTB, k, 32) == 0, "encaps K equals NIST", tc);
      record(EN, tc);
      ss_mlkem768_encaps_internal(gk, gc, ek, ek + EKB);
      check(memcmp(gc, c, CTB) == 0 && memcmp(gk, k, 32) == 0, "golden encaps equals NIST", tc);
      cases++;
    }
  if (load(dir, "mlkem768_decaps.hex", 3, &v))
    for (unsigned i = 0; i < v.count; i++) {
      const uint8_t *r = v.rec + (size_t)i * v.len, *dk = r + 8 + 64, *k = dk + DKB + CTB;
      uint32_t tc = le32(r);
      size_t len = job(SSMLKEM_OP_DECAPS, tc, dk, DKB + CTB); /* dk || c */
      check(header(len, SSMLKEM_RSP_WORDS_DECAPS, SSMLKEM_OP_DECAPS, tc, tc) == SSMLKEM_ST_OK, "decaps status", tc);
      check(memcmp(rsp + 16, k, 32) == 0, "decaps K equals NIST (implicit rejection included)", tc);
      record(DE, tc);
      ss_mlkem768_decaps_internal(gk, dk, dk + DKB);
      check(memcmp(gk, k, 32) == 0, "golden decaps equals NIST", tc);
      cases++;
    }
  if (load(dir, "mlkem768_ekcheck.hex", 4, &v))
    for (unsigned i = 0; i < v.count; i++) {
      const uint8_t *r = v.rec + (size_t)i * v.len;
      uint32_t tc = le32(r);
      unsigned want = r[7] ? SSMLKEM_ST_OK : SSMLKEM_ST_EK_INVALID;
      size_t len = job(SSMLKEM_OP_EKCHECK, tc, r + 8, EKB);
      check(header(len, SSMLKEM_RSP_WORDS_CHECK, SSMLKEM_OP_EKCHECK, tc, tc) == want, "ekcheck equals NIST", tc);
      record(EKC, tc);
      check(ss_mlkem768_ek_check(r + 8) == (r[7] != 0), "golden ek check equals NIST", tc);
      cases++;
    }
  if (load(dir, "mlkem768_dkcheck.hex", 5, &v))
    for (unsigned i = 0; i < v.count; i++) {
      const uint8_t *r = v.rec + (size_t)i * v.len;
      uint32_t tc = le32(r);
      unsigned want = r[7] ? SSMLKEM_ST_OK : SSMLKEM_ST_DK_INVALID;
      size_t len = job(SSMLKEM_OP_DKCHECK, tc, r + 8, DKB);
      check(header(len, SSMLKEM_RSP_WORDS_CHECK, SSMLKEM_OP_DKCHECK, tc, tc) == want, "dkcheck equals NIST", tc);
      record(DKC, tc);
      check(ss_mlkem768_dk_check(r + 8) == (r[7] != 0), "golden dk check equals NIST", tc);
      cases++;
    }
}

/* ---- Random chains against the golden model ---- */
static uint64_t rng;

static uint64_t rnd(void) { /* xorshift64: test inputs only, not a cryptographic RNG */
  rng ^= rng << 13;
  rng ^= rng >> 7;
  rng ^= rng << 17;
  return rng;
}

static void rbytes(uint8_t *b, size_t n) {
  for (size_t i = 0; i < n; i++) b[i] = (uint8_t)(rnd() >> 32);
}

/* A bad ek (a 12-bit value >= q: 7.2) and a bad dk (h flipped: 7.3), each as a job and a check. */
static void bad_keys(unsigned long id, const uint8_t *ek, const uint8_t *dk, const uint8_t *c) {
  static uint8_t ekm[EKB + 32], dkc[DKB + CTB];
  uint32_t tag = (uint32_t)id;
  memcpy(ekm, ek, EKB);
  memset(ekm + EKB, 0x5A, 32);
  ekm[0] = 0xFF; /* coefficient 0 of t-hat[0] = 4095 */
  ekm[1] |= 0x0F;
  check(header(job(SSMLKEM_OP_ENCAPS, tag, ekm, EKB + 32), SSMLKEM_RSP_WORDS_ENCAPS, SSMLKEM_OP_ENCAPS, tag, id) ==
            SSMLKEM_ST_EK_INVALID, "encaps with a bad ek: EK_INVALID", id);
  check(all_zero(rsp + 16, CTB + 32), "encaps with a bad ek: c and K zero", id);
  record(EN, id);
  check(header(job(SSMLKEM_OP_EKCHECK, tag, ekm, EKB), SSMLKEM_RSP_WORDS_CHECK, SSMLKEM_OP_EKCHECK, tag, id) ==
            SSMLKEM_ST_EK_INVALID, "ekcheck of a bad ek", id);
  record(EKC, id);
  check(header(job(SSMLKEM_OP_EKCHECK, tag, ek, EKB), SSMLKEM_RSP_WORDS_CHECK, SSMLKEM_OP_EKCHECK, tag, id) ==
            SSMLKEM_ST_OK, "ekcheck of a good ek", id);
  record(EKC, id);
  memcpy(dkc, dk, DKB);
  memcpy(dkc + DKB, c, CTB);
  dkc[DKB - 64] ^= 1u; /* the first byte of h = H(ek) inside dk */
  check(header(job(SSMLKEM_OP_DECAPS, tag, dkc, DKB + CTB), SSMLKEM_RSP_WORDS_DECAPS, SSMLKEM_OP_DECAPS, tag, id) ==
            SSMLKEM_ST_DK_INVALID, "decaps with a bad dk: DK_INVALID", id);
  check(all_zero(rsp + 16, 32), "decaps with a bad dk: K zero", id);
  record(DE, id);
  check(header(job(SSMLKEM_OP_DKCHECK, tag, dkc, DKB), SSMLKEM_RSP_WORDS_CHECK, SSMLKEM_OP_DKCHECK, tag, id) ==
            SSMLKEM_ST_DK_INVALID, "dkcheck of a bad dk", id);
  record(DKC, id);
  check(header(job(SSMLKEM_OP_DKCHECK, tag, dk, DKB), SSMLKEM_RSP_WORDS_CHECK, SSMLKEM_OP_DKCHECK, tag, id) ==
            SSMLKEM_ST_OK, "dkcheck of a good dk", id);
  record(DKC, id);
  cases += 6;
}

static void chains(unsigned long n, unsigned long long seed) {
  static uint8_t dz[64], ek[EKB], dk[DKB], ekm[EKB + 32], dkc[DKB + CTB], c[CTB], k[32], kt[32];
  rng = (seed * 0x9E3779B97F4A7C15ull) | 1u;
  for (unsigned long i = 0; i < n; i++) {
    unsigned long id = 1000000ul + i, bit;
    uint32_t tag = (uint32_t)id;
    rbytes(dz, sizeof dz);
    rbytes(ekm + EKB, 32); /* m */
    ss_mlkem768_keygen_internal(ek, dk, dz, dz + 32);
    check(header(job(SSMLKEM_OP_KEYGEN, tag, dz, 64), SSMLKEM_RSP_WORDS_KEYGEN, SSMLKEM_OP_KEYGEN, tag, id) ==
              SSMLKEM_ST_OK, "random keygen status", id);
    check(memcmp(rsp + 16, ek, EKB) == 0 && memcmp(rsp + 16 + EKB, dk, DKB) == 0,
          "random keygen equals the golden model", id);
    record(KG, id);
    memcpy(ekm, ek, EKB);
    ss_mlkem768_encaps_internal(k, c, ek, ekm + EKB);
    check(header(job(SSMLKEM_OP_ENCAPS, tag, ekm, EKB + 32), SSMLKEM_RSP_WORDS_ENCAPS, SSMLKEM_OP_ENCAPS, tag, id) ==
              SSMLKEM_ST_OK, "random encaps status", id);
    check(memcmp(rsp + 16, c, CTB) == 0 && memcmp(rsp + 16 + CTB, k, 32) == 0,
          "random encaps equals the golden model", id);
    record(EN, id);
    memcpy(dkc, dk, DKB);
    memcpy(dkc + DKB, c, CTB);
    check(header(job(SSMLKEM_OP_DECAPS, tag, dkc, DKB + CTB), SSMLKEM_RSP_WORDS_DECAPS, SSMLKEM_OP_DECAPS, tag, id) ==
              SSMLKEM_ST_OK, "random decaps status", id);
    check(memcmp(rsp + 16, k, 32) == 0, "random decaps returns the encaps K", id);
    record(DE, id);
    bit = (unsigned long)(rnd() % (CTB * 8u));
    dkc[DKB + bit / 8] ^= (uint8_t)(1u << (bit % 8));
    ss_mlkem768_decaps_internal(kt, dk, dkc + DKB);
    check(header(job(SSMLKEM_OP_DECAPS, tag, dkc, DKB + CTB), SSMLKEM_RSP_WORDS_DECAPS, SSMLKEM_OP_DECAPS, tag, id) ==
              SSMLKEM_ST_OK, "tampered decaps status is OK (rejection never shows)", id);
    check(memcmp(rsp + 16, kt, 32) == 0, "tampered decaps equals the golden model (implicit rejection)", id);
    check(memcmp(rsp + 16, k, 32) != 0, "tampered decaps K differs from the honest K", id);
    record(DET, id);
    cases += 4;
    if (i % 8 == 0) bad_keys(id, ek, dk, c);
  }
}

/* ---- Framing: every error gives a header-only completion, and the next job still works ---- */
static void framing(void) {
  static const uint8_t zeros[64];
  static uint8_t ek[EKB], dk[DKB];
  static const struct {
    uint64_t hdr;
    size_t payload;
    unsigned status;
    const char *what;
  } bad[] = {
      {(SSMLKEM_REQ_MAGIC ^ 1u) | (uint64_t)SSMLKEM_VERSION << 16 | (uint64_t)SSMLKEM_OP_KEYGEN << 24 | 11ull << 32,
       64, SSMLKEM_ST_BAD_HEADER, "bad magic"},
      {SSMLKEM_REQ_MAGIC | (uint64_t)(SSMLKEM_VERSION + 1u) << 16 | (uint64_t)SSMLKEM_OP_KEYGEN << 24 | 12ull << 32,
       64, SSMLKEM_ST_BAD_HEADER, "bad version"},
      {SSMLKEM_REQ_MAGIC | (uint64_t)SSMLKEM_VERSION << 16 | 0ull << 24 | 13ull << 32, 64, SSMLKEM_ST_BAD_OP, "op 0"},
      {SSMLKEM_REQ_MAGIC | (uint64_t)SSMLKEM_VERSION << 16 | 6ull << 24 | 14ull << 32, 64, SSMLKEM_ST_BAD_OP, "op 6"},
      {SSMLKEM_REQ_MAGIC | (uint64_t)SSMLKEM_VERSION << 16 | (uint64_t)SSMLKEM_OP_KEYGEN << 24 | 15ull << 32,
       56, SSMLKEM_ST_BAD_LENGTH, "keygen one word short"},
      {SSMLKEM_REQ_MAGIC | (uint64_t)SSMLKEM_VERSION << 16 | (uint64_t)SSMLKEM_OP_KEYGEN << 24 | 16ull << 32,
       72, SSMLKEM_ST_BAD_LENGTH, "keygen one word long"},
      {SSMLKEM_REQ_MAGIC | (uint64_t)SSMLKEM_VERSION << 16 | (uint64_t)SSMLKEM_OP_DECAPS << 24 | 17ull << 32,
       64, SSMLKEM_ST_BAD_LENGTH, "decaps with a keygen's length"},
  };
  for (unsigned i = 0; i < sizeof bad / sizeof bad[0]; i++) {
    unsigned long id = 2000ul + i;
    size_t len;
    put64(req, bad[i].hdr);
    memset(req + 8, 0, bad[i].payload);
    len = ss_mlkem_prog_job(req, 8 + bad[i].payload, rsp);
    check(header(len, SSMLKEM_RSP_WORDS_CHECK, (unsigned)(bad[i].hdr >> 24) & 0xFFu, (uint32_t)(bad[i].hdr >> 32),
                 id) == bad[i].status, bad[i].what, id);
  }
  check(header(ss_mlkem_prog_job(req, 0, rsp), SSMLKEM_RSP_WORDS_CHECK, 0, 0, 2100) == SSMLKEM_ST_BAD_HEADER,
        "an empty packet", 2100);
  ss_mlkem768_keygen_internal(ek, dk, zeros, zeros + 32);
  check(header(job(SSMLKEM_OP_KEYGEN, 18, zeros, 64), SSMLKEM_RSP_WORDS_KEYGEN, SSMLKEM_OP_KEYGEN, 18, 2101) ==
            SSMLKEM_ST_OK, "a good job after the errors", 2101);
  check(memcmp(rsp + 16, ek, EKB) == 0 && memcmp(rsp + 16 + EKB, dk, DKB) == 0,
        "a good job after the errors equals the golden model", 2101);
  cases += sizeof bad / sizeof bad[0] + 2;
}

int main(int argc, char **argv) {
  if (argc < 4 || argc > 5 || (argc == 5 && strcmp(argv[4], "--corrupt") != 0)) {
    fprintf(stderr, "usage: ss-mlkem-prog-test <vectors dir> <chains> <seed> [--corrupt]\n");
    return 2;
  }
  if (argc == 5) {
    ss_prog_corrupt = ss_mlkem_prog_find(SSMLKEM_U_SAMPLE, SSMLKEM_OP_ENCAPS);
    printf("--corrupt: micro-op %d (ENCAPS's first SAMPLE) runs with its first index byte flipped\n",
           ss_prog_corrupt);
    check(ss_prog_corrupt >= 0, "ENCAPS has a SAMPLE micro-op to corrupt", 0);
  }
  nist(argv[1]);
  chains(strtoul(argv[2], NULL, 10), strtoull(argv[3], NULL, 10));
  framing();
  for (int k = 0; k < NKINDS; k++) {
    check(kjobs[k] > 0, "every kind ran", (unsigned long)k);
    printf("PROG_CYCLES kind=%s jobs=%lu job_cycles=%lu..%lu job_minus_sample=%lu (provisional model)\n", KIND[k],
           kjobs[k], (unsigned long)kmin[k], (unsigned long)kmax[k], (unsigned long)kfixed[k]);
  }
  check(kfixed[DET] == kfixed[DE], "tampered decaps takes as long as decaps", 0);
  /* The two kinds with no SAMPLE, by hand from ssMlkemPkg's pinned model (plan 5.B Task 2):
   * ekcheck is 3 DECODE_12s; dkcheck is HASH (SHA3-256 of 1184 bytes, 4 words out: ss 2's formula
   * gives 1 + 148 + 1 + 24*9 + 4 = 370) then CMP of 4 words. */
  check(kfixed[EKC] == 3u * (128u + SSMLKEM_LAT_DEC_C + SSMLKEM_LAT_SEQ), "ekcheck cycles are 3 DECODEs (405)", 0);
  check(kfixed[DKC] == (SSMLKEM_LAT_HASH_C + 370u + SSMLKEM_LAT_SEQ) + (4u + SSMLKEM_LAT_MOVE_C + SSMLKEM_LAT_SEQ),
        "dkcheck cycles are HASH + CMP (386)", 0);
  check(ss_prog_faults == 0, "no program faults", 0);
  printf("PROG_RESULT cases=%lu checks=%lu errors=%lu\n", cases, checks, errors);
  return (errors != 0 || checks == 0) ? 1 : 0;
}
