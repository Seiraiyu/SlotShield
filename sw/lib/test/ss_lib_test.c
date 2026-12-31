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
  t_waits();
  t_signals();
  printf("LIB_RESULT cases=%lu checks=%lu errors=%lu\n", t.cases, t.checks, t.errors);
  return t.errors || t.checks == 0;
}
