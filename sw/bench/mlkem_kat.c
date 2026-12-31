/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* mlkem_kat.c: see mlkem_kat.h. */
#include "mlkem_kat.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ss_mlkem.h"
#include "ss_mlkem_prog_exec.h"
#include "ss_vectors.h"

#define EK 1184u
#define DK 2400u
#define CT 1088u
#define H_OFF 0x00000u   /* H2C ring: 4096 x 32 bytes */
#define C_OFF 0x20000u   /* C2H ring */
#define SRC_OFF 0x40000u /* KAT_BATCH request buffers */
#define DST_OFF 0x80000u /* KAT_BATCH response buffers */
#define DK_H 2336u       /* H(ek) inside dk = dk_pke (1152) || ek (1184) || h (32) || z (32) */

static uint64_t xs(uint64_t *s) { /* xorshift64: test inputs only, not a cryptographic RNG */
  *s ^= *s << 13;
  *s ^= *s >> 7;
  *s ^= *s << 17;
  return *s;
}

static void fill(uint8_t *b, size_t n, uint64_t *s) {
  for (size_t i = 0; i < n; i++) b[i] = (uint8_t)xs(s);
}

void kat_note(struct kat_run *r, const char *msg) {
  if (r->errors < 20) printf("FAILED %s\n", msg);
  if (r->errors++ == 0) snprintf(r->first, sizeof r->first, "%s", msg);
}

static void check(struct kat_run *r, const struct kat_job *j, int ok, const char *what) {
  char m[200];
  r->checks++;
  if (ok) return;
  snprintf(m, sizeof m, "%s %lu: %s", j->what, j->id, what);
  kat_note(r, m);
}

int kat_setup(struct kat_run *r) {
  r->id = r->d.rd(r->d.ctx, SSDMA_OFF_R_ID);
  if (ssdma_id_version(r->id) < 3) {
    kat_note(r, "BAR0 ID is not SSPC v3 or v4 (0x5353504300000003 or 4), which mlkem-image and the loopback both read: a wrong or older image");
    return -1;
  }
  if (ssdma_reset(&r->d, 100)) {
    kat_note(r, "the soft reset did not finish within 100 ms");
    return -1;
  }
  if (r->d.arena_len < KAT_ARENA_MIN || ssdma_ring_init(&r->d, &r->h, SSDMA_OFF_R_H2C_BLK, 12, H_OFF) ||
      ssdma_ring_init(&r->d, &r->c, SSDMA_OFF_R_C2H_BLK, 12, C_OFF)) {
    kat_note(r, "ring setup failed");
    return -1;
  }
  ssdma_enable(&r->d, 1, 1);
  return 0;
}

/* The request packet (ssMlkemPkg): magic, version, op, tag, then the op's inputs. */
void kat_req(struct kat_job *j, unsigned op, const uint8_t *a, size_t an, const uint8_t *b, size_t bn) {
  memset(j, 0, sizeof *j);
  j->op = op;
  j->req[0] = SSMLKEM_REQ_MAGIC & 0xffu;
  j->req[1] = SSMLKEM_REQ_MAGIC >> 8;
  j->req[2] = SSMLKEM_VERSION;
  j->req[3] = (uint8_t)op;
  memcpy(j->req + 8, a, an);
  if (bn) memcpy(j->req + 8 + an, b, bn);
  j->req_len = 8 + an + bn;
}

static void want(struct kat_job *j, const uint8_t *a, size_t an, const uint8_t *b, size_t bn) {
  memcpy(j->want, a, an);
  if (bn) memcpy(j->want + an, b, bn);
  j->want_len = an + bn;
}

/* One answer: rsp is its KAT_BUF-byte buffer (0xa5 before the card wrote it), st its ring status. */
static void judge(struct kat_run *r, const struct kat_job *j, const uint8_t *rsp, uint32_t st) {
  uint8_t model[KAT_BUF];
  size_t m = ss_mlkem_prog_job(j->req, j->req_len, model), over = 0;
  uint32_t sample = ss_le32(rsp + 8) >> 8, job = ss_le32(rsp + 12);
  check(r, j, ss_prog_faults == 0, "the program model saw a fault");
  check(r, j, st == ((uint32_t)SSDMA_ST_DONE | (uint32_t)SSDMA_ST_EOP | (uint32_t)m), "ring status: DONE, EOP and the length");
  check(r, j, memcmp(rsp, model, 8) == 0, "header and tag");
  check(r, j, rsp[8] == j->status, "status");
  check(r, j, memcmp(rsp + 8, model + 8, 8) == 0, "status, sample_cycles and job_cycles equal the model's");
  check(r, j, memcmp(rsp + 16, model + 16, m - 16) == 0, "outputs equal the model's");
  if (j->want_len) check(r, j, m == 16 + j->want_len && memcmp(rsp + 16, j->want, j->want_len) == 0, "outputs equal NIST or golden");
  for (size_t i = m; i < KAT_BUF; i++) over += rsp[i] != 0xa5;
  check(r, j, over == 0, "nothing written past the answer");
  if (j->status >= 0x80) return; /* a framing error ran no program */
  check(r, j, sample != SSMLKEM_SAMPLE_CYCLES_MAX && job != SSMLKEM_JOB_CYCLES_MAX, "no saturated counter");
  if (r->lo[j->op] == 0 || job < r->lo[j->op]) r->lo[j->op] = job;
  if (job > r->hi[j->op]) r->hi[j->op] = job;
}

/* The answers come in any order when the image has several engines (ss 7.D): the tag says whose each one is */
int kat_batch(struct kat_run *r, struct kat_job *j, unsigned n) {
  uint8_t *src = r->d.arena + SRC_OFF, *dst = r->d.arena + DST_OFF;
  const uint32_t first = r->tag + 1;
  uint8_t seen[KAT_BATCH] = {0};
  uint64_t end;
  unsigned done = 0;
  char m[200];
  if (n == 0 || n > KAT_BATCH) {
    kat_note(r, "a batch of the wrong size");
    return -1;
  }
  memset(dst, 0xa5, (size_t)n * KAT_BUF);
  for (unsigned i = 0; i < n; i++) {
    uint32_t t = ++r->tag;
    for (unsigned b = 0; b < 4; b++) j[i].req[4 + b] = (uint8_t)(t >> (8 * b));
    memcpy(src + (size_t)i * KAT_BUF, j[i].req, j[i].req_len);
    ssdma_post(&r->d, &r->c, r->d.arena_iova + DST_OFF + (uint64_t)i * KAT_BUF, KAT_BUF, 0);
    ssdma_post(&r->d, &r->h, r->d.arena_iova + SRC_OFF + (uint64_t)i * KAT_BUF, (uint32_t)j[i].req_len, SSDMA_FLAG_EOP);
  }
  ssdma_doorbell(&r->d, &r->c);
  ssdma_doorbell(&r->d, &r->h);
  end = ssdma_now_ns() + (uint64_t)r->timeout_ms * 1000000u;
  while (done < n || r->h.head != r->h.tail) {
    struct ssdma_desc x;
    int got = 0;
    if (ssdma_reap(&r->d, &r->h, &x)) {
      got = 1;
      if (x.status & SSDMA_ST_ERR) break;
    }
    if (done < n && ssdma_reap(&r->d, &r->c, &x)) {
      got = 1;
      if (x.status & SSDMA_ST_ERR) break;
      const uint8_t *rsp = dst + (size_t)done++ * KAT_BUF;
      const uint32_t at = ss_le32(rsp + 4) - first;
      if (at >= n || seen[at]) {
        snprintf(m, sizeof m, "answer %u of a batch has tag 0x%x, which no job is waiting for", done, ss_le32(rsp + 4));
        kat_note(r, m);
        continue;
      }
      seen[at] = 1;
      judge(r, &j[at], rsp, x.status);
    }
    if (!got && ssdma_now_ns() > end) break;
  }
  r->cases += done;
  if (done == n && r->h.head == r->h.tail) return 0;
  snprintf(m, sizeof m, "%u of %u answers came back (timeout %u ms, or a halt): STATUS 0x%llx, ERR H2C 0x%llx C2H 0x%llx",
           done, n, r->timeout_ms, (unsigned long long)r->d.rd(r->d.ctx, SSDMA_OFF_R_STATUS),
           (unsigned long long)r->d.rd(r->d.ctx, SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_ERR),
           (unsigned long long)r->d.rd(r->d.ctx, SSDMA_OFF_R_C2H_BLK + SSDMA_OFF_C_ERR));
  kat_note(r, m);
  return -1;
}

static void nist_job(struct kat_job *j, unsigned op, const uint8_t *v) {
  static const char *const name[] = { "", "NIST keygen", "NIST encaps", "NIST decaps", "NIST ekcheck", "NIST dkcheck" };
  switch (op) { /* record layouts: ss_vectors.h */
  case SSMLKEM_OP_KEYGEN:
    kat_req(j, op, v + 8, 64, NULL, 0); /* d || z */
    want(j, v + 72, EK + DK, NULL, 0);  /* ek || dk */
    break;
  case SSMLKEM_OP_ENCAPS:
    kat_req(j, op, v + 8, EK + 32, NULL, 0);     /* ek || m */
    want(j, v + 8 + EK + 32, CT + 32, NULL, 0);  /* c || K */
    break;
  case SSMLKEM_OP_DECAPS:
    kat_req(j, op, v + 72, DK + CT, NULL, 0);    /* dk || c */
    want(j, v + 72 + DK + CT, 32, NULL, 0);      /* K */
    break;
  case SSMLKEM_OP_EKCHECK:
    kat_req(j, op, v + 8, EK, NULL, 0);
    j->status = v[7] ? SSMLKEM_ST_OK : SSMLKEM_ST_EK_INVALID;
    break;
  default:
    kat_req(j, op, v + 8, DK, NULL, 0);
    j->status = v[7] ? SSMLKEM_ST_OK : SSMLKEM_ST_DK_INVALID;
    break;
  }
  j->what = name[op];
  j->id = ss_le32(v);
}

int kat_nist(struct kat_run *r, const char *dir) {
  static const char *const set[] = { "keygen", "encaps", "decaps", "ekcheck", "dkcheck" };
  struct kat_job *j = calloc(KAT_BATCH, sizeof *j);
  uint64_t before = r->cases;
  int rc = j ? 0 : -1;
  for (unsigned op = 1; op <= 5 && rc == 0; op++) {
    struct ss_vecs v;
    char file[32];
    snprintf(file, sizeof file, "mlkem768_%s.hex", set[op - 1]);
    if (ss_vecs_load(&v, dir, file, op)) {
      rc = -1;
      break;
    }
    for (unsigned i = 0; i < v.count && rc == 0;) {
      unsigned n = 0;
      while (n < KAT_BATCH && i < v.count) nist_job(&j[n++], op, ss_vec(&v, i++));
      rc = kat_batch(r, j, n);
    }
    printf("nist: %s: %u cases\n", file, v.count);
    ss_vecs_free(&v);
  }
  free(j);
  if (rc || r->cases - before != KAT_NIST_CASES) {
    kat_note(r, "not every NIST case ran");
    return -1;
  }
  return 0;
}

/* One chain: keygen, encaps, decaps, decaps with one ciphertext bit flipped. The golden model makes
   every input and output, so a chain's four jobs can be in flight together. */
static void chain(struct kat_run *r, struct kat_job j[4], unsigned long id, uint64_t *s) {
  uint8_t d[32], z[32], m[32], ek[EK], dk[DK], c[CT], k[32], k2[32];
  uint64_t bit = xs(s) % (8u * CT);
  fill(d, 32, s);
  fill(z, 32, s);
  fill(m, 32, s);
  ss_mlkem768_keygen_internal(ek, dk, d, z);
  ss_mlkem768_encaps_internal(k, c, ek, m);
  kat_req(&j[0], SSMLKEM_OP_KEYGEN, d, 32, z, 32);
  want(&j[0], ek, EK, dk, DK);
  j[0].what = "chain keygen";
  kat_req(&j[1], SSMLKEM_OP_ENCAPS, ek, EK, m, 32);
  want(&j[1], c, CT, k, 32);
  j[1].what = "chain encaps";
  kat_req(&j[2], SSMLKEM_OP_DECAPS, dk, DK, c, CT);
  want(&j[2], k, 32, NULL, 0);
  j[2].what = "chain decaps";
  c[bit / 8] ^= (uint8_t)(1u << (bit % 8));
  ss_mlkem768_decaps_internal(k2, dk, c);
  kat_req(&j[3], SSMLKEM_OP_DECAPS, dk, DK, c, CT);
  want(&j[3], k2, 32, NULL, 0);
  j[3].what = "chain tampered decaps";
  for (unsigned i = 0; i < 4; i++) j[i].id = id;
  check(r, &j[3], memcmp(k, k2, 32) != 0, "the golden model rejects the tampered ciphertext");
}

int kat_chains(struct kat_run *r, unsigned long n, uint64_t seed) {
  struct kat_job *j = calloc(KAT_BATCH, sizeof *j);
  uint64_t s = seed * 0x9e3779b97f4a7c15ull | 1u;
  int rc = j ? 0 : -1;
  for (unsigned long i = 0; i < n && rc == 0 && r->errors == 0;) {
    unsigned k = 0;
    for (; k + 4 <= KAT_BATCH && i < n; k += 4) chain(r, &j[k], i++, &s);
    rc = kat_batch(r, j, k);
  }
  free(j);
  return rc;
}

/* The red run (design 1738): a decaps whose dk has one bit of H(ek) flipped, a request with a bad
   magic, then a good keygen, all queued together. */
int kat_red(struct kat_run *r, uint64_t seed) {
  struct kat_job *j = calloc(4, sizeof *j);
  uint64_t s = seed * 0x9e3779b97f4a7c15ull | 1u;
  int rc;
  if (!j) return -1;
  chain(r, j, 0, &s);
  j[3] = j[0]; /* the good keygen goes last */
  j[1] = j[2]; /* the honest decaps, its dk damaged */
  j[1].req[8 + DK_H] ^= 1u;
  j[1].status = SSMLKEM_ST_DK_INVALID;
  j[1].want_len = 0;
  j[1].what = "red: dk hash flipped";
  j[2] = j[0];
  j[2].req[0] ^= 1u;
  j[2].status = SSMLKEM_ST_BAD_HEADER;
  j[2].want_len = 0;
  j[2].what = "red: bad magic";
  j[3].what = "red: good keygen after";
  rc = kat_batch(r, j, 4);
  free(j);
  return rc;
}

/* A soft reset with jobs in the card (PR #84 review, finding 1), then a good batch in the same rings.
   room 0..449: words of C2H buffer for a keygen's 450-word answer. Fewer than 386 leave the answer
   stuck behind the card's 64-beat FIFO, beat 64 + room offered, so the reset drops it on its way out.
   room -1: the reset comes wait_us into a decaps instead. A reset counts as a hit only when the card
   shows it was in that state: the request all read (H2C BYTES) and, for room > 0, exactly room words of
   the answer written (C2H BYTES). For room 0 nothing shows the stuck answer; the wait is three keygens long. */
static int reset_once(struct kat_run *r, struct kat_job *j, int room, unsigned wait_us) {
  uint8_t *src = r->d.arena + SRC_OFF;
  const struct kat_job *x = &j[room < 0 ? 2 : 0];
  const uint32_t hb = SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_BYTES, cb = SSDMA_OFF_R_C2H_BLK + SSDMA_OFF_C_BYTES;
  const uint64_t h0 = r->d.rd(r->d.ctx, hb), c0 = r->d.rd(r->d.ctx, cb); /* the last batch's bytes */
  uint64_t end, in, t;
  int hit;
  char m[200];
  memcpy(src, x->req, x->req_len);
  if (room > 0) {
    ssdma_post(&r->d, &r->c, r->d.arena_iova + DST_OFF, (uint32_t)room * 8u, 0);
    ssdma_doorbell(&r->d, &r->c);
  }
  ssdma_post(&r->d, &r->h, r->d.arena_iova + SRC_OFF, (uint32_t)x->req_len, SSDMA_FLAG_EOP);
  ssdma_doorbell(&r->d, &r->h);
  /* Wait until the card has read the whole request, and written all the answer there is room for. */
  end = ssdma_now_ns() + (uint64_t)r->timeout_ms * 1000000u;
  do {
    hit = r->d.rd(r->d.ctx, hb) - h0 == x->req_len &&
          (room <= 0 || r->d.rd(r->d.ctx, cb) - c0 == (uint64_t)room * 8u);
  } while (!hit && ssdma_now_ns() < end);
  in = ssdma_now_ns();
  t = in + (uint64_t)wait_us * 1000u;
  while (ssdma_now_ns() < t) {
  }
  /* A decaps takes 77 us from its last beat (7,731 cycles, ss 7.B): past that, the reset lands on a waiting answer instead. */
  if (room < 0 && ssdma_now_ns() - in > 74000u) hit = 0;
  if (hit) r->hits++;
  r->resets++;
  if (kat_setup(r)) {
    /* The card can't recover from this without being programmed again: say so, and stop. */
    snprintf(m, sizeof m, "after a reset with room %d, %u us: the card did not come back; do not retry", room, wait_us);
    kat_note(r, m);
    return -1;
  }
  return kat_batch(r, j, 4);
}

int kat_resets(struct kat_run *r, unsigned long n, uint64_t seed) {
  static const int rooms[] = { 0, 1, 136, 384, 385 }; /* beats 64, 65, 200, 448, 449 (the last) */
  struct kat_job *j = calloc(4, sizeof *j);
  uint64_t s = seed * 0x9e3779b97f4a7c15ull | 1u;
  int rc = j ? 0 : -1;
  for (unsigned long i = 0; i < n && rc == 0 && r->errors == 0; i++) {
    uint64_t before = r->hits;
    chain(r, j, i, &s);
    for (unsigned k = 0; k < 5 && rc == 0; k++) rc = reset_once(r, j, rooms[k], 200); /* a keygen takes 45 us */
    if (rc == 0 && r->hits - before < 5) {
      kat_note(r, "a reset meant for a stuck answer came with the card in another state");
      break;
    }
    for (unsigned k = 0; k < 3 && rc == 0; k++) rc = reset_once(r, j, -1, (unsigned)(xs(&s) % 65u)); /* a decaps, 77 */
  }
  if (rc == 0 && r->errors == 0 && r->hits * 10 < r->resets * 9) kat_note(r, "under 90% of the resets landed on the job they were meant for");
  free(j);
  return rc;
}
