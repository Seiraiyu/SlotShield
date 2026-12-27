/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* slotshield-tool: the SlotShield card through libslotshield (design 1765, "The library"; plan 6.A
   Task 19). Runs on bc2 against /dev/slotshield0 (plans 6.C, 6.D), or on any host with --fake.

     slotshield-tool [--dev PATH | --fake loopback|engine] [--vectors DIR] [--seed N] MODE [ARG]
       info             the driver's view of the card
       kat              every NIST ML-KEM-768 case and both check sets (engine)
       chains N         N random chains against the golden model (engine)
       statuses         every engine status from bad raw jobs, then good jobs (engine; plan 6.D)
       loop MIB         MIB of random loopback packets, 8 B to 4 KiB, every byte compared (loopback)
       rate N           N jobs as fast as they go: 1600-byte echoes (loopback) or encaps (engine)
       latency N        N jobs one at a time: p50 and p99 in microseconds
       recover          (debug driver builds) a wedged card: jobs time out, the driver resets the
                        card, every job comes back (loopback; plan 6.C)
       procs P MODE ARG MODE in P processes at once, each with its own context

   Ends with: SSLIB_RESULT mode=<mode> <figures> errors=<n>; exit 0 only with errors=0.
   rate and latency record numbers with no bar: the targets are ss 9's. */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "slotshield.h"
#include "ss_checks.h"
#include "ss_fake.h"
#include "ss_mlkem.h"

#define WIN 64u
#define SEC 1000000000ull

static const char *dev, *fake, *vectors = "verif/kat/vectors";
static struct ss_fake *fk; /* the fake card behind --fake, for recover's hold */
static uint64_t seed = 1;

static uint64_t now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * SEC + (uint64_t)t.tv_nsec;
}

static uint64_t xs(uint64_t *s) {
  *s ^= *s << 13;
  *s ^= *s >> 7;
  *s ^= *s << 17;
  return *s;
}

static ss_ctx *open_ctx(void) {
  ss_ctx *c = fake ? ss_fake_open(strcmp(fake, "engine") == 0, 8, &fk) : ss_open(dev);
  if (!c) printf("cannot open %s: %s\n", fake ? "the fake card" : dev ? dev : SS_DEFAULT_DEV, strerror(errno));
  return c;
}

static int result(const char *mode, const char *figures, unsigned long errors) {
  printf("SSLIB_RESULT mode=%s %s errors=%lu\n", mode, figures, errors);
  fflush(stdout);
  return errors ? 1 : 0;
}

static unsigned image(ss_ctx *c) {
  struct ss_info i;
  return ss_info(c, &i) ? SS_IMAGE_UNKNOWN : i.image;
}

static int m_info(ss_ctx *c) {
  struct ss_info i;
  char fig[160];
  int r = ss_info(c, &i);
  if (r) {
    printf("info: %s\n", strerror(-r));
    return result("info", "", 1);
  }
  printf("uapi %u, regs v%u, BAR0 ID %016llx, image %u, mode %u, slots %u, max job %u, flags %u, inflight %u\n",
         i.uapi_version, i.regs_version, (unsigned long long)i.bar0_id, i.image, i.mode, i.ring_slots,
         i.max_job_bytes, i.flags, i.inflight);
  printf("submitted %llu, completed %llu, timeouts %llu, resets %llu, ring errors %llu, irqs %llu\n",
         (unsigned long long)i.submitted, (unsigned long long)i.completed, (unsigned long long)i.timeouts,
         (unsigned long long)i.resets, (unsigned long long)i.ring_errors, (unsigned long long)i.irqs);
  snprintf(fig, sizeof fig, "image=%u regs=%u slots=%u drvmode=%u", i.image, i.regs_version, i.ring_slots, i.mode);
  return result("info", fig, (i.flags & SS_INFO_DEAD) ? 1 : 0);
}

/* One window of k loopback packets (len 0: random 8 B..4 KiB), every byte compared. Errors, or -1. */
static long lb_window(ss_ctx *c, unsigned k, uint32_t len, uint64_t *s, uint64_t *bytes) {
  static uint8_t in[WIN][SS_MAX_JOB_BYTES], out[WIN][SS_MAX_JOB_BYTES];
  struct ss_job j[WIN];
  struct ss_cpl cp[WIN];
  unsigned sent = 0, got = 0;
  long errors = 0;
  uint64_t end = now_ns() + 2 * SEC;
  for (unsigned i = 0; i < k; i++) {
    uint32_t n = len ? len : 8u * (1u + (uint32_t)(xs(s) % (SS_MAX_JOB_BYTES / 8)));
    for (uint32_t b = 0; b < n; b += 8) {
      uint64_t v = xs(s);
      memcpy(in[i] + b, &v, 8);
    }
    j[i] = (struct ss_job){i, (uintptr_t)in[i], (uintptr_t)out[i], n, SS_MAX_JOB_BYTES};
  }
  while (sent < k) {
    int r = ss_submit(c, j + sent, k - sent);
    if (r < 0 || (r == 0 && now_ns() > end)) return -1;
    sent += (unsigned)r;
  }
  while (got < k) {
    int r = ss_reap(c, cp + got, k - got, k - got, 5 * SEC);
    if (r <= 0) return -1;
    got += (unsigned)r;
  }
  for (unsigned i = 0; i < k; i++) {
    unsigned x = (unsigned)cp[i].user_tag;
    if (x >= k || cp[i].err || cp[i].len != j[x].in_len || memcmp(in[x], out[x], j[x].in_len)) {
      if (!errors) printf("loopback packet %u: err %d len %u of %u\n", x, cp[i].err, cp[i].len, x < k ? j[x].in_len : 0);
      errors++;
    } else {
      *bytes += j[x].in_len;
    }
  }
  return errors;
}

static int m_kat(ss_ctx *c) {
  struct ss_tally t = {0, 0, 0};
  char fig[96];
  int r = ss_check_nist(c, vectors, &t);
  snprintf(fig, sizeof fig, "cases=%lu checks=%lu", t.cases, t.checks);
  return result("kat", fig, t.errors + (r != 0));
}

static int m_chains(ss_ctx *c, unsigned long n) {
  struct ss_tally t = {0, 0, 0};
  char fig[96];
  ss_check_chains(c, n, seed, &t);
  snprintf(fig, sizeof fig, "chains=%lu checks=%lu", t.cases, t.checks);
  return result("chains", fig, t.errors);
}

static int m_statuses(ss_ctx *c) {
  struct ss_tally t = {0, 0, 0};
  char fig[96];
  ss_check_statuses(c, seed, &t);
  snprintf(fig, sizeof fig, "checks=%lu", t.checks);
  return result("statuses", fig, t.errors);
}

static int m_loop(ss_ctx *c, unsigned long mib) {
  uint64_t s = seed, bytes = 0, target = (uint64_t)mib << 20, jobs = 0, t0 = now_ns();
  long errors = 0;
  char fig[128];
  if (image(c) != SS_IMAGE_LOOPBACK) {
    printf("loop: the card is not the loopback image\n");
    return result("loop", "", 1);
  }
  while (bytes < target && errors == 0) {
    errors = lb_window(c, WIN, 0, &s, &bytes);
    jobs += WIN;
  }
  snprintf(fig, sizeof fig, "bytes=%llu jobs=%llu MBps=%.1f", (unsigned long long)bytes,
           (unsigned long long)jobs, (double)bytes * 1e3 / (double)(now_ns() - t0));
  return result("loop", fig, errors < 0 ? 1 : (unsigned long)errors);
}

/* encaps ops under one ek, for rate and latency on the engine */
static int engine_ops(ss_ctx *c, struct ss_mlkem768_op *ops, unsigned n, uint8_t *ek, uint8_t *ct, uint8_t *k) {
  static uint8_t d[32], z[32], dk[SS_DK_BYTES], m[32];
  if (ss_mlkem768_keygen(c, d, z, ek, dk) != SS_OK) return -1;
  for (unsigned i = 0; i < n; i++)
    ops[i] = (struct ss_mlkem768_op){SS_OP_ENCAPS, ek, m, ct + (size_t)SS_CT_BYTES * i, k + 32 * (size_t)i, 0};
  return 0;
}

static int m_rate(ss_ctx *c, unsigned long n) {
  static struct ss_mlkem768_op ops[WIN];
  static uint8_t ek[SS_EK_BYTES], ct[WIN * SS_CT_BYTES], k[WIN * 32];
  uint64_t s = seed, bytes = 0, t0;
  unsigned long done = 0, errors = 0;
  unsigned img = image(c);
  char fig[128];
  if (img == SS_IMAGE_ENGINE && engine_ops(c, ops, WIN, ek, ct, k)) return result("rate", "", 1);
  t0 = now_ns();
  while (done < n && errors == 0) {
    unsigned w = n - done < WIN ? (unsigned)(n - done) : WIN;
    if (img == SS_IMAGE_LOOPBACK) {
      long e = lb_window(c, w, 1600, &s, &bytes);
      errors += e < 0 ? 1 : (unsigned long)e;
    } else {
      if (ss_mlkem768_batch(c, ops, w)) errors++;
      for (unsigned i = 0; i < w; i++) errors += ops[i].result != SS_OK;
    }
    done += w;
  }
  snprintf(fig, sizeof fig, "jobs=%lu jobs_per_s=%.0f", done, (double)done * 1e9 / (double)(now_ns() - t0));
  return result("rate", fig, errors);
}

static int cmp_u64(const void *a, const void *b) {
  uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
  return x < y ? -1 : x > y;
}

static int m_latency(ss_ctx *c, unsigned long n) {
  static struct ss_mlkem768_op op[1];
  static uint8_t ek[SS_EK_BYTES], ct[SS_CT_BYTES], k[32];
  uint64_t *ns = calloc(n ? n : 1, sizeof *ns), s = seed, bytes = 0;
  unsigned long errors = 0;
  unsigned img = image(c);
  char fig[128];
  if (!ns || n == 0) return result("latency", "", 1);
  if (img == SS_IMAGE_ENGINE && engine_ops(c, op, 1, ek, ct, k)) return result("latency", "", 1);
  for (unsigned long i = 0; i < n && errors == 0; i++) {
    uint64_t t0 = now_ns();
    if (img == SS_IMAGE_LOOPBACK) {
      long e = lb_window(c, 1, 1600, &s, &bytes);
      errors += e < 0 ? 1 : (unsigned long)e;
    } else {
      errors += ss_mlkem768_batch(c, op, 1) != 0 || op[0].result != SS_OK;
    }
    ns[i] = now_ns() - t0;
  }
  qsort(ns, n, sizeof *ns, cmp_u64);
  snprintf(fig, sizeof fig, "jobs=%lu p50_us=%.1f p99_us=%.1f", n, ns[n / 2] / 1e3, ns[(n * 99) / 100] / 1e3);
  free(ns);
  return result("latency", fig, errors);
}

/* The driver's debug hold (SS_IOC_DBG_HOLD), or the same on the fake's ring core */
static int hold(ss_ctx *c) {
  if (fk) {
    ss_ring_dbg_hold(&fk->ring);
    return 0;
  }
  return ioctl(ss_fd(c), SS_IOC_DBG_HOLD) ? -errno : 0;
}

/* recover: plan 6.C's recovery check, on a debug build of the driver. With the hold on, the card
   gets no C2H buffer back, so after a ring's worth of completions the next jobs pass their
   deadline. The driver must fail them (ETIMEDOUT, or EIO for any not yet due), count a timeout and
   a reset, and give every job back; ok jobs must carry their bytes back unchanged. */
static int m_recover(ss_ctx *c) {
  static uint8_t in[2 * SS_MAX_BATCH][64], out[2 * SS_MAX_BATCH][64];
  static struct ss_job j[2 * SS_MAX_BATCH];
  struct ss_cpl cp[SS_MAX_BATCH];
  struct ss_info a, b;
  unsigned n, sent = 0, got = 0, ok = 0, tmo = 0, eio = 0;
  unsigned long errors = 0;
  uint64_t s = seed, end;
  char fig[128];
  int r;
  if (ss_info(c, &a) || a.image != SS_IMAGE_LOOPBACK) {
    printf("recover: the card is not the loopback image\n");
    return result("recover", "", 1);
  }
  b = a;
  n = 2 * a.ring_slots;
  if (n > 2 * SS_MAX_BATCH) n = 2 * SS_MAX_BATCH;
  if ((r = hold(c)) != 0) {
    printf("recover: the hold was refused (%s): not a debug build of the driver\n", strerror(-r));
    return result("recover", "", 1);
  }
  for (unsigned i = 0; i < n; i++) {
    for (unsigned k = 0; k < 64; k += 8) {
      uint64_t v = xs(&s);
      memcpy(in[i] + k, &v, 8);
    }
    j[i] = (struct ss_job){i, (uintptr_t)in[i], (uintptr_t)out[i], 64, 64};
  }
  end = now_ns() + 30 * SEC;
  while (got < n && now_ns() < end) {
    if (sent < n) {
      r = ss_submit(c, j + sent, n - sent < SS_MAX_BATCH ? n - sent : SS_MAX_BATCH);
      if (r < 0) {
        printf("recover: submit: %s\n", strerror(-r));
        errors++;
        break;
      }
      sent += (unsigned)r;
    }
    r = ss_reap(c, cp, SS_MAX_BATCH, 1, 100000000ull);
    if (r < 0) {
      printf("recover: reap: %s\n", strerror(-r));
      errors++;
      break;
    }
    for (int i = 0; i < r; i++) {
      unsigned x = (unsigned)cp[i].user_tag;
      if (x >= n) {
        errors++;
      } else if (cp[i].err == 0 && cp[i].len == 64 && memcmp(in[x], out[x], 64) == 0) {
        ok++;
      } else if (cp[i].err == ETIMEDOUT) {
        tmo++;
      } else if (cp[i].err == EIO) {
        eio++;
      } else {
        if (!errors) printf("recover: job %u: err %d len %u\n", x, cp[i].err, cp[i].len);
        errors++;
      }
    }
    got += (unsigned)r;
  }
  if (got != n) {
    printf("recover: %u of %u jobs came back\n", got, n);
    errors++;
  }
  if (tmo == 0) {
    printf("recover: no job timed out: the hold did nothing\n");
    errors++;
  }
  if (ss_info(c, &b) || b.resets <= a.resets || b.timeouts <= a.timeouts) {
    printf("recover: the driver did not count a timeout and a reset\n");
    errors++;
  }
  printf("recover: %u jobs with the hold on: %u ok, %u timed out, %u EIO\n", n, ok, tmo, eio);
  snprintf(fig, sizeof fig, "jobs=%u ok=%u timedout=%u eio=%u resets=%llu", n, ok, tmo, eio,
           (unsigned long long)(b.resets - a.resets));
  return result("recover", fig, errors);
}

static int run(const char *mode, unsigned long arg) {
  ss_ctx *c = open_ctx();
  int rc;
  if (!c) return result(mode, "", 1);
  if (!strcmp(mode, "info")) rc = m_info(c);
  else if (!strcmp(mode, "kat")) rc = m_kat(c);
  else if (!strcmp(mode, "chains")) rc = m_chains(c, arg);
  else if (!strcmp(mode, "statuses")) rc = m_statuses(c);
  else if (!strcmp(mode, "loop")) rc = m_loop(c, arg);
  else if (!strcmp(mode, "rate")) rc = m_rate(c, arg);
  else if (!strcmp(mode, "latency")) rc = m_latency(c, arg);
  else if (!strcmp(mode, "recover")) rc = m_recover(c);
  else {
    printf("unknown mode %s\n", mode);
    rc = 2;
  }
  ss_close(c);
  return rc;
}

static int m_procs(unsigned p, const char *mode, unsigned long arg) {
  unsigned long errors = 0;
  char fig[96];
  fflush(stdout);
  for (unsigned i = 0; i < p; i++) {
    pid_t pid = fork();
    if (pid == 0) {
      seed += (uint64_t)(i + 1) * 1000003u;
      _exit(run(mode, arg));
    }
    if (pid < 0) errors++;
  }
  for (unsigned i = 0; i < p; i++) {
    int st;
    if (wait(&st) < 0 || !WIFEXITED(st) || WEXITSTATUS(st) != 0) errors++;
  }
  snprintf(fig, sizeof fig, "procs=%u of=%s", p, mode);
  return result("procs", fig, errors);
}

static int usage(void) {
  fprintf(stderr, "usage: slotshield-tool [--dev PATH | --fake loopback|engine] [--vectors DIR] [--seed N]\n"
                  "       info | kat | chains N | statuses | loop MIB | rate N | latency N | recover | procs P MODE [ARG]\n");
  return 2;
}

int main(int argc, char **argv) {
  int i = 1;
  for (; i < argc && !strncmp(argv[i], "--", 2); i += 2) {
    if (i + 1 >= argc) return usage();
    if (!strcmp(argv[i], "--dev")) dev = argv[i + 1];
    else if (!strcmp(argv[i], "--fake")) fake = argv[i + 1];
    else if (!strcmp(argv[i], "--vectors")) vectors = argv[i + 1];
    else if (!strcmp(argv[i], "--seed")) seed = strtoull(argv[i + 1], NULL, 0);
    else return usage();
  }
  if (i >= argc) return usage();
  if (!strcmp(argv[i], "procs")) {
    if (i + 2 >= argc) return usage();
    return m_procs((unsigned)strtoul(argv[i + 1], NULL, 0), argv[i + 2],
                   i + 3 < argc ? strtoul(argv[i + 3], NULL, 0) : 0);
  }
  return run(argv[i], i + 1 < argc ? strtoul(argv[i + 1], NULL, 0) : 0);
}
