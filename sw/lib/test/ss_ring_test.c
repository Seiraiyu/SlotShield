/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss-ring-test: the ring core (sw/driver/ss_ring.c) against the card fake (plan 6.A Task 11). The ID
   check and its one reset on all ones (plan 6.C Task 20), the image probe, loopback stress at several
   ring sizes (16-bit index rollover at log2 1), a full ring, bad lengths, the engine hook, deadlines,
   the debug hold (plan 6.C), a reset with jobs in flight (plan 6.D), ring errors (a foreign tag, an H2C halt), truncation, wiping,
   shutdown, and a card whose reset never finishes (plan 6.D). Prints each failed check and RING_RESULT checks=<n> errors=<m>; exits 1 on any failure. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "ss_fake.h"
#include "ss_mlkem.h"
#include "ssmlkem_job.h"

#define SEC 1000000000ull

static unsigned checks, fails;
#define T(cond, what)                                       \
  do {                                                      \
    checks++;                                               \
    if (!(cond)) {                                          \
      fails++;                                              \
      printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, what); \
    }                                                       \
  } while (0)

static uint64_t rng = 88172645463325252ull;
static uint64_t rnd(void) { /* xorshift64: test data, not a cryptographic RNG */
  rng ^= rng << 13;
  rng ^= rng >> 7;
  rng ^= rng << 17;
  return rng;
}

static void fill(uint8_t *b, size_t n) {
  for (size_t i = 0; i < n; i++) b[i] = (uint8_t)rnd();
}

static void put64(uint8_t *b, uint64_t v) {
  for (unsigned j = 0; j < 8; j++) b[j] = (uint8_t)(v >> (8 * j));
}

static int wiped(const struct ss_fake *f) {
  for (int ch = 0; ch < 2; ch++)
    for (uint32_t i = 0; i < f->ring.n; i++)
      for (uint32_t k = 0; k < SS_RING_BUF_BYTES; k++)
        if (f->buf[ch][i][k]) return 0;
  for (int i = 0; i < SS_FAKE_SPARES; i++)
    for (uint32_t k = 0; k < SS_RING_BUF_BYTES; k++)
      if (f->spare[i][k]) return 0;
  return 1;
}

static void sleep_ms(unsigned ms) {
  struct timespec t = {0, (long)ms * 1000000};
  nanosleep(&t, NULL);
}

static struct ss_job job(uint64_t tag, const uint8_t *in, uint32_t len, uint8_t *out, uint32_t out_len) {
  struct ss_job j = {tag, (uintptr_t)in, (uintptr_t)out, len, out_len};
  return j;
}

/* One job in, one completion out */
static int one(struct ss_fake *f, const uint8_t *in, uint32_t len, uint8_t *out, uint32_t out_len,
               struct ss_cpl *c) {
  struct ss_job j = job(7, in, len, out, out_len);
  if (ss_fake_submit(f, &j, 1) != 1) return -1;
  return ss_fake_reap(f, c, 1) == 1 ? 0 : -1;
}

static void t_id(void) {
  T(ss_ring_id_version(0x5353504300000002ull) == 2, "ID SSPC v2 accepted");
  T(ss_ring_id_version(0x5353504300000003ull) == 3, "ID SSPC v3 accepted (plan 6.B)");
  T(ss_ring_id_version(0x5353504300000001ull) < 0, "ID SSPC v1 refused");
  T(ss_ring_id_version(0x5353504300000004ull) == 4, "ID SSPC v4 accepted (plan 7.C)");
  T(ss_ring_id_version(0x5353504300000005ull) < 0, "ID SSPC v5 refused");
  T(ss_ring_id_version(0) < 0 && ss_ring_id_version(~0ull) < 0, "0 and all-ones refused");
}

/* ss_ring_id_check (plan 6.C Task 20, runs 351 and 354): the ID reads, then reset returns rc */
struct idfake {
  uint64_t reads[2];
  unsigned nread, nreset;
  uint32_t off;
  int rc;
};
static uint64_t idf_rd(void *ctx, uint32_t off) {
  struct idfake *f = ctx;
  f->off = off;
  return f->reads[f->nread < 2 ? f->nread++ : 1];
}
static int idf_reset(void *ctx) {
  struct idfake *f = ctx;
  f->nreset++;
  return f->rc;
}

static void t_id_check(void) {
  struct ss_id_check c;
  struct idfake good = {{0x5353504300000003ull, 0}, 0, 0, 0, 0};
  T(ss_ring_id_check(idf_rd, idf_reset, &good, &c) == 3 && good.nreset == 0 && good.nread == 1 &&
    !c.reset_tried && c.second == 0x5353504300000003ull && good.off == SSDMA_OFF_R_ID,
    "id check: a good ID, one read, no reset");
  struct idfake cured = {{~0ull, 0x5353504300000003ull}, 0, 0, 0, 0};
  T(ss_ring_id_check(idf_rd, idf_reset, &cured, &c) == 3 && cured.nreset == 1 && cured.nread == 2 &&
    c.reset_tried && c.reset_rc == 0 && c.first == ~0ull && c.second == 0x5353504300000003ull,
    "id check: all ones, one reset, then a good ID");
  struct idfake still = {{~0ull, ~0ull}, 0, 0, 0, 0};
  T(ss_ring_id_check(idf_rd, idf_reset, &still, &c) < 0 && still.nreset == 1 && still.nread == 2 &&
    c.reset_tried && c.second == ~0ull, "id check: all ones, one reset, still all ones: refused");
  struct idfake noreset = {{~0ull, 0x5353504300000003ull}, 0, 0, 0, -25};
  T(ss_ring_id_check(idf_rd, idf_reset, &noreset, &c) < 0 && noreset.nreset == 1 &&
    noreset.nread == 1 && c.reset_rc == -25, "id check: a refused reset is not read again: refused");
  struct idfake zero = {{0, 0x5353504300000003ull}, 0, 0, 0, 0};
  T(ss_ring_id_check(idf_rd, idf_reset, &zero, &c) < 0 && zero.nreset == 0 && zero.nread == 1,
    "id check: a wrong ID that isn't all ones: refused, no reset");
  struct idfake v1 = {{0x5353504300000001ull, 0x5353504300000003ull}, 0, 0, 0, 0};
  T(ss_ring_id_check(idf_rd, idf_reset, &v1, &c) < 0 && v1.nreset == 0,
    "id check: an unknown version: refused, no reset");
}

static void t_probe(void) {
  static const unsigned l[] = {1, 2, 8, 12};
  struct ss_fake f;
  for (unsigned i = 0; i < 4; i++) {
    T(ss_fake_init(&f, 0, l[i], SEC) == 0 && f.image == SS_IMAGE_LOOPBACK, "loopback image found");
    ss_fake_free(&f);
  }
  T(ss_fake_init(&f, 1, 8, SEC) == 0 && f.image == SS_IMAGE_ENGINE, "engine image found");
  ss_fake_free(&f);
}

/* Random packets in batches of up to the ring size, every byte compared, the caller's tag back. */
static void t_loop(unsigned log2, unsigned jobs, unsigned maxw) {
  static uint8_t in[256][SS_MAX_JOB_BYTES], out[256][SS_MAX_JOB_BYTES];
  struct ss_job j[256];
  struct ss_cpl c[256];
  struct ss_fake f;
  unsigned done = 0, bad = 0, batch;
  if (ss_fake_init(&f, 0, log2, SEC)) {
    T(0, "the fake starts");
    return;
  }
  batch = f.ring.n < 256 ? f.ring.n : 256;
  while (done < jobs) {
    unsigned k = jobs - done < batch ? jobs - done : batch, got = 0;
    for (unsigned i = 0; i < k; i++) {
      uint32_t len = 8u * (1u + (uint32_t)(rnd() % maxw));
      fill(in[i], len);
      j[i] = job(done + i, in[i], len, out[i], SS_MAX_JOB_BYTES);
    }
    if (ss_fake_submit(&f, j, k) != (int)k) {
      T(0, "a batch no bigger than the ring is accepted whole");
      break;
    }
    while (got < k) {
      int r = ss_fake_reap(&f, c + got, k - got);
      if (r <= 0) break;
      got += (unsigned)r;
    }
    if (got != k) {
      T(0, "every job of the batch completes");
      break;
    }
    for (unsigned i = 0; i < k; i++) {
      unsigned x = (unsigned)(c[i].user_tag - done);
      if (x >= k || c[i].err || c[i].len != j[x].in_len || memcmp(out[x], in[x], c[i].len)) bad++;
    }
    done += k;
  }
  T(bad == 0, "every echoed byte equal, the caller's tag restored (design 1765, \"Tags\")");
  T(f.ring.st.completed == (uint64_t)jobs + 1, "completed counts every job and the probe");
  T(f.ring.inflight == 0, "nothing left in flight");
  T(wiped(&f), "every bounce buffer wiped after its job (design 1765, \"Wiping\")");
  ss_fake_free(&f);
}

static void t_full(void) {
  static uint8_t in[8][64], out[8][64];
  struct ss_job j[8];
  struct ss_cpl c[8];
  struct ss_fake f;
  if (ss_fake_init(&f, 0, 2, SEC)) {
    T(0, "the fake starts");
    return;
  }
  for (unsigned i = 0; i < 8; i++) {
    fill(in[i], 64);
    j[i] = job(i, in[i], 64, out[i], 64);
  }
  T(ss_fake_submit(&f, j, 5) == 4, "a ring of 4 takes 4 (design 1765, \"Flow control\")");
  T(ss_fake_submit(&f, j + 4, 1) == 0, "nothing more until something is reaped");
  T(ss_fake_reap(&f, c, 8) == 4, "the 4 complete");
  T(ss_fake_submit(&f, j + 4, 1) == 1, "room again after reaping");
  T(ss_fake_reap(&f, c, 8) == 1, "and it completes");
  ss_fake_free(&f);
}

/* The per-file cap (PR #72 review): finished but unreaped jobs count, so a submitter that never
   reaps stops at one ring's worth instead of growing memory */
static void t_cap(void) {
  static uint8_t in[8][64], out[8][64];
  struct ss_job j[8];
  struct ss_cpl c[8];
  struct ss_fake f;
  if (ss_fake_init(&f, 0, 2, SEC)) {
    T(0, "the fake starts");
    return;
  }
  for (unsigned i = 0; i < 8; i++) {
    fill(in[i], 64);
    j[i] = job(i, in[i], 64, out[i], 64);
  }
  T(ss_fake_submit(&f, j, 4) == 4, "a ring of 4 takes 4");
  T(ss_fake_reap(&f, c, 0) == 0 && f.ring.inflight == 0 && f.qt - f.qh == 4,
    "all 4 finish and wait, unreaped; their ring slots are free");
  T(ss_fake_submit(&f, j + 4, 4) == 0, "the file is at its cap: nothing goes in though the ring has room");
  T(ss_fake_reap(&f, c, 3) == 3, "reap 3");
  T(ss_fake_submit(&f, j + 4, 4) == 3, "3 go in: inflight 3 + 1 unreaped = the cap");
  T(ss_fake_submit(&f, j + 7, 1) == 0, "and no more");
  T(ss_fake_reap(&f, c, 8) == 4, "the rest come back");
  ss_fake_free(&f);
}

static void t_lengths(void) {
  static uint8_t in[SS_MAX_JOB_BYTES + 8], out[64];
  static const uint32_t badlen[] = {0, 4, 12, SS_MAX_JOB_BYTES + 8};
  struct ss_fake f;
  struct ss_job j;
  if (ss_fake_init(&f, 0, 3, SEC)) {
    T(0, "the fake starts");
    return;
  }
  for (unsigned i = 0; i < 4; i++) {
    j = job(1, in, badlen[i], out, sizeof out);
    T(ss_fake_submit(&f, &j, 1) == -EINVAL, "a bad length is refused");
  }
  T(ss_ring_reserve(&f.ring) != NULL, "the core reserves");
  T(ss_ring_commit(&f.ring, &f, NULL, 12) == -EINVAL, "the core refuses a length not a multiple of 8");
  T(f.ring.inflight == 0, "nothing was posted");
  ss_fake_free(&f);
}

static void t_truncate(void) {
  static uint8_t in[64], out[16];
  struct ss_fake f;
  struct ss_cpl c;
  if (ss_fake_init(&f, 0, 3, SEC)) {
    T(0, "the fake starts");
    return;
  }
  fill(in, sizeof in);
  T(one(&f, in, 64, out, 16, &c) == 0 && c.err == EMSGSIZE && c.len == 64, "a long response is EMSGSIZE");
  T(memcmp(out, in, 16) == 0, "and its first out_len bytes arrive");
  ss_fake_free(&f);
}

static void t_engine(void) {
  static uint8_t req[72], rsp[SS_MAX_JOB_BYTES], ek[1184], dk[2400];
  struct ss_fake f;
  struct ss_cpl c;
  if (ss_fake_init(&f, 1, 8, SEC)) {
    T(0, "the fake starts");
    return;
  }
  put64(req, SSMLKEM_REQ_MAGIC | (uint64_t)SSMLKEM_VERSION << 16 | (uint64_t)SSMLKEM_OP_KEYGEN << 24 |
                 (uint64_t)0xCAFEF00Du << 32);
  fill(req + 8, 64);
  T(one(&f, req, sizeof req, rsp, sizeof rsp, &c) == 0 && c.err == 0, "a keygen job completes");
  T(c.len == SSMLKEM_RSP_WORDS_KEYGEN * 8u, "with the keygen response length");
  T(rsp[0] == 0x53 && rsp[1] == 0x52, "magic SR (the engine, not an echo)");
  T(rsp[4] == 0x0D && rsp[5] == 0xF0 && rsp[6] == 0xFE && rsp[7] == 0xCA, "the request's tag restored");
  ss_mlkem768_keygen_internal(ek, dk, req + 8, req + 40);
  T(memcmp(rsp + 16, ek, 1184) == 0 && memcmp(rsp + 16 + 1184, dk, 2400) == 0, "ek and dk equal the golden model");
  ss_fake_free(&f);
}

static void t_timeout(void) {
  static uint8_t in[3][64], out[3][64];
  struct ss_job j[3];
  struct ss_cpl c[3];
  struct ss_fake f;
  int n;
  if (ss_fake_init(&f, 0, 3, 50000000ull)) { /* 50 ms */
    T(0, "the fake starts");
    return;
  }
  for (unsigned i = 0; i < 3; i++) j[i] = job(i, in[i], 64, out[i], 64);
  f.card.stall = 1;
  T(ss_fake_submit(&f, j, 3) == 3, "3 jobs go in");
  T(ss_fake_reap(&f, c, 3) == 0, "nothing before the deadline");
  sleep_ms(70);
  n = ss_fake_reap(&f, c, 3);
  T(n == 3 && c[0].err == ETIMEDOUT && c[1].err == ETIMEDOUT && c[2].err == ETIMEDOUT,
    "past the deadline every job fails ETIMEDOUT (design 1765, \"Timeouts\")");
  T(f.ring.st.timeouts == 3 && f.ring.st.resets == 1 && !f.ring.dead, "one reset, and the card is back");
  f.card.stall = 0;
  fill(in[0], 64);
  T(one(&f, in[0], 64, out[0], 64, c) == 0 && c[0].err == 0 && memcmp(out[0], in[0], 64) == 0,
    "the next job after the reset is good");
  T(wiped(&f), "the reset wiped every buffer");
  ss_fake_free(&f);
}

/* Plan 6.C's recovery hook: with the hold on, the card gets no C2H buffer back, so once its four are
   used the next jobs pass their deadline and the ring recovers as from a wedged card; the reset
   clears the hold and the next job is good. */
static void t_hold(void) {
  static uint8_t in[8][64], out[8][64];
  struct ss_job j[8];
  struct ss_cpl c[8];
  struct ss_fake f;
  int n, got = 0;
  if (ss_fake_init(&f, 0, 2, 50000000ull)) { /* 4 slots, 50 ms */
    T(0, "the fake starts");
    return;
  }
  for (unsigned i = 0; i < 8; i++) {
    fill(in[i], 64);
    j[i] = job(i, in[i], 64, out[i], 64);
  }
  ss_ring_dbg_hold(&f.ring);
  T(f.ring.hold == 1, "the hold is on");
  T(ss_fake_submit(&f, j, 4) == 4, "a ring's worth of jobs goes in");
  while (got < 4 && (n = ss_fake_reap(&f, c + got, 4 - (unsigned)got)) > 0) got += n;
  T(got == 4 && c[0].err == 0 && c[3].err == 0 && memcmp(out[3], in[3], 64) == 0,
    "they come back: the card had its four C2H buffers");
  T(ss_fake_submit(&f, j + 4, 4) == 4, "four more go in");
  T(ss_fake_reap(&f, c, 4) == 0, "nothing comes back: no C2H buffer was given back to the card");
  sleep_ms(70);
  n = ss_fake_reap(&f, c, 4);
  T(n == 4 && c[0].err == ETIMEDOUT && c[3].err == ETIMEDOUT, "past the deadline they fail ETIMEDOUT");
  T(f.ring.st.resets == 1 && f.ring.hold == 0 && !f.ring.dead, "one reset, and it cleared the hold");
  fill(in[0], 64);
  T(one(&f, in[0], 64, out[0], 64, c) == 0 && c[0].err == 0 && memcmp(out[0], in[0], 64) == 0,
    "the next job after the reset is good");
  ss_fake_free(&f);
}

/* Plan 6.D: a reset with jobs in flight. The jobs fail EIO, and an answer from before the reset that
   turns up in the slot a later job uses is refused: the tag's generation tells them apart. */
/* A mask written through the last driver must not outlive it: no soft reset clears ENG_EN (PR review, ss 7.D) */
static void t_eng_start(void) {
  static struct ss_fake f;
  T(ss_fake_setup(&f, 1, 2) == 0, "eng start: a card");
  f.card.eng_en = 1; /* the last driver's */
  T(ss_fake_start(&f, 2, SEC) == 0 && f.card.eng_en == 0xff, "eng start: a new driver switches every engine on");
  ss_fake_free(&f);
  T(ss_fake_setup(&f, 0, 2) == 0, "eng start: a card without engines");
  f.card.eng_count = 0;
  f.card.eng_en = 1;
  T(ss_fake_start(&f, 2, SEC) == 0 && f.card.eng_en == 1, "eng start: no write to an image without engines");
  ss_fake_free(&f);
}

/* The engines' registers (ss 7.D) */
static void t_dbg_eng(void) {
  struct ss_fake f;
  u64 v[SS_RING_ENG_WORDS];
  T(ss_fake_init(&f, 0, 2, SEC) == 0, "eng: init");
  f.card.eng_count = 0;
  T(ss_ring_dbg_eng(&f.ring, 1, 2, v) == -EOPNOTSUPP && f.card.eng_en == 0xff && f.card.eng_rst == 0,
    "eng: an image without engines refuses it, and nothing is written");
  f.card.eng_count = 4;
  T(ss_ring_dbg_eng(&f.ring, -1, 0, v) == 0 && v[0] == 4 && v[1] == 0xf && f.card.eng_en == 0xff && f.card.eng_rst == 0,
    "eng: reading writes nothing");
  T(ss_ring_dbg_eng(&f.ring, 0, 0, v) == 0 && v[1] == 0 && f.card.eng_en == 0, "eng: a mask of 0 is written");
  T(ss_ring_dbg_eng(&f.ring, 5, 0, v) == 0 && v[1] == 5 && f.card.eng_rst == 0, "eng: the mask alone");
  T(ss_ring_dbg_eng(&f.ring, -1, 4, v) == 0 && v[1] == 5 && f.card.eng_rst == 4, "eng: a reset alone");
  T(ss_ring_dbg_reset(&f.ring) == 0 && f.card.eng_en == 5, "eng: a recovery keeps the mask");
  f.card.ones = 1;
  T(ss_ring_dbg_eng(&f.ring, 1, 0, v) == -ENODEV && f.ring.dead, "eng: all ones: the ring is dead");
  ss_fake_free(&f);
}

static void t_dbg_reset(void) {
  static uint8_t in[3][64], out[3][64], old[64];
  struct ss_job j[3];
  struct ss_cpl c[3];
  struct ss_fake f;
  uint32_t st = (uint32_t)(SSDMA_ST_DONE | SSDMA_ST_EOP) | 64u;
  int n;
  if (ss_fake_init(&f, 0, 3, SEC)) {
    T(0, "the fake starts");
    return;
  }
  for (unsigned i = 0; i < 3; i++) {
    fill(in[i], 64);
    j[i] = job(i, in[i], 64, out[i], 64);
  }
  f.card.stall = 1;
  T(ss_ring_dbg_reset(&f.ring) == 0 && f.ring.h_tail == 0, "a reset with nothing in flight: the rings are at slot 0");
  T(ss_fake_submit(&f, j, 2) == 2, "2 jobs go in");
  memcpy(old, f.buf[0][0], 64); /* slot 0's packet as posted: a loopback card's answer to it */
  T(ss_ring_dbg_reset(&f.ring) == 0, "the reset succeeds");
  n = ss_fake_reap(&f, c, 3);
  T(n == 2 && c[0].err == EIO && c[1].err == EIO, "both jobs in flight fail EIO");
  T(f.ring.st.resets == 2 && f.ring.st.ring_errors == 2 && f.ring.st.timeouts == 0 && f.ring.inflight == 0,
    "counted as ring errors, nothing left in flight");
  T(wiped(&f), "the reset wiped every buffer");
  T(ss_fake_submit(&f, j + 2, 1) == 1, "the next job takes slot 0 again");
  memcpy(f.buf[1][0], old, 64); /* the stale answer lands in the first C2H buffer */
  memcpy(f.mem.desc[1] + 16, &st, 4); /* its status word: DONE, EOP, 64 bytes */
  memset(out[2], 0, 64);
  n = ss_fake_reap(&f, c, 3);
  T(n == 1 && c[0].user_tag == 2 && c[0].err == EIO, "the stale answer is refused: the later job fails, not lies");
  T(memcmp(out[2], (uint8_t[64]){0}, 64) == 0, "and none of its bytes reach the later job");
  T(f.ring.st.resets == 3 && f.ring.st.ring_errors == 3, "it counts as one more ring error");
  T(f.ring.st.mid_answer == 0, "no reset so far cut an answer short");
  T(ss_fake_submit(&f, j, 2) == 2, "2 more jobs");
  memcpy(f.buf[1][0], in[0], 64); /* the first answer is complete, not yet reaped */
  memcpy(f.mem.desc[1] + 16, &st, 4);
  T(ss_ring_dbg_reset(&f.ring) == 0 && f.ring.st.mid_answer == 0, "a finished answer isn't one cut short");
  (void)ss_fake_reap(&f, c, 3);
  T(ss_fake_submit(&f, j, 2) == 2, "2 more jobs");
  memcpy(f.buf[1][0], in[0], 64);
  memcpy(f.mem.desc[1] + 16, &st, 4);
  memcpy(f.buf[1][1], in[1], 32); /* the second is half written, with no status */
  T(ss_ring_dbg_reset(&f.ring) == 0 && f.ring.st.mid_answer == 1, "a half-written answer is counted");
  T(wiped(&f), "and wiped");
  (void)ss_fake_reap(&f, c, 3);
  f.card.stall = 0;
  T(one(&f, in[1], 64, out[1], 64, c) == 0 && c[0].err == 0 && memcmp(out[1], in[1], 64) == 0,
    "the next job is good");
  ss_ring_shutdown(&f.ring, -ENODEV);
  T(ss_ring_dbg_reset(&f.ring) == -ENODEV, "a dead ring refuses it");
  ss_fake_free(&f);
}

static void t_ring_errors(void) {
  static uint8_t in[64], out[64];
  struct ss_fake f;
  struct ss_cpl c;
  if (ss_fake_init(&f, 0, 3, SEC)) {
    T(0, "the fake starts");
    return;
  }
  fill(in, 64);
  f.card.tagflip = 1;
  T(one(&f, in, 64, out, 64, &c) == 0 && c.err == EIO, "a completion with a foreign tag is a ring error: EIO");
  T(f.ring.st.ring_errors == 1 && f.ring.st.resets == 1, "counted, and the card reset");
  T(one(&f, in, 64, out, 64, &c) == 0 && c.err == 0, "the next job is good");
  f.card.halt = 1;
  T(one(&f, in, 64, out, 64, &c) == 0 && c.err == EIO, "an H2C halt (DMA error) is a ring error: EIO");
  T(f.ring.st.ring_errors == 2 && f.ring.st.resets == 2, "counted, and the card reset");
  T(one(&f, in, 64, out, 64, &c) == 0 && c.err == 0 && memcmp(out, in, 64) == 0, "the next job is good");
  ss_fake_free(&f);
}

static void t_shutdown(void) {
  static uint8_t in[2][64], out[2][64];
  struct ss_job j[2] = {job(1, in[0], 64, out[0], 64), job(2, in[1], 64, out[1], 64)};
  struct ss_cpl c[2];
  struct ss_fake f;
  if (ss_fake_init(&f, 0, 3, SEC)) {
    T(0, "the fake starts");
    return;
  }
  f.card.stall = 1;
  T(ss_fake_submit(&f, j, 2) == 2, "2 jobs go in");
  T(ss_ring_shutdown(&f.ring, -ENODEV) == 0, "shutdown says the reset finished");
  T(ss_fake_reap(&f, c, 2) == 2 && c[0].err == ENODEV && c[1].err == ENODEV, "shutdown fails them ENODEV");
  T(ss_ring_reserve(&f.ring) == NULL && ss_ring_reap(&f.ring) == -ENODEV, "a dead ring takes nothing");
  T(ss_fake_submit(&f, j, 1) == -ENODEV && ss_fake_reap(&f, c, 1) == -ENODEV, "SUBMIT and REAP say ENODEV");
  T(wiped(&f), "shutdown wiped every buffer");
  T(f.dma_offs == 1, "and ended the card's DMA");
  ss_fake_free(&f);
}

/* Plan 6.D Task 20: a card whose soft reset never finishes. It can write until its DMA is off, so that
   has to come before the wipe: here its last answer lands just before. */
static void t_stuck(void) {
  static uint8_t in[2][64], out[2][64];
  struct ss_job j[2] = {job(1, in[0], 64, out[0], 64), job(2, in[1], 64, out[1], 64)};
  struct ss_cpl c[4];
  struct ss_fake f;
  if (ss_fake_init(&f, 0, 3, SEC)) {
    T(0, "the fake starts");
    return;
  }
  fill(in[0], 64);
  fill(in[1], 64);
  f.card.stall = 1;
  T(ss_fake_submit(&f, j, 2) == 2, "stuck: 2 jobs go in");
  f.card.stuck = 1;
  f.late = 1;
  T(ss_ring_dbg_reset(&f.ring) == -ETIMEDOUT && f.ring.dead, "stuck: the reset times out, the ring is dead");
  T(ss_ring_shutdown(&f.ring, -ENODEV) == -ETIMEDOUT, /* as the driver does at once (ss_mark_dead) */
    "stuck: shutdown says the reset never finished");
  T(f.dma_offs == 1, "stuck: the card's DMA was ended, once");
  T(wiped(&f), "stuck: every buffer is zero, the card's last write included");
  T(ss_fake_reap(&f, c, 4) == 2 && c[0].err == EIO && c[1].err == EIO && c[0].user_tag != c[1].user_tag,
    "stuck: each job came back once, with an error");
  T(ss_fake_reap(&f, c, 4) == -ENODEV, "stuck: and nothing after that");
  ss_fake_free(&f);
}

/* Plan 6.D Task 20: the next load. The card is still stuck from an earlier load and holds a write to
   memory that load has freed. It must not get to send it: the reset never finishes, so its DMA must
   never be turned on. */
static void t_stuck_load(void) {
  static uint8_t old[64];
  struct ss_fake f;
  if (ss_fake_init(&f, 0, 3, SEC)) {
    T(0, "the fake starts");
    return;
  }
  T(f.dma_ons == 1 && f.on_quiet, "load: DMA goes on once, after the reset and before the channels");
  ss_fake_free(&f);
  memset(old, 0, sizeof old);
  if (ss_fake_setup(&f, 0, 3)) {
    T(0, "the fake sets up");
    return;
  }
  f.card.stuck = 1;
  f.held = old;
  T(ss_fake_start(&f, 3, SEC) == -ETIMEDOUT && f.ring.dead, "stuck load: the reset times out, the load fails");
  T(f.dma_ons == 0, "stuck load: the card's DMA was never turned on");
  T(memcmp(old, (uint8_t[64]){0}, 64) == 0, "stuck load: the earlier load's memory is untouched");
  ss_fake_free(&f);
}

/* Plan 6.D Task 20, rev-6d's finding 1: a card that fails its reset at unload must say so, or nobody
   knows to reprogram it. And a CTRL that reads all ones, in the reset at load, in a recovery and at
   unload. */
static void t_unload_fails(void) {
  static uint8_t in[64], out[64];
  struct ss_job j = job(1, in, 64, out, 64);
  struct ss_cpl c;
  struct ss_fake f;
  for (int ones = 0; ones < 2; ones++) {
    int want = ones ? -ENODEV : -ETIMEDOUT;
    if (ss_fake_init(&f, 0, 3, SEC)) {
      T(0, "the fake starts");
      return;
    }
    f.card.stall = 1;
    T(ss_fake_submit(&f, &j, 1) == 1, "unload: a job goes in");
    if (ones) f.card.ones = 1;
    else f.card.stuck = 1;
    f.late = 1;
    T(ss_ring_shutdown(&f.ring, -ENODEV) == want, ones ? "unload: all ones is reported" : "unload: a timeout is reported");
    T(f.dma_offs == 1 && wiped(&f), "unload: its DMA ended, then every buffer was wiped");
    T(ss_fake_reap(&f, &c, 1) == 1 && c.err == ENODEV, "unload: the job failed ENODEV");
    ss_fake_free(&f);
  }
  if (ss_fake_init(&f, 0, 3, SEC)) {
    T(0, "the fake starts");
    return;
  }
  f.card.ones = 1;
  T(ss_ring_dbg_reset(&f.ring) == -ENODEV && f.ring.dead, "all ones in a recovery: the ring is dead");
  T(ss_ring_shutdown(&f.ring, -ENODEV) == -ENODEV, "all ones in a recovery: shutdown still says so");
  ss_fake_free(&f);
  if (ss_fake_init(&f, 0, 3, SEC)) {
    T(0, "the fake starts");
    return;
  }
  f.card.ones = 1;
  T(ss_ring_irq(&f.ring) == -ENODEV && f.ring.dead, "all ones in the interrupt handler: the ring is dead");
  T(ss_ring_shutdown(&f.ring, -ENODEV) == -ENODEV, "all ones in the interrupt handler: shutdown says so");
  ss_fake_free(&f);
  if (ss_fake_setup(&f, 0, 3)) {
    T(0, "the fake sets up");
    return;
  }
  f.card.ones = 1;
  T(ss_fake_start(&f, 3, SEC) == -ENODEV && f.ring.dead && f.dma_ons == 0,
    "all ones at load: the load fails, DMA was never on");
  ss_fake_free(&f);
}

/* Plan 6.D Task 20: a reset that finishes while PF_PCIE still holds an answer. Given time to send it,
   it lands before the wipe (a recovery) and before the DMA ends (an unload). */
static void t_straggler(void) {
  struct ss_cpl c;
  struct ss_fake f;
  if (ss_fake_init(&f, 0, 3, SEC)) {
    T(0, "the fake starts");
    return;
  }
  f.straggler = 1;
  T(ss_ring_dbg_reset(&f.ring) == 0, "straggler: the recovery works");
  T(wiped(&f), "straggler: the late answer was wiped");
  T(ss_fake_reap(&f, &c, 1) == 0 && f.ring.st.ring_errors == 1 && f.ring.st.resets == 1,
    "straggler: its late status caused no second ring error");
  f.straggler = 1;
  T(ss_ring_shutdown(&f.ring, -ENODEV) == 0, "straggler: the shutdown works");
  T(f.straggler == 0 && wiped(&f), "straggler: nothing left inside when the DMA ended, and it was wiped");
  ss_fake_free(&f);
}

/* Plan 7.C: a job posted from a spare buffer. The spare and the slot's buffer change places, nothing is
   copied, the room is told right, and a refused post changes nothing the caller can't wipe. */
static void t_post(void) {
  static uint8_t out[4][64];
  struct ss_fake f;
  struct ss_cpl c[4];
  uint8_t *b, *slot;
  uint64_t bus, slot_bus;
  if (ss_fake_init(&f, 0, 2, SEC)) {
    T(0, "the fake starts");
    return;
  }
  T(ss_ring_room(&f.ring, 32) == 4 && ss_ring_room(&f.ring, 3) == 3, "post: room for 4, and never more than asked");
  f.card.stall = 1;
  b = f.spare[0];
  bus = f.spare_bus[0];
  slot = f.buf[0][f.ring.h_tail & 3];
  slot_bus = f.bus[0][f.ring.h_tail & 3];
  T(slot != b, "post: two buffers");
  struct ss_job j[4];
  uint8_t in[4][64];
  for (unsigned i = 0; i < 4; i++) {
    fill(in[i], 64);
    j[i] = job(i, in[i], 64, out[i], 64);
  }
  T(ss_fake_submit(&f, j, 1) == 1, "post: one job goes in");
  T(f.buf[0][(f.ring.h_tail - 1) & 3] == b && f.bus[0][(f.ring.h_tail - 1) & 3] == bus,
    "post: the slot now has the spare, address and bus address");
  T(f.spare[0] == slot && f.spare_bus[0] == slot_bus, "post: and the slot's buffer is the spare");
  T(memcmp(b + 8, in[0] + 8, 56) == 0, "post: with the request in it");
  T(ss_ring_room(&f.ring, 32) == 3, "post: room for 3 more");
  T(ss_fake_submit(&f, j + 1, 3) == 3 && ss_ring_room(&f.ring, 32) == 0, "post: then none");
  b = f.spare[0];
  T(ss_ring_post(&f.ring, &f, NULL, 64, &f.spare[0], &f.spare_bus[0]) == -EBUSY && f.spare[0] == b,
    "post: a full ring refuses and the spare stays the caller's");
  f.card.stall = 0;
  ss_ring_doorbell(&f.ring);
  T(ss_fake_reap(&f, c, 4) == 4 && c[0].err == 0 && c[3].err == 0 && memcmp(out[3], in[3], 64) == 0,
    "post: all four come back");
  T(wiped(&f), "post: every buffer and spare is wiped");
  T(ss_ring_post(&f.ring, &f, NULL, 12, &f.spare[0], &f.spare_bus[0]) == -EINVAL && ss_ring_room(&f.ring, 32) == 4,
    "post: a bad length is refused and posts nothing");
  ss_ring_shutdown(&f.ring, -ENODEV);
  T(ss_ring_room(&f.ring, 32) == 0 &&
        ss_ring_post(&f.ring, &f, NULL, 64, &f.spare[0], &f.spare_bus[0]) == -ENODEV,
    "post: a dead ring has no room");
  ss_fake_free(&f);
}

/* An answer can reach host memory before its own request's status (the two channels don't wait for each
   other). Until that status is seen the request stays in its buffer, so the ring isn't idle and the
   driver's thread must not rest (ss 7.C, the driver's review). */
static void t_idle(void) {
  static uint8_t in[256], out[256];
  struct ss_fake f;
  struct ss_cpl c;
  struct ss_job j;
  uint8_t *req, *st;
  uint32_t keep, sl, zero = 0;
  if (ss_fake_init(&f, 0, 2, SEC)) {
    T(0, "the fake starts");
    return;
  }
  T(ss_ring_idle(&f.ring), "idle: a new ring is");
  fill(in, sizeof in);
  j = job(1, in, sizeof in, out, sizeof out);
  T(ss_fake_submit(&f, &j, 1) == 1 && !ss_ring_idle(&f.ring), "idle: not with a job on the card");
  sl = (f.ring.h_tail - 1) & 3; /* the job's slot: the image probe has used the first one */
  req = f.buf[0][sl];
  st = (uint8_t *)f.mem.desc[0] + sl * 32 + 16; /* the slot's status word: not there yet */
  memcpy(&keep, st, 4);
  memcpy(st, &zero, 4);
  T(ss_fake_reap(&f, &c, 1) == 1 && c.err == 0 && f.ring.inflight == 0, "idle: the answer comes first");
  T(memcmp(req + 8, in + 8, sizeof in - 8) == 0, "idle: the request is still in its buffer");
  T(!ss_ring_idle(&f.ring), "idle: not while a request waits for its status");
  memcpy(st, &keep, 4);
  T(ss_fake_reap(&f, &c, 1) == 0 && wiped(&f), "idle: its status comes, and the buffer is wiped");
  T(ss_ring_idle(&f.ring), "idle: now it is");
  ss_fake_free(&f);
}

/* Plan 7.C: buffers are wiped by the length used, so jobs that shrink must leave nothing of the longer
   ones before them, at every length and with answers of another length than the request. */
static void t_partial_wipe(int engine) {
  static uint8_t in[SS_MAX_JOB_BYTES], out[SS_MAX_JOB_BYTES];
  struct ss_fake f;
  struct ss_cpl c;
  unsigned bad = 0;
  if (ss_fake_init(&f, engine, 1, SEC)) {
    T(0, "the fake starts");
    return;
  }
  for (uint32_t len = SS_MAX_JOB_BYTES; len >= 8; len -= engine ? 1024 : 8) {
    fill(in, len);
    if (engine) in[0] ^= 1; /* not the magic: a short error answer to a long request */
    if (one(&f, in, len, out, sizeof out, &c) || c.err || !wiped(&f)) bad++;
    if (len <= 1024 && engine) break;
  }
  T(bad == 0, engine ? "partial wipes: long requests, short answers" : "partial wipes: every length, falling");
  ss_fake_free(&f);
}

/* plan 6.B Task 13: IRQ_EN, the handler (plan 7.C: clear, read, reap; one register read) and the
   halt rule, then the hold-off, on the v4 fake. f.card.msi counts the MSIs the card would send. */
static void t_irq(void) {
  static uint8_t in[3][64], out[3][64];
  struct ss_job j[3] = {job(1, in[0], 64, out[0], 64), job(2, in[1], 64, out[1], 64), job(3, in[2], 64, out[2], 64)};
  struct ss_cpl c[3];
  struct ss_fake f;
  uint64_t msi, rds;
  if (ss_fake_init(&f, 0, 3, SEC)) {
    T(0, "the fake starts");
    return;
  }
  for (int k = 0; k < 3; k++) fill(in[k], 64);
  T(f.ring.version == 4, "irq: the fake is a v4 card");
  T(ss_ring_irq_enable(&f.ring, SSDMA_IRQ_C2H | SSDMA_IRQ_HALT) == 0, "irq: enabled");
  T(f.card.irq_en == 3 && f.card.irq_pend == 0, "irq: IRQ_EN written; what the image probe left in IRQ_PEND cleared");
  msi = f.card.msi;
  T(ss_fake_submit(&f, j, 3) == 3 && f.card.msi == msi + 1 && f.card.irq_pend == SSDMA_IRQ_C2H,
    "irq: three jobs, one MSI, IRQ_PEND[0]");
  rds = f.card.rds;
  T(ss_ring_irq(&f.ring) == 3, "irq: the handler delivers all three");
  T(f.card.rds == rds + 1, "irq: with one register read (plan 7.C)");
  T(f.card.irq_pend == 0, "irq: and clears IRQ_PEND");
  T(ss_fake_reap(&f, c, 3) == 3 && c[0].err == 0 && c[2].err == 0, "irq: REAP returns them");
  T(ss_fake_submit(&f, j, 1) == 1 && f.card.msi == msi + 2, "irq: the next job makes a fresh MSI");
  T(ss_ring_irq(&f.ring) == 1 && ss_fake_reap(&f, c, 1) == 1, "irq: and is delivered");
  T(ss_ring_irq(&f.ring) == 0, "irq: a spurious MSI delivers nothing and does no harm");
  /* An H2C halt with an ERR status in its slot: the first reap recovers, and IRQ_EN comes back. */
  f.card.halt = 1;
  T(ss_fake_submit(&f, j, 1) == 1 && f.card.msi == msi + 3 && f.card.irq_pend == SSDMA_IRQ_HALT,
    "irq: an H2C halt sets IRQ_PEND[1] and sends an MSI");
  T(ss_ring_irq(&f.ring) == 0 && f.ring.st.resets == 1, "irq: the handler recovers once");
  T(f.card.irq_en == 3 && f.card.irq_pend == 0, "irq: the recovery's soft reset is followed by IRQ_EN again");
  T(ss_fake_reap(&f, c, 1) == 1 && c[0].err == EIO, "irq: the halted job fails EIO");
  /* A halt with no slot status to find (a descriptor fetch error): IRQ_PEND[1] alone recovers. */
  f.card.irq_pend = SSDMA_IRQ_HALT;
  T(ss_ring_irq(&f.ring) == 0 && f.ring.st.resets == 2, "irq: IRQ_PEND[1] with nothing in the rings recovers");
  T(ss_fake_submit(&f, j, 1) == 1 && ss_ring_irq(&f.ring) == 1 && ss_fake_reap(&f, c, 1) == 1 && c[0].err == 0 &&
        memcmp(out[0], in[0], 64) == 0,
    "irq: the next job is good");
  T(ss_ring_irq_hold(&f.ring, 20) == 0 && f.card.irq_hold == 20, "irq: the hold-off is written");
  T(ss_ring_irq_hold(&f.ring, 1024) == -EINVAL && f.card.irq_hold == 20, "irq: more than 1023 us is refused");
  T(ss_ring_dbg_reset(&f.ring) == 0 && f.card.irq_hold == 20 && f.card.irq_en == 3,
    "irq: a recovery writes the hold-off again");
  T(ss_ring_irq_hold(&f.ring, 0) == 0 && f.card.irq_hold == 0, "irq: and 0 turns it off");
  f.ring.version = 3;
  T(ss_ring_irq_hold(&f.ring, 20) == -EOPNOTSUPP && f.card.irq_hold == 0, "irq: a v3 card has no hold-off");
  f.ring.version = 2;
  T(ss_ring_irq_enable(&f.ring, SSDMA_IRQ_C2H) == -EOPNOTSUPP, "irq: a v2 card has no interrupt");
  f.ring.version = 3;
  T(ss_ring_irq_enable(&f.ring, 0) == 0 && f.card.irq_en == 0, "irq: mask 0 turns it off");
  ss_fake_free(&f);
}

int main(void) {
  t_id();
  t_id_check();
  t_probe();
  t_loop(1, 70000, 64); /* 70,000 jobs through 2 slots: the 16-bit indices wrap */
  t_loop(3, 5000, 512);
  t_loop(8, 20000, 512);
  t_loop(12, 9000, 512);
  t_full();
  t_cap();
  t_lengths();
  t_truncate();
  t_engine();
  t_timeout();
  t_hold();
  t_dbg_reset();
  t_eng_start();
  t_dbg_eng();
  t_ring_errors();
  t_shutdown();
  t_stuck();
  t_stuck_load();
  t_unload_fails();
  t_straggler();
  t_post();
  t_idle();
  t_partial_wipe(0);
  t_partial_wipe(1);
  t_irq();
  printf("RING_RESULT checks=%u errors=%u\n", checks, fails);
  return fails || checks == 0;
}
