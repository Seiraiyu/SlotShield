/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss-lib-test <vectors dir> <chains> <seed>: libslotshield on the fake card (plan 6.A Task 18). On
   the fake engine (ss 5's program in C behind the ring core): INFO, every NIST ML-KEM-768 case,
   random chains against the golden model, a batch, raw framing errors and truncation. Then a
   loopback card (-EPROTO, echo) and a dead card (-ENODEV). Prints CHECK FAILED lines and
   LIB_RESULT cases=<n> checks=<m> errors=<e>; exits 1 on any failure. */
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "slotshield.h"
#include "ss_checks.h"
#include "ss_traffic.h"
#include "ss_fake.h"
#include "ss_mlkem_prog_exec.h"
#include "ssmlkem_job.h"

#define SEC 1000000000ull

static struct ss_tally t;
#define T(ok, what) ss_tally_check(&t, (ok), (what), 0)

static void put64(uint8_t *b, uint64_t v) {
  for (unsigned j = 0; j < 8; j++) b[j] = (uint8_t)(v >> (8 * j));
}

static void t_info(ss_ctx *c) {
  struct ss_info i;
  T(ss_info(c, &i) == 0 && i.uapi_version == SS_UAPI_VERSION && i.regs_version == 4 &&
        i.image == SS_IMAGE_ENGINE && i.mode == SS_MODE_POLL && i.ring_slots == 256 &&
        i.max_job_bytes == SS_MAX_JOB_BYTES && i.flags == 0,
    "INFO describes the fake engine card");
}

static void t_raw(ss_ctx *c) {
  static uint8_t req[72], rsp[SS_MAX_JOB_BYTES];
  struct ss_job j = {42, (uintptr_t)req, (uintptr_t)rsp, sizeof req, sizeof rsp};
  struct ss_cpl k;
  put64(req, 0x1234u | (uint64_t)SSMLKEM_VERSION << 16 | (uint64_t)SSMLKEM_OP_KEYGEN << 24 | (uint64_t)9 << 32);
  T(ss_submit(c, &j, 1) == 1 && ss_reap(c, &k, 1, 1, SEC) == 1, "a raw job goes and comes back");
  T(k.user_tag == 42 && k.err == 0 && k.len == 16, "a bad magic gets one 16-byte completion");
  T(rsp[0] == 0x53 && rsp[1] == 0x52 && rsp[4] == 9 && rsp[8] == SSMLKEM_ST_BAD_HEADER,
    "SR, the tag echoed, status BAD_HEADER (design 1738, \"Job format\")");
  put64(req, SSMLKEM_REQ_MAGIC | (uint64_t)SSMLKEM_VERSION << 16 | (uint64_t)SSMLKEM_OP_KEYGEN << 24 | (uint64_t)5 << 32);
  j.out_len = 16;
  T(ss_submit(c, &j, 1) == 1 && ss_reap(c, &k, 1, 1, SEC) == 1 && k.err == EMSGSIZE &&
        k.len == SSMLKEM_RSP_WORDS_KEYGEN * 8u,
    "a response longer than out_len is EMSGSIZE, with its full length");
  T(ss_reap(c, &k, 1, 0, 0) == 0, "nothing left over");
  T(ss_submit(c, &j, 0) == -EINVAL && ss_reap(c, &k, 0, 0, 0) == -EINVAL, "empty batches are refused");
}

static void t_loopback(void) {
  static uint8_t d[32], z[32], ek[SS_EK_BYTES], dk[SS_DK_BYTES], in[64], out[64];
  struct ss_job j = {1, (uintptr_t)in, (uintptr_t)out, sizeof in, sizeof out};
  struct ss_cpl k;
  ss_ctx *c = ss_fake_open(0, 4, NULL);
  T(c != NULL, "a loopback context opens");
  if (!c) return;
  T(ss_mlkem768_keygen(c, d, z, ek, dk) == -EPROTO, "keygen on a loopback card is -EPROTO, not key material");
  memset(in, 0xA5, sizeof in);
  T(ss_submit(c, &j, 1) == 1 && ss_reap(c, &k, 1, 1, SEC) == 1 && k.err == 0 && memcmp(in, out, 64) == 0,
    "a raw packet echoes");
  ss_close(c);
}

static void t_dead(void) {
  static uint8_t d[32], z[32], ek[SS_EK_BYTES], dk[SS_DK_BYTES];
  struct ss_fake *f = NULL;
  struct ss_info i;
  ss_ctx *c = ss_fake_open(1, 4, &f);
  T(c != NULL, "an engine context opens");
  if (!c) return;
  ss_ring_shutdown(&f->ring, -ENODEV);
  T(ss_mlkem768_keygen(c, d, z, ek, dk) == -ENODEV, "a dead card is -ENODEV");
  T(ss_mlkem768_keygen(c, d, z, ek, dk) == -EIO, "and the context refuses further work");
  {
    struct ss_job j = {1, (uintptr_t)d, (uintptr_t)ek, 32, 64};
    struct ss_cpl k;
    T(ss_submit(c, &j, 1) == -EIO && ss_reap(c, &k, 1, 0, 0) == -EIO,
      "layer 1 refuses a broken context too (its old out buffers are gone)");
  }
  T(ss_info(c, &i) == 0 && (i.flags & SS_INFO_DEAD), "INFO says dead");
  ss_close(c);
}

/* An engine that fails (design 1828, "Who retries a failed job"): the card answers ENGINE_FAULT for the jobs
   whose number, counted from the first, has its bit set in flt.mask. */
static struct {
  uint64_t mask;
  unsigned n;
} flt;
static size_t faulty(const uint8_t *req, size_t n, uint8_t *rsp) {
  size_t m = ss_mlkem_prog_job(req, n, rsp);
  if (flt.n < 64 && (flt.mask >> flt.n) & 1u) {
    memset(rsp + 8, 0, 8);
    rsp[8] = SSMLKEM_ST_ENGINE_FAULT;
    m = 16;
  }
  flt.n++;
  return m;
}

static void t_fault(void) {
  static uint8_t d[32] = {1}, z[32] = {2}, ek[2][SS_EK_BYTES], dk[2][SS_DK_BYTES], bek[4][SS_EK_BYTES], bdk[4][SS_DK_BYTES];
  struct ss_mlkem768_op o[4];
  struct ss_fake *f = NULL;
  struct ss_cpl k;
  static uint8_t req[72], rsp[SS_MAX_JOB_BYTES];
  struct ss_job j = {7, (uintptr_t)req, (uintptr_t)rsp, sizeof req, sizeof rsp};
  ss_ctx *c = ss_fake_open(1, 4, &f);
  T(c != NULL, "an engine context opens");
  if (!c) return;
  T(ss_mlkem768_keygen(c, d, z, ek[0], dk[0]) == SS_OK, "the answer without a fault");
  f->card.engine = faulty;
  flt.n = 0, flt.mask = 1;
  T(ss_mlkem768_keygen(c, d, z, ek[1], dk[1]) == SS_OK && flt.n == 2, "one ENGINE_FAULT: the library sends the job once more");
  T(!memcmp(ek[0], ek[1], SS_EK_BYTES) && !memcmp(dk[0], dk[1], SS_DK_BYTES), "and the answer is the same");
  flt.n = 0, flt.mask = 3;
  T(ss_mlkem768_keygen(c, d, z, ek[1], dk[1]) == -EIO && flt.n == 2, "two in a row: -EIO, and no third try");
  T(ss_mlkem768_keygen(c, d, z, ek[1], dk[1]) == SS_OK, "the context still works");
  for (unsigned i = 0; i < 4; i++) o[i] = (struct ss_mlkem768_op){SS_OP_KEYGEN, d, z, bek[i], bdk[i], 0};
  flt.n = 0, flt.mask = 0x1a; /* of four: 1 and 3 fail; the first of the two retries fails again */
  T(ss_mlkem768_batch(c, o, 4) == 0 && flt.n == 6, "a batch retries only the failed jobs");
  T(o[0].result == SS_OK && o[1].result == -EIO && o[2].result == SS_OK && o[3].result == SS_OK,
    "each op has its own result");
  T(!memcmp(bek[3], ek[0], SS_EK_BYTES) && !memcmp(bdk[3], dk[0], SS_DK_BYTES), "a retried op's output is right");
  flt.n = 0, flt.mask = 1;
  put64(req, SSMLKEM_REQ_MAGIC | (uint64_t)SSMLKEM_VERSION << 16 | (uint64_t)SSMLKEM_OP_KEYGEN << 24 | (uint64_t)3 << 32);
  T(ss_submit(c, &j, 1) == 1 && ss_reap(c, &k, 1, 1, SEC) == 1 && k.err == 0 && k.len == 16 &&
        rsp[8] == SSMLKEM_ST_ENGINE_FAULT && flt.n == 1,
    "layer 1 hands ENGINE_FAULT on and doesn't retry");
  ss_close(c);
}

/* A card in a few lines, for what the fake can't be made to do (review of ss 7.D): it takes `room` jobs and
   then no more, answers `answers` of them, each `delay_ms` after it was asked, and gives ENGINE_FAULT to
   those whose bit is set in `faults`. `odd` names a job nobody sent in place of answer number `odd`. */
struct script {
  struct ss_job j[2 * 64];
  uint8_t req[2 * 64][SS_MAX_JOB_BYTES];
  unsigned n, done, room, answers, odd, delay_ms;
  uint64_t asked_ns; /* the longest wait asked for once every answer there will be was given */
  uint64_t faults;
};

static int sc_info(void *b, struct ss_info *out) {
  (void)b;
  memset(out, 0, sizeof *out);
  return 0;
}

static int sc_submit(void *b, const struct ss_job *j, unsigned n) {
  struct script *s = b;
  unsigned k = 0;
  for (; k < n && s->n < s->room; k++, s->n++) {
    s->j[s->n] = j[k];
    memcpy(s->req[s->n], (const void *)(uintptr_t)j[k].in, j[k].in_len);
  }
  return (int)k;
}

static int sc_reap(void *b, struct ss_cpl *out, unsigned max, unsigned min, uint64_t timeout_ns) {
  struct script *s = b;
  const struct timespec d = {0, (long)s->delay_ms * 1000000}, all = {0, (long)timeout_ns};
  unsigned k = 0;
  if (s->done == s->answers && timeout_ns > s->asked_ns) s->asked_ns = timeout_ns;
  for (; k < max && s->done < s->n && s->done < s->answers; k++, s->done++) {
    const struct ss_job *j = &s->j[s->done];
    uint8_t *rsp = (uint8_t *)(uintptr_t)j->out;
    size_t len = ss_mlkem_prog_job(s->req[s->done], j->in_len, rsp);
    if (s->delay_ms) nanosleep(&d, NULL);
    if ((s->faults >> s->done) & 1u) {
      memset(rsp + 8, 0, 8);
      rsp[8] = SSMLKEM_ST_ENGINE_FAULT;
      len = 16;
    }
    out[k] = (struct ss_cpl){s->done == s->odd ? 999 : j->user_tag, 0, (uint32_t)len};
  }
  if (!k && min) nanosleep(&all, NULL); /* the waits in these tests are under a second */
  return (int)k;
}

static int sc_fd(void *b) {
  (void)b;
  return -1;
}

static void sc_close(void *b) { (void)b; }

static const struct ss_backend sc_ops = {sc_info, sc_submit, sc_reap, sc_fd, sc_close};
static struct script sc;

static ss_ctx *sc_open(unsigned room, unsigned answers, uint64_t faults, uint64_t slot_ms, uint64_t answer_ms) {
  ss_ctx *c;
  sc.n = sc.done = sc.delay_ms = 0;
  sc.asked_ns = 0;
  sc.room = room, sc.answers = answers, sc.faults = faults, sc.odd = 1000;
  c = ss_open_backend(&sc_ops, &sc);
  T(c != NULL, "a scripted card opens");
  if (c) ss_set_wait(c, slot_ms * 1000000, answer_ms * 1000000);
  return c;
}

static uint64_t ms_now(void);

/* The retry's ends (review of ss 7.D, findings 2 to 4) */
static void t_retry(void) {
  static uint8_t d[32] = {1}, z[32] = {2}, d2[32] = {3}, m[32] = {4}, ek[SS_EK_BYTES], dk[SS_DK_BYTES];
  static uint8_t ct[2][SS_CT_BYTES], k[2][32], ek0[SS_EK_BYTES];
  struct ss_mlkem768_op two[2] = {{SS_OP_KEYGEN, d, z, ek, dk, 0}, {SS_OP_KEYGEN, d2, z, ek, dk, 0}}, o[2];
  uint64_t t0, took;
  ss_ctx *c;
  int r;

  /* The internal "again" must not get out, however the window ends after a failed engine was seen */
  if (!(c = sc_open(2, 1, 1, 20, 40))) return;
  memcpy(o, two, sizeof o);
  r = ss_mlkem768_batch(c, o, 2);
  T(r == -ETIMEDOUT && o[0].result == -EIO && o[1].result == -ECANCELED, "a fault, then a timeout: the faulted op is -EIO");
  ss_close(c);
  if (!(c = sc_open(2, 2, 1, 20, 40))) return;
  sc.odd = 1;
  memcpy(o, two, sizeof o);
  r = ss_mlkem768_batch(c, o, 2);
  T(r == -EPROTO && o[0].result == -EIO, "a fault, then nonsense: the faulted op is -EIO");
  ss_close(c);
  if (!(c = sc_open(1, 9, 1, 20, 40))) return;
  memcpy(o, two, sizeof o);
  r = ss_mlkem768_batch(c, o, 2);
  T(r == -EBUSY && o[0].result == -EIO, "a fault, then full rings: the faulted op is -EIO");
  sc.room = 99;
  T(ss_mlkem768_keygen(c, d, z, ek, dk) == SS_OK, "and the context still works");
  ss_close(c);

  /* The retry meets full rings: the job did go once, so it isn't -EBUSY, and nothing is left on the card */
  if (!(c = sc_open(1, 9, 1, 20, 40))) return;
  memcpy(o, two, sizeof o);
  r = ss_mlkem768_batch(c, o, 1);
  T(r == 0 && o[0].result == -EIO && sc.n == 1, "no slot for the second try: the op's -EIO, not -EBUSY");
  sc.room = 99;
  T(ss_mlkem768_keygen(c, d, z, ek, dk) == SS_OK, "and the context still works");
  ss_close(c);
  /* a second try is made only if as much time is left as the first took, so the limits are wide: a busy host
     may stop this test for a while */
  if (!(c = sc_open(3, 2, 3, 100, 800))) return;
  memcpy(o, two, sizeof o);
  r = ss_mlkem768_batch(c, o, 2);
  T(r == -ETIMEDOUT && o[0].result == -EIO && o[1].result == -EIO && sc.n == 3,
    "a slot for one second try of two: that one is on the card, so not -EBUSY");
  T(ss_mlkem768_keygen(c, d, z, ek, dk) == -EIO, "and the context is broken");
  ss_close(c);

  /* One deadline for both tries. The first takes at least 100 ms of 10 + 900, so the second may wait for at most
     810, and not for 900 again. Both bounds hold however long the host keeps this test waiting; for the second try
     to be made at all, the first must end within 455 ms. */
  if (!(c = sc_open(9, 1, 1, 10, 900))) return;
  sc.delay_ms = 100;
  memcpy(o, two, sizeof o);
  t0 = ms_now();
  r = ss_mlkem768_batch(c, o, 1);
  took = ms_now() - t0;
  T(r == -ETIMEDOUT && sc.n == 2 && took >= 905 && sc.asked_ns && sc.asked_ns <= 810000000u, "both tries end by the first one's limits");
  ss_close(c);
  if (!(c = sc_open(9, 9, 1, 10, 200))) return;
  sc.delay_ms = 150;
  memcpy(o, two, sizeof o);
  r = ss_mlkem768_batch(c, o, 1);
  T(r == 0 && o[0].result == -EIO && sc.n == 1, "no time for a second try as long as the first: none is made");
  sc.delay_ms = 0;
  T(ss_mlkem768_keygen(c, d, z, ek, dk) == SS_OK, "and the context still works");
  ss_close(c);

  /* The second try sends the first one's bytes. Op 1 writes its new key over the one op 0 encapsulates to. */
  if (!(c = sc_open(9, 9, 0, 100, 500))) return;
  T(ss_mlkem768_keygen(c, d, z, ek, dk) == SS_OK && ss_mlkem768_encaps(c, ek, m, ct[0], k[0]) == SS_OK, "the right answer");
  memcpy(ek0, ek, sizeof ek0);
  sc.n = sc.done = 0, sc.faults = 1;
  o[0] = (struct ss_mlkem768_op){SS_OP_ENCAPS, ek, m, ct[1], k[1], 0};
  o[1] = two[1];
  T(ss_mlkem768_batch(c, o, 2) == 0 && o[0].result == SS_OK && o[1].result == SS_OK && sc.n == 3, "a retry beside a finished op");
  T(memcmp(ek0, ek, sizeof ek0) != 0, "whose output replaced the retried op's input");
  T(!memcmp(ct[0], ct[1], SS_CT_BYTES) && !memcmp(k[0], k[1], 32), "the retried answer is for the input as it was");
  ss_close(c);
}

static uint64_t ms_now(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (uint64_t)ts.tv_sec * 1000u + (uint64_t)ts.tv_nsec / 1000000u;
}

/* ss_set_wait, and a full ring that leaves the context usable (design 1829, "Failure policy") */
static void t_waits(void) {
  static uint8_t d[32], z[32], ek[SS_EK_BYTES], dk[SS_DK_BYTES], raw[2][SS_MAX_JOB_BYTES];
  static uint8_t req[72];
  struct ss_fake *f = NULL;
  struct ss_cpl k[2];
  struct ss_job j[2];
  uint64_t t0;
  int r;
  ss_ctx *c = ss_fake_open(1, 1, &f); /* two slots */
  T(c != NULL, "a two-slot engine context opens");
  if (!c) return;
  ss_set_wait(c, 20000000, 20000000);
  put64(req, SSMLKEM_REQ_MAGIC | (uint64_t)SSMLKEM_VERSION << 16 | (uint64_t)SSMLKEM_OP_KEYGEN << 24);
  for (unsigned i = 0; i < 2; i++)
    j[i] = (struct ss_job){i, (uintptr_t)req, (uintptr_t)raw[i], sizeof req, SS_MAX_JOB_BYTES};
  f->card.stall = 1;
  T(ss_submit(c, j, 2) == 2, "two raw jobs fill the ring");
  t0 = ms_now();
  r = ss_mlkem768_keygen(c, d, z, ek, dk);
  T(r == -EBUSY, "a full ring is -EBUSY");
  T(ms_now() - t0 >= 20 && ms_now() - t0 < 1000, "after the slot wait, not the default 2 s");
  f->card.stall = 0;
  ss_ring_doorbell(&f->ring);
  T(ss_reap(c, k, 2, 2, SEC) == 2, "the raw jobs come back: -EBUSY left the context usable");
  T(ss_mlkem768_keygen(c, d, z, ek, dk) == SS_OK, "and the next keygen works");
  f->card.stall = 1;
  t0 = ms_now();
  r = ss_mlkem768_keygen(c, d, z, ek, dk);
  T(r == -ETIMEDOUT, "a card that doesn't answer is -ETIMEDOUT");
  T(ms_now() - t0 >= 20 && ms_now() - t0 < 1000, "after the answer wait, not the default 5 s");
  T(ss_mlkem768_keygen(c, d, z, ek, dk) == -EIO, "and that context is broken: its job is still out there");
  ss_close(c);
}

/* The kernel backend, with this program's ioctl() in the driver's place: a REAP that a signal always
   interrupts after 5 ms. Only a deadline fixed at the start can end that wait. */
static struct {
  int reaps;
  uint64_t first, last;
} sig;
int ioctl(int fd, unsigned long req, ...) {
  const struct timespec ms5 = {0, 5000000};
  va_list ap;
  void *arg;
  (void)fd;
  va_start(ap, req);
  arg = va_arg(ap, void *);
  va_end(ap);
  if (req == SS_IOC_INFO) {
    memset(arg, 0, sizeof(struct ss_info));
    ((struct ss_info *)arg)->uapi_version = SS_UAPI_VERSION;
    return 0;
  }
  if (req != SS_IOC_REAP) return -1;
  sig.last = ((struct ss_reap *)arg)->timeout_ns;
  if (sig.reaps++ == 0) sig.first = sig.last;
  if (sig.last == 0 || sig.reaps == 100) return 0; /* nothing there; or give up on a wait without end */
  nanosleep(&ms5, NULL);
  errno = EINTR;
  return -1;
}

static void t_signals(void) {
  struct ss_cpl k;
  ss_ctx *c = ss_open("/dev/null");
  T(c != NULL, "the kernel backend opens on the stand-in ioctl");
  if (!c) return;
  T(ss_reap(c, &k, 1, 1, 50000000) == 0 && sig.first == 50000000, "a reap asks for the whole wait first");
  T(sig.reaps <= 12 && sig.last == 0, "signals don't restart it: 50 ms is 50 ms, then one last look");
  sig.reaps = 0;
  T(ss_reap(c, &k, 1, 0, 0) == 0 && sig.reaps == 1, "a reap that doesn't wait is one call, as before");
  sig.reaps = 0;
  T(ss_reap(c, &k, 1, 1, SS_REAP_FOREVER) == 0 && sig.reaps == 100 && sig.last == SS_REAP_FOREVER, "and forever stays forever");
  ss_close(c);
}

/* The cluster's traffic (plan 7.E): what slotshield-tool's stream, calls and engine-resets count. Each thing it must
   catch is broken once here. */
static size_t slow_decaps(const uint8_t *req, size_t n, uint8_t *rsp) { /* one cycle more than the engine's program */
  size_t m = ss_mlkem_prog_job(req, n, rsp);
  if (req[3] == SS_OP_DECAPS) rsp[12]++;
  return m;
}

static void t_traffic(void) {
  struct ss_traffic w = {.procs = 1, .n = 48};
  struct ss_traffic_out o;
  struct ss_fake *f;
  uint64_t ns[8];
  ss_ctx *c = ss_fake_open(1, 8, &f);
  if (!c) return;
  w.here = c;
  T(ss_struck_enough(0, 100, 5, 90) && !ss_struck_enough(0, 100, 5, 89) && ss_struck_enough(0, 100, 0, 200) && !ss_struck_enough(0, 100, 0, 201),
    "raw: 100 engine resets fail 90 to 200 jobs");
  T(ss_struck_enough(1, 100, 60, 36) && !ss_struck_enough(1, 100, 60, 35), "library: nine in ten resets of a busy engine fail a job");
  T(ss_struck_enough(1, 100, 90, 9) && !ss_struck_enough(1, 100, 91, 20) && !ss_struck_enough(1, 100, 101, 100),
    "library: one reset in ten must meet a busy engine");
  T(ss_gold_init(7) == 0, "the golden model and the engine's program agree on 24 jobs");
  T(ss_traffic_run(&w, &o) == 0 && o.good[0] == 48 && o.good[1] == 16 && o.good[2] == 16 && o.good[3] == 16 && !o.bad && !o.fault,
    "raw: 48 right answers, 16 of each operation");
  w.lib = 1;
  T(ss_traffic_run(&w, &o) == 0 && o.good[0] == 48 && !o.bad && !o.twice, "library: 48 right answers");
  printf("the CHECK FAILED lines from here to the end of the traffic tests are expected\n");
  f->card.corrupt = 1;
  T(ss_traffic_run(&w, &o) == 0 && o.good[0] == 47 && o.bad == 1, "library: one flipped bit is one wrong answer");
  w.lib = 0;
  f->card.corrupt = 1;
  T(ss_traffic_run(&w, &o) == 0 && o.good[0] == 47 && o.bad == 1, "raw: one flipped bit is one wrong answer");
  f->card.eng_hit[3] = 2;
  T(ss_traffic_run(&w, &o) == 0 && o.good[0] == 46 && o.fault == 0 && o.bad == 2, "raw: ENGINE_FAULT without an engine reset is an error");
  f->card.engine = slow_decaps;
  T(ss_traffic_run(&w, &o) == 0 && o.good[0] == 32 && o.bad == 16, "raw: a decaps of one cycle more is an error");
  f->card.engine = ss_mlkem_prog_job;
  f->card.eng_en = 0;
  w.lib = 1;
  T(ss_traffic_run(&w, &o) == 0 && o.good[0] == 0 && o.twice == 0 && o.bad == 48, "library: -EIO without two engine resets is an error");
  f->card.eng_en = 0xff;
  T(ss_alone(c, SS_OP_DECAPS, 8, ns) == 0 && ns[0] > 0 && ns[7] > 0, "alone: eight decaps, each timed");
  f->card.corrupt = 1;
  T(ss_alone(c, SS_OP_DECAPS, 8, ns) == 1, "alone: a wrong answer is counted");
  ss_close(c);
}

int main(int argc, char **argv) {
  ss_ctx *c;
  if (argc != 4) {
    fprintf(stderr, "usage: ss-lib-test <vectors dir> <chains> <seed>\n");
    return 2;
  }
  c = ss_fake_open(1, 8, NULL);
  T(c != NULL, "an engine context opens");
  if (c) {
    t_info(c);
    ss_check_nist(c, argv[1], &t);
    ss_check_chains(c, strtoul(argv[2], NULL, 0), strtoull(argv[3], NULL, 0), &t);
    ss_check_batch(c, 100, strtoull(argv[3], NULL, 0) + 1, &t);
    t_raw(c);
    {
      unsigned long before = t.checks, errors = t.errors;
      ss_check_statuses(c, strtoull(argv[3], NULL, 0) + 3, &t);
      T(t.checks - before == 12 && t.errors == errors, "every engine status comes back, and good jobs follow");
    }
    ss_close(c);
  }
  /* A ring of 8, smaller than a batch window of 64: the per-file cap stops SUBMIT, and the
     window must reap before it retries (PR #72 review) */
  c = ss_fake_open(1, 3, NULL);
  T(c != NULL, "a small engine context opens");
  if (c) {
    ss_check_batch(c, 100, strtoull(argv[3], NULL, 0) + 2, &t);
    ss_close(c);
  }
  c = ss_fake_open(0, 4, NULL);
  T(c != NULL, "a loopback context opens for the statuses check");
  if (c) {
    struct ss_tally lb = {0, 0, 0};
    printf("statuses on a loopback card: each CHECK FAILED line below is expected\n");
    ss_check_statuses(c, 1, &lb);
    T(lb.errors == lb.checks && lb.checks == 12, "on a loopback card every statuses check fails");
    ss_close(c);
  }
  t_loopback();
  t_dead();
  t_fault();
  t_retry();
  t_traffic();
  t_waits();
  t_signals();
  printf("LIB_RESULT cases=%lu checks=%lu errors=%lu\n", t.cases, t.checks, t.errors);
  return t.errors || t.checks == 0;
}
