/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* slotshield-tool: the SlotShield card through libslotshield (design 1765, "The library"; plan 6.A
   Task 19). Runs on bc2 against /dev/slotshield0 (plans 6.C, 6.D), or on any host with --fake.

     slotshield-tool [--dev PATH | --fake loopback|engine[:miscount|:harsh]] [--vectors DIR] [--seed N] [--out DIR]
                     [--load K] [--clk-mhz F] [--procs P] [--awake 1] MODE [ARG [OP]]
       info             the driver's view of the card
       kat              every NIST ML-KEM-768 case and both check sets (engine)
       chains N         N random chains against the golden model (engine)
       statuses         every engine status from bad raw jobs, then good jobs (engine; plan 6.D)
       loop MIB         MIB of random loopback packets, 8 B to 4 KiB, every byte compared (loopback)
       rate N           N jobs as fast as they go: 1600-byte echoes (loopback) or encaps (engine)
       latency N        N jobs one at a time: p50 and p99 in microseconds
                        Both also print the CPU time a job costs, in microseconds (ss 7.C): the
                        caller's in user space and in the kernel, and the driver's two threads'
       holdoff US       (debug driver builds) the card's interrupt hold-off, until the driver reloads
       times N          (debug driver builds) rate N, and where the driver's time went
       times-low N      the same with latency N: one job at a time, so no later job's interrupt can
                        hide one that was missed (wd_missed)
       idle N           (debug driver builds) N jobs, each after two quiet seconds: does SUBMIT wake
                        the driver's resting thread, and how long does the job take?
       recover          (debug driver builds) a wedged card: jobs time out, the driver resets the
                        card, every job comes back (loopback; plan 6.C)
       reset N          (debug driver builds) N soft resets with jobs in flight: none gets another
                        job's answer, and the jobs after each reset are good (engine; plan 6.D)
       nudge N          (debug driver builds) N soft resets, 5 to 50 ms apart, while other programs
                        use the card. It sends no jobs, and counts only (engine; plan 8.C)
       hold [S]         (debug driver builds) one wedged card under other programs' jobs, until the
                        driver has reset it, or for S seconds, 30 if not given (engine; plan 8.C)
       kill N           N clients killed with jobs in flight: the next client's jobs are good, and
                        the driver never resets the card (engine; plan 6.D)
       cycles N         the engine's own job_cycles over N x 21 golden jobs, per operation (engine)
       ct-sweep N       N rounds of 23 jobs with structured secrets: every answer and cycle count
                        must be the engine model's (engine; design 1827)
       ct CMP           one timing comparison: aa, dec, enc, next, known or inject (engine; design
                        1827). --out takes the samples, --load the jobs in front of next's timed one,
                        --clk-mhz the engine's clock
       ct-judge A [B]   the verdict from a run's samples and its repeat's, which must have another
                        seed and the same options. dec, enc and next only: the controls are judged
                        in the run itself. No card
       engines          (debug driver builds) the image's engines: on, busy, off, faults, jobs (ss 7.D)
       engines-on MASK  (debug driver builds) only these engines take new jobs, bit k is engine k, until the
                        driver reloads; 0xff is all. A comparison from one engine to eight on one image
       engine-reset K   (debug driver builds) resets engine K: its jobs are answered ENGINE_FAULT, and the
                        library sends those operations once more
       stream N [OP]    P processes (--procs, 4 if not given), N raw jobs each, as fast as they go; every answer
                        and cycle count compared. OP is keygen, encaps or decaps; without it, all three in
                        equal parts (engine; plan 7.E)
       calls N [OP]     the same through the library's batch calls
       alone N [OP]     N single library calls of each operation, one at a time: p50, p90, p99, p99.9, the
                        histogram, and with --out every time (engine; plan 7.E). --awake 1 (any mode) keeps every
                        CPU from sleeping meanwhile
       scale MS [OP]    (debug driver builds) stream for MS milliseconds with 1 engine on, then 2, up to all
       engine-resets N  (debug driver builds) N single engines reset under stream's load: only jobs that were
                        on the card then may come back ENGINE_FAULT, two a reset at most, and none may be wrong
       engine-resets-lib N   the same under calls' load: the library's retry gives the right answer
       engine-resets-apart N as the first, 6 to 10 ms apart, so that each failed job has one reset to blame: two each at most
       engine-resets-idle N  the same as the first, but the engine being reset gets no jobs: no job may fail
       procs P MODE ARG MODE in P processes at once, each with its own context; the CPU times are
                        then totals over all of them, in milliseconds

   Ends with: SSLIB_RESULT mode=<mode> <figures> errors=<n>; exit 0 only with errors=0.
   rate and latency record numbers with no bar: the targets are ss 9's. */
#define _GNU_SOURCE /* SCHED_IDLE */
#include <dirent.h>
#include <errno.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "slotshield.h"
#include "ss_checks.h"
#include "ss_ct.h"
#include "ss_fake.h"
#include "ss_mlkem.h"
#include "ss_traffic.h"
#include "ssmlkem_job.h"

#define WIN 64u
#define SEC 1000000000ull

static const char *dev, *fake, *vectors = "verif/kat/vectors";
static struct ss_fake *fk; /* the fake card behind --fake, for recover's hold */
static uint64_t seed = 1;
static const char *outdir;  /* ct */
static unsigned long load = 1;
static double clk_mhz = 100;
static unsigned procs = 4; /* stream, calls, engine-resets*, scale */
static int awake;

static uint64_t now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * SEC + (uint64_t)t.tv_nsec;
}

/* CPU time so far, in nanoseconds: the caller's (or its finished children's), and the driver's threads',
   "slotshield<N>" and "irq/<n>-slotshield<N>", from /proc/<pid>/schedstat. The kernel cuts a thread's
   name to 15 characters. No such thread (the fake card, poll mode): 0. */
struct cpu {
  uint64_t user, sys, irq, thr;
};
static int counted; /* in one of procs' children: the driver's threads serve all of them, so the parent counts */

static struct cpu cpu_now(int who) {
  struct cpu t = {0, 0, 0, 0};
  struct rusage u;
  struct dirent *e;
  DIR *d;
  if (getrusage(who, &u) == 0) {
    t.user = (uint64_t)u.ru_utime.tv_sec * SEC + (uint64_t)u.ru_utime.tv_usec * 1000;
    t.sys = (uint64_t)u.ru_stime.tv_sec * SEC + (uint64_t)u.ru_stime.tv_usec * 1000;
  }
  if (counted || !(d = opendir("/proc"))) return t;
  while ((e = readdir(d))) {
    char p[300], name[32] = "";
    unsigned long long ns = 0;
    FILE *f;
    if (e->d_name[0] < '1' || e->d_name[0] > '9') continue;
    snprintf(p, sizeof p, "/proc/%s/comm", e->d_name);
    if (!(f = fopen(p, "r"))) continue;
    if (!fgets(name, sizeof name, f)) name[0] = 0;
    fclose(f);
    int irq = !strncmp(name, "irq/", 4) && strstr(name, "-slots") != NULL;
    if (!irq && (strncmp(name, "slotshield", 10) || name[10] < '0' || name[10] > '9')) continue;
    snprintf(p, sizeof p, "/proc/%s/schedstat", e->d_name);
    if (!(f = fopen(p, "r"))) continue;
    if (fscanf(f, "%llu", &ns) != 1) ns = 0;
    fclose(f);
    if (irq) t.irq += ns;
    else t.thr += ns;
  }
  closedir(d);
  return t;
}

/* " cpu_user=... cpu_sys=... drv_irq=... drv_thr=..." since a, each divided by div nanoseconds */
static void cpu_fig(char *fig, size_t n, int who, const struct cpu *a, double div) {
  struct cpu b = cpu_now(who);
  size_t at = strlen(fig);
  snprintf(fig + at, n - at, " cpu_user=%.2f cpu_sys=%.2f", (double)(b.user - a->user) / div, (double)(b.sys - a->sys) / div);
  at = strlen(fig);
  if (!counted)
    snprintf(fig + at, n - at, " drv_irq=%.2f drv_thr=%.2f", (double)(b.irq - a->irq) / div, (double)(b.thr - a->thr) / div);
}

static uint64_t xs(uint64_t *s) {
  *s ^= *s << 13;
  *s ^= *s >> 7;
  *s ^= *s << 17;
  return *s;
}

static ss_ctx *open_ctx(void) {
  /* engine:miscount and engine:harsh are cards with a fault that a mode must find (ci/host/sw-build.sh) */
  ss_ctx *c = fake ? ss_fake_open(strncmp(fake, "engine", 6) == 0, 8, &fk) : ss_open(dev);
  if (c && fake) {
    fk->card.miscount = !strcmp(fake, "engine:miscount");
    fk->card.harsh = !strcmp(fake, "engine:harsh");
  }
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
  char fig[256];
  struct cpu a;
  if (img == SS_IMAGE_ENGINE && engine_ops(c, ops, WIN, ek, ct, k)) return result("rate", "", 1);
  a = cpu_now(RUSAGE_SELF);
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
  cpu_fig(fig, sizeof fig, RUSAGE_SELF, &a, 1e3 * (double)(done ? done : 1));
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
  char fig[256], cost[128] = "";
  struct cpu a;
  if (!ns || n == 0) return result("latency", "", 1);
  if (img == SS_IMAGE_ENGINE && engine_ops(c, op, 1, ek, ct, k)) return result("latency", "", 1);
  a = cpu_now(RUSAGE_SELF);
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
  cpu_fig(cost, sizeof cost, RUSAGE_SELF, &a, 1e3 * (double)n); /* before the sort, which is no job's */
  qsort(ns, n, sizeof *ns, cmp_u64);
  snprintf(fig, sizeof fig, "jobs=%lu p50_us=%.1f p99_us=%.1f max_us=%.1f", n, ns[n / 2] / 1e3, ns[(n * 99) / 100] / 1e3,
           ns[n - 1] / 1e3);
  strcat(fig, cost);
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

/* The driver's debug tuning (SS_IOC_DBG_TUNE), or the hold-off on the fake's ring core */
static int tune(ss_ctx *c, uint32_t us, uint32_t timing) {
  struct ss_dbg_tune t = {us, timing};
  if (fk) return us == SS_DBG_KEEP ? 0 : ss_ring_irq_hold(&fk->ring, us);
  return ioctl(ss_fd(c), SS_IOC_DBG_TUNE, &t) ? -errno : 0;
}

static int m_holdoff(ss_ctx *c, unsigned long us) {
  char fig[64];
  struct ss_info i;
  int r = tune(c, us > 1023 ? 1024 : (uint32_t)us, 0);
  if (r) printf("holdoff: refused (%s): a v3 image, more than 1023 us, or not a debug build of the driver\n", strerror(-r));
  if (!r && !fk && (ss_info(c, &i) || i.irq_hold_us != us)) r = -EIO;
  snprintf(fig, sizeof fig, "us=%lu", us);
  return result("holdoff", fig, r != 0);
}

/* The engines' registers through SS_IOC_DBG_ENG, or the fake's ring core: writes what e names, reads them all */
static int dbg_eng(ss_ctx *c, struct ss_dbg_eng *e) {
  uint64_t v[SS_RING_ENG_WORDS] = {0};
  int r;
  if (!fk) return ioctl(ss_fd(c), SS_IOC_DBG_ENG, e) ? -errno : 0;
  r = ss_ring_dbg_eng(&fk->ring, e->set & SS_DBG_ENG_EN ? e->en : -1, e->set & SS_DBG_ENG_RESET ? e->reset : 0, v);
  e->count = (uint8_t)v[0];
  e->en = (uint8_t)v[1];
  e->busy = (uint8_t)v[2];
  e->off = (uint8_t)(v[2] >> 8);
  for (unsigned k = 0; k < 8; k++) {
    e->faults[k] = (uint8_t)(v[3] >> (8 * k));
    e->jobs[k] = (uint32_t)v[4 + k];
  }
  return r;
}

/* engines, engines-on, engine-reset: the ENG_* registers through SS_IOC_DBG_ENG, or the fake's ring core */
static int m_engines(ss_ctx *c, const char *mode, uint32_t set, unsigned long arg) {
  struct ss_dbg_eng e = {0};
  char fig[160];
  int r;
  if ((set == SS_DBG_ENG_RESET && arg > 7) || (set == SS_DBG_ENG_EN && arg > 0xff)) r = -EINVAL;
  else {
    e.set = set;
    e.en = (uint8_t)arg;
    e.reset = set == SS_DBG_ENG_RESET ? (uint8_t)(1u << arg) : 0;
    r = dbg_eng(c, &e);
  }
  if (r) printf("%s: refused (%s): an image without engine registers, or not a debug build of the driver\n", mode, strerror(-r));
  for (unsigned k = 0; !r && k < e.count; k++)
    printf("engine %u: %s%s%s faults=%u jobs=%u\n", k, e.en >> k & 1 ? "on" : "disabled", e.busy >> k & 1 ? " busy" : "",
           e.off >> k & 1 ? " OFF AFTER FAULTS" : "", e.faults[k], e.jobs[k]);
  if (!r && set == SS_DBG_ENG_EN && e.en != (arg & ((1u << e.count) - 1))) r = -EIO;
  snprintf(fig, sizeof fig, "count=%u on=0x%02x busy=0x%02x off=0x%02x", e.count, e.en, e.busy, e.off);
  return result(mode, fig, r != 0);
}

/* times: rate, or latency when low, with the driver's counters on. Per job, in nanoseconds; the shares overlap as the UAPI says. */
static int m_times(ss_ctx *c, unsigned long n, int low) {
  struct ss_dbg_times t = {0};
  const char *mode = low ? "times-low" : "times";
  char fig[320];
  double j;
  int r, e;
  if ((r = tune(c, SS_DBG_KEEP, 1))) {
    printf("times: refused (%s): not a debug build of the driver\n", strerror(-r));
    return result(mode, "", 1);
  }
  e = low ? m_latency(c, n) : m_rate(c, n);
  if (!fk && ioctl(ss_fd(c), SS_IOC_DBG_TIMES, &t)) e = 1;
  if (tune(c, SS_DBG_KEEP, 0)) e = 1;
  j = t.jobs ? (double)t.jobs : 1;
  snprintf(fig, sizeof fig,
           "jobs=%llu submits=%llu irqs=%llu mmio_reads=%llu ticks=%llu submit_ns=%.0f copy_ns=%.0f irq_ns=%.0f "
           "irq_wait_ns=%.0f mmio_ns=%.0f wd_jobs=%llu wd_missed=%llu",
           (unsigned long long)t.jobs, (unsigned long long)t.submits, (unsigned long long)t.irqs,
           (unsigned long long)t.mmio_reads, (unsigned long long)t.ticks, (double)t.submit_ns / j, (double)t.copy_ns / j,
           (double)t.irq_ns / j, (double)t.irq_wait_ns / j, (double)t.mmio_ns / j,
           (unsigned long long)t.wd_jobs, (unsigned long long)t.wd_missed);
  return result(mode, fig, (unsigned long)(e != 0));
}

/* The kernel thread's rounds since the counters were last tuned; 0 on the fake, which has no thread */
static uint64_t ticks(ss_ctx *c) {
  struct ss_dbg_times t = {0};
  if (!fk && ioctl(ss_fd(c), SS_IOC_DBG_TIMES, &t)) return 0;
  return t.ticks;
}

/* idle: jobs that each come after two quiet seconds, when the driver's kernel thread rests (after
   100 ticks of 10 ms or a little more; in poll mode at once). SUBMIT must wake it. In poll mode only
   that thread finds the answer, so a lost wake-up is a job that never comes back. In interrupt mode
   the answer comes anyway and only the watchdog would be missing, so the thread's rounds are
   checked: none in 100 ms before the job, and some within 100 ms after it. */
static int m_idle(ss_ctx *c, unsigned long n) {
  static struct ss_mlkem768_op op[1];
  static uint8_t ek[SS_EK_BYTES], ct[SS_CT_BYTES], k[32];
  const useconds_t quiet = fk ? 1000 : 1900000, look = fk ? 1000 : 100000;
  uint64_t *ns = calloc(n ? n : 1, sizeof *ns), s = seed, bytes = 0;
  unsigned long errors = 0, awake = 0, unwoken = 0;
  unsigned img = image(c);
  char fig[256];
  int r;
  if (!ns || n == 0) return result("idle", "", 1);
  if ((r = tune(c, SS_DBG_KEEP, 1))) {
    printf("idle: refused (%s): not a debug build of the driver\n", strerror(-r));
    return result("idle", "", 1);
  }
  if (img == SS_IMAGE_ENGINE && engine_ops(c, op, 1, ek, ct, k)) return result("idle", "", 1);
  for (unsigned long i = 0; i < n && errors == 0; i++) {
    uint64_t a, b, t0;
    usleep(quiet);
    a = ticks(c);
    usleep(look);
    b = ticks(c);
    if (a != b) awake++; /* it didn't rest: this job tests nothing */
    t0 = now_ns();
    if (img == SS_IMAGE_LOOPBACK) {
      long e = lb_window(c, 1, 1600, &s, &bytes);
      errors += e < 0 ? 1 : (unsigned long)e;
    } else {
      errors += ss_mlkem768_batch(c, op, 1) != 0 || op[0].result != SS_OK;
    }
    ns[i] = now_ns() - t0;
    usleep(look);
    if (!fk && ticks(c) == b) unwoken++;
  }
  if (tune(c, SS_DBG_KEEP, 0)) errors++;
  qsort(ns, n, sizeof *ns, cmp_u64);
  snprintf(fig, sizeof fig, "jobs=%lu awake=%lu unwoken=%lu p50_us=%.1f max_us=%.1f", n, awake, unwoken, ns[n / 2] / 1e3,
           ns[n - 1] / 1e3);
  free(ns);
  return result("idle", fig, errors + awake + unwoken);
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

/* ---- plan 6.D: engine jobs with known answers (ss_traffic.h), for reset, kill and cycles ---- */
#define GOLD SS_GOLD
#define LOAD 64u        /* jobs in flight when the card is reset or the client dies */
#define MAXJ (2 * LOAD + GOLD)
#define REQ_MAX SS_REQ_MAX
#define RSP_MAX SS_RSP_MAX

/* One round's jobs. Job x's user_tag is base + x and picks its golden job; base never repeats, so a completion of an earlier round's job names no job of this one. */
struct round {
  uint64_t base;
  unsigned sent, got, late, ok, eio; /* jobs from late on may not fail */
  unsigned long errors;
  int keygens; /* only the 8 keygens: their long answers are where a reset can cut one short */
  uint8_t seen[MAXJ];
  const struct ss_gold *g[MAXJ];
  uint8_t in[MAXJ][REQ_MAX], out[MAXJ][RSP_MAX];
};
static struct round rd;

static void round_start(void) {
  rd.base += rd.sent;
  rd.sent = rd.got = rd.ok = rd.eio = 0;
  rd.late = MAXJ;
  rd.keygens = 0;
  memset(rd.seen, 0, sizeof rd.seen);
}

static void round_bad(const char *what, unsigned x, const struct ss_cpl *p) {
  if (rd.errors++ < 10)
    printf("CHECK FAILED %s (job %llu+%u: tag %llu err %d len %u)\n", what, (unsigned long long)rd.base, x,
           (unsigned long long)p->user_tag, p->err, p->len);
}

/* A completion: this round's job, once, with exactly its own answer, or EIO where that is allowed */
static void round_take(const struct ss_cpl *p) {
  uint64_t x = p->user_tag - rd.base;
  const struct ss_gold *g;
  const uint8_t *o;
  if (x >= rd.sent || rd.seen[x]) {
    round_bad("a completion no job of this round is waiting for", (unsigned)x, p);
    return;
  }
  rd.seen[x] = 1;
  rd.got++;
  o = rd.out[x];
  g = rd.g[x];
  if (p->err == EIO && x < rd.late) {
    rd.eio++;
  } else if (p->err) {
    round_bad("a job failed", (unsigned)x, p);
  } else if (p->len != g->len || o[0] != (SSMLKEM_RSP_MAGIC & 0xff) || o[1] != SSMLKEM_RSP_MAGIC >> 8 ||
             o[3] != g->op || memcmp(o + 4, rd.in[x] + 4, 4) != 0 || o[8] != SSMLKEM_ST_OK ||
             memcmp(o + 16, g->pay, g->len - 16) != 0) {
    round_bad("not this job's answer", (unsigned)x, p);
  } else {
    rd.ok++;
  }
}

/* Reaps until want jobs of the round are back. 0, or -1 (counted) on an error or after 10 s */
static int round_reap(ss_ctx *c, unsigned want) {
  struct ss_cpl p[MAXJ];
  uint64_t end = now_ns() + 10 * SEC;
  while (rd.got < want) {
    int r = ss_reap(c, p, want - rd.got, 1, SEC);
    if (r < 0 || (r == 0 && now_ns() > end)) {
      printf("CHECK FAILED reap: %s, %u of %u jobs back\n", r < 0 ? strerror(-r) : "timed out", rd.got, want);
      rd.errors++;
      return -1;
    }
    for (int i = 0; i < r; i++) round_take(&p[i]);
  }
  return 0;
}

static int round_send(ss_ctx *c, unsigned n) {
  struct ss_job j[MAXJ];
  unsigned done = 0;
  uint64_t end = now_ns() + 10 * SEC;
  for (unsigned i = 0; i < n; i++) {
    unsigned x = rd.sent + i;
    uint64_t t = rd.base + x;
    const struct ss_gold *g = &ss_gold[rd.keygens ? t % (GOLD / 3) * 3 : t % GOLD];
    rd.g[x] = g;
    memcpy(rd.in[x], g->req, g->in_len);
    for (unsigned b = 0; b < 4; b++) rd.in[x][4 + b] = (uint8_t)(t >> (8 * b));
    memset(rd.out[x], 0, RSP_MAX);
    j[i] = (struct ss_job){t, (uintptr_t)rd.in[x], (uintptr_t)rd.out[x], g->in_len, RSP_MAX};
  }
  while (done < n) {
    int r = ss_submit(c, j + done, n - done);
    if (r < 0 || (r == 0 && now_ns() > end)) {
      printf("CHECK FAILED submit: %s\n", r < 0 ? strerror(-r) : "the rings stayed full");
      rd.errors++;
      return -1;
    }
    done += (unsigned)r;
    rd.sent += (unsigned)r;
  }
  return 0;
}

static void spin_ns(uint64_t ns) {
  uint64_t end = now_ns() + ns;
  while (now_ns() < end) {
  }
}

static int engine_only(ss_ctx *c, const char *mode) {
  if (image(c) == SS_IMAGE_ENGINE) return 0;
  printf("%s: the card is not the engine image\n", mode);
  return -1;
}

/* The driver's debug reset (SS_IOC_DBG_RESET), or the same on the fake's ring core */
static int dbg_reset(ss_ctx *c) {
  if (fk) return ss_ring_dbg_reset(&fk->ring);
  return ioctl(ss_fd(c), SS_IOC_DBG_RESET) ? -errno : 0;
}

/* reset: n times, 64 jobs go in (all keygens three times in four, for their long answers), up to 48 come back and are replaced, and within 200 us, while the
   engine works, the driver is told to recover. 21 more jobs follow at once. Every job must come back
   exactly once. One in flight at the reset may fail EIO; any other must carry its own golden answer,
   so a stale or mixed answer shows. The driver must count exactly n resets: an answer from before a
   reset that its tag check refused would add one. On a card, at least 1 reset in 50 must have cut an
   answer short (plan 6.D Task 19 works out about 1 in 27). */
static int m_reset(ss_ctx *c, unsigned long n) {
  struct ss_info a, b;
  uint64_t s = seed ? seed : 1, t0, us, least = ~0ull, most = 0, sum = 0;
  unsigned long hit = 0, ok = 0, eio = 0, early = 0, i;
  char fig[320];
  int r;
  if (n == 0 || engine_only(c, "reset") || ss_info(c, &a)) return result("reset", "", 1);
  if (ss_gold_init(seed)) return result("golden", "", 1);
  for (i = 0; i < n && rd.errors == 0; i++) {
    unsigned k = (unsigned)(xs(&s) % 49);
    round_start();
    rd.keygens = i % 4 != 3;
    if (round_send(c, LOAD)) break;
    t0 = now_ns();
    if (round_reap(c, k) || round_send(c, k)) break;
    spin_ns(xs(&s) % 200000);
    us = (now_ns() - t0) / 1000;
    least = us < least ? us : least;
    most = us > most ? us : most;
    sum += us;
    early += us < 5;
    if ((r = dbg_reset(c)) != 0) {
      printf("CHECK FAILED reset: %s%s\n", strerror(-r), r == -ENOTTY ? ": not a debug build of the driver" : "");
      rd.errors++;
      break;
    }
    rd.late = rd.sent;
    rd.keygens = 0;
    if (round_send(c, GOLD) || round_reap(c, rd.sent)) break;
    hit += rd.eio > 0;
    ok += rd.ok;
    eio += rd.eio;
  }
  if (hit * 10 < n * 9) {
    printf("CHECK FAILED only %lu of %lu resets found a job in flight\n", hit, n);
    rd.errors++;
  }
  if (ss_info(c, &b) == 0 && !fk && (b.mid_answer - a.mid_answer) * 50 < n) {
    printf("CHECK FAILED only %llu of %lu resets cut an answer short\n", (unsigned long long)(b.mid_answer - a.mid_answer), n);
    rd.errors++;
  }
  if (ss_info(c, &b) || b.resets - a.resets != n || b.ring_errors - a.ring_errors != n ||
      b.timeouts != a.timeouts || b.inflight != 0 || b.flags != 0) {
    printf("CHECK FAILED the driver's counters: %llu resets, %llu ring errors, %llu timeouts, %u in flight, flags %u\n",
           (unsigned long long)(b.resets - a.resets), (unsigned long long)(b.ring_errors - a.ring_errors),
           (unsigned long long)(b.timeouts - a.timeouts), b.inflight, b.flags);
    rd.errors++;
  }
  /* The time from the round's first jobs, accepted by the driver, to the order to reset. ss_dma_tb's resets come
     61 to 400 cycles into the traffic (0.6 to 4 us), and RyuSim 2.4.3 cuts that wait short (RyuSimAlt #1014):
     these come later, except the ones counted in under_5us */
  snprintf(fig, sizeof fig, "resets=%lu with_jobs_in_flight=%lu mid_answer=%llu ok=%lu eio=%lu after_us_min=%llu after_us_mean=%llu after_us_max=%llu under_5us=%lu",
           i, hit, (unsigned long long)(b.mid_answer - a.mid_answer), ok, eio, (unsigned long long)(i ? least : 0),
           (unsigned long long)(i ? sum / i : 0), (unsigned long long)most, early);
  return result("reset", fig, rd.errors);
}

/* nudge: the card belongs to somebody else's load, and only the resets are ours. The driver must count
   exactly n. A timeout, or one reset more, means that the card didn't come through one of them. */
static int m_nudge(ss_ctx *c, unsigned long n) {
  struct ss_info a, b;
  uint64_t s = seed ? seed : 1;
  unsigned long i, busy = 0;
  char fig[128];
  int r = 0;
  if (n == 0 || engine_only(c, "nudge") || ss_info(c, &a)) return result("nudge", "", 1);
  for (i = 0; i < n; i++) {
    uint64_t ns = 5000000 + xs(&s) % 45000000;
    nanosleep(&(struct timespec){0, (long)ns}, NULL);
    if (ss_info(c, &b)) break;
    busy += b.inflight > 0;
    if ((r = dbg_reset(c)) != 0) {
      printf("CHECK FAILED nudge: %s%s\n", strerror(-r), r == -ENOTTY ? ": not a debug build of the driver" : "");
      break;
    }
  }
  if (ss_info(c, &b) || i != n || b.resets - a.resets != n || b.timeouts != a.timeouts || (b.flags & SS_INFO_DEAD)) {
    printf("CHECK FAILED %lu of %lu resets done; the driver counts %llu, and %llu timeouts, flags %u\n", i, n,
           (unsigned long long)(b.resets - a.resets), (unsigned long long)(b.timeouts - a.timeouts), b.flags);
    r = 1;
  }
  snprintf(fig, sizeof fig, "resets=%lu with_jobs_in_flight=%lu", i, busy);
  return result("nudge", fig, r != 0);
}

/* hold: after a ring's worth of other programs' answers the card stops, their jobs pass the driver's
   deadline, and the driver resets the card, which ends the hold. */
static int m_hold(ss_ctx *c, unsigned long secs) {
  struct ss_info a, b;
  uint64_t end = now_ns() + (secs ? secs : 30) * SEC;
  char fig[96];
  int r;
  if (engine_only(c, "hold") || ss_info(c, &a)) return result("hold", "", 1);
  if ((r = hold(c)) != 0) {
    printf("CHECK FAILED hold: %s\n", strerror(-r));
    return result("hold", "", 1);
  }
  do {
    nanosleep(&(struct timespec){0, 1000000}, NULL);
    r = ss_info(c, &b);
  } while (!r && b.resets == a.resets && !(b.flags & SS_INFO_DEAD) && now_ns() < end);
  r = r || b.resets != a.resets + 1 || b.timeouts == a.timeouts || (b.flags & SS_INFO_DEAD);
  if (r) printf("CHECK FAILED the driver counted no timeout, or not one reset, in time (is there a load?)\n");
  snprintf(fig, sizeof fig, "resets=%llu timeouts=%llu", (unsigned long long)(b.resets - a.resets),
           (unsigned long long)(b.timeouts - a.timeouts));
  return result("hold", fig, r != 0);
}

/* kill: n times, a child process with its own open file puts 64 jobs on the card and is killed with
   SIGKILL up to 4 ms later. The driver must let its jobs finish and drop them: the 21 jobs this
   process sends next get their own answers, nothing stays in flight, and no reset happens. */
static int m_kill(ss_ctx *c, unsigned long n) {
  struct ss_info a, b;
  uint64_t s = seed ? seed : 1, end;
  unsigned long live = 0, i;
  char fig[96];
  if (n == 0 || engine_only(c, "kill") || ss_info(c, &a)) return result("kill", "", 1);
  if (ss_gold_init(seed)) return result("golden", "", 1);
  fflush(stdout);
  for (i = 0; i < n && rd.errors == 0; i++) {
    const pid_t me = getpid();
    int p[2], st = 0;
    char go = 0;
    pid_t pid;
    if (pipe(p)) break;
    if ((pid = fork()) == 0) {
      ss_ctx *k;
      ss_die_with(me);
      k = open_ctx();
      round_start();
      rd.base += 1000003; /* other golden jobs than the parent's next ones: a mix-up shows */
      if (!k || round_send(k, LOAD) || write(p[1], "x", 1) != 1) _exit(1);
      for (;;) pause();
    }
    close(p[1]);
    if (pid < 0 || read(p[0], &go, 1) != 1) {
      printf("CHECK FAILED the child put no jobs on the card\n");
      rd.errors++;
    }
    close(p[0]);
    if (pid < 0) break;
    spin_ns(xs(&s) % 4000000);
    if (ss_info(c, &b) == 0) live += b.inflight > 0;
    kill(pid, SIGKILL);
    if (waitpid(pid, &st, 0) != pid || !WIFSIGNALED(st)) rd.errors++;
    round_start();
    rd.late = 0;
    if (round_send(c, GOLD) || round_reap(c, GOLD)) break;
  }
  end = now_ns() + 2 * SEC;
  while (ss_info(c, &b) == 0 && b.inflight != 0 && now_ns() < end) spin_ns(100000);
  /* the fake card is in-process, so only a real one shows the child's jobs */
  if (!fk && live * 10 < n * 9) {
    printf("CHECK FAILED only %lu of %lu clients died with jobs in flight\n", live, n);
    rd.errors++;
  }
  if (i != n || b.inflight != 0 || b.resets != a.resets || b.timeouts != a.timeouts || b.flags != 0 ||
      b.completed - a.completed != b.submitted - a.submitted) {
    printf("CHECK FAILED after %lu kills: %llu resets, %llu timeouts, %u in flight, %llu submitted, %llu completed\n", i,
           (unsigned long long)(b.resets - a.resets), (unsigned long long)(b.timeouts - a.timeouts), b.inflight,
           (unsigned long long)(b.submitted - a.submitted), (unsigned long long)(b.completed - a.completed));
    rd.errors++;
  }
  snprintf(fig, sizeof fig, "kills=%lu with_jobs_in_flight=%lu", i, live);
  return result("kill", fig, rd.errors);
}

/* cycles: n times each golden job alone, and the engine's own job_cycles from the response's second
   word (bits 63:32), lowest and highest per operation. At 100 MHz, 100 cycles are 1 us. */
static int m_cycles(ss_ctx *c, unsigned long n) {
  uint32_t lo[4] = {~0u, ~0u, ~0u, ~0u}, hi[4] = {0};
  char fig[160];
  if (n == 0 || engine_only(c, "cycles")) return result("cycles", "", 1);
  if (ss_gold_init(seed)) return result("golden", "", 1);
  for (unsigned long i = 0; i < n * GOLD && rd.errors == 0; i++) {
    const uint8_t *o = rd.out[0];
    uint32_t v;
    unsigned op;
    round_start();
    rd.late = 0;
    if (round_send(c, 1) || round_reap(c, 1)) break;
    op = ss_gold[rd.base % GOLD].op;
    v = (uint32_t)o[12] | (uint32_t)o[13] << 8 | (uint32_t)o[14] << 16 | (uint32_t)o[15] << 24;
    if (v < lo[op]) lo[op] = v;
    if (v > hi[op]) hi[op] = v;
  }
  snprintf(fig, sizeof fig, "jobs=%lu keygen=%u..%u encaps=%u..%u decaps=%u..%u", n * GOLD, lo[1], hi[1], lo[2], hi[2],
           lo[3], hi[3]);
  return result("cycles", fig, rd.errors);
}

/* ---- plan 7.E: the cluster. Every answer is compared, cycle counts included (ss_traffic.h) ---- */
static const char *const op_name[] = {"mix", "keygen", "encaps", "decaps"};

static int op_of(const char *w) { /* 0: all three; -1: no such op */
  if (!w) return 0;
  for (int i = 0; i < 4; i++)
    if (!strcmp(w, op_name[i])) return i;
  return -1;
}

static ss_ctx *open_real(void) { return ss_open(dev); }

/* stream, calls: procs processes, n jobs each, as fast as they go. The CPU time includes building each request
   and comparing each answer, so compare it between two runs of the same kind, not with rate's */
static int m_stream(ss_ctx *c, const char *mode, unsigned long n, const char *word) {
  struct ss_traffic t = {.procs = procs, .lib = !strcmp(mode, "calls"), .n = n, .open = open_real, .here = fk ? c : NULL};
  struct ss_traffic_out o = {0};
  char fig[320];
  struct cpu a, k;
  int op = op_of(word), r;
  if (op < 0 || n == 0 || engine_only(c, mode) || ss_gold_init(seed)) return result(mode, "", 1);
  t.op = (unsigned)op;
  a = cpu_now(RUSAGE_SELF);
  k = cpu_now(RUSAGE_CHILDREN);
  r = ss_traffic_run(&t, &o);
  snprintf(fig, sizeof fig, "op=%s procs=%u jobs=%llu jobs_per_s=%.0f secs=%.1f", op_name[op], t.here ? 1 : procs,
           (unsigned long long)o.good[0], ss_traffic_rate(&o), o.secs);
  cpu_fig(fig, sizeof fig, fk ? RUSAGE_SELF : RUSAGE_CHILDREN, fk ? &a : &k, 1e3 * (double)(o.good[0] ? o.good[0] : 1));
  return result(mode, fig, o.bad + o.fault + o.twice + (r != 0) + (o.good[0] != (uint64_t)n * (t.here ? 1 : procs)));
}

/* engine-resets, engine-resets-lib, engine-resets-apart, engine-resets-idle: n resets, one engine after another in random order, under
   full traffic. The random pause between two is short for raw jobs. For the library it is longer than a call and
   its retry take, or the retry would meet the next reset. idle: the engine that is reset gets no jobs. */
struct strike {
  unsigned long n, done;
  uint64_t s;
  int lib, idle, apart, err, open;
  unsigned count;
  unsigned long found_idle; /* resets of an engine that had no job, by its busy bit just before */
};

static int strike_eng(ss_ctx *c, uint32_t set, unsigned en, unsigned reset) {
  struct ss_dbg_eng e = {.set = set, .en = (uint8_t)en, .reset = (uint8_t)reset};
  return dbg_eng(c, &e);
}

static int strike_one(ss_ctx *c, struct strike *k) {
  unsigned e = k->idle ? (unsigned)(k->done * k->count / k->n) : (unsigned)(xs(&k->s) % k->count);
  if (k->idle && (k->done == 0 || e != (k->done - 1) * k->count / k->n)) { /* the next engine: no new jobs, and its last ones done */
    if ((k->err = strike_eng(c, SS_DBG_ENG_EN, ((1u << k->count) - 1) & ~(1u << e), 0))) return -1;
    if (!fk) nanosleep(&(struct timespec){0, 20000000}, NULL);
  }
  if (!fk) { /* the fake's reset waits for the next jobs, so it always meets some */
    struct ss_dbg_eng now = {0};
    if ((k->err = dbg_eng(c, &now))) return -1;
    k->found_idle += !(now.busy >> e & 1);
  }
  ss_struck_before();
  k->err = strike_eng(c, SS_DBG_ENG_RESET, 0, 1u << e);
  if (!fk) ss_struck_after(); /* the fake's reset lasts until the jobs it fails are sent: strike() ends it */
  k->done++;
  return k->err ? -1 : 0;
}

static int strike(ss_ctx *c, unsigned long step, void *arg) {
  struct strike *k = arg;
  if (fk) { /* before every third submission, so that a job and its retry don't both meet one */
    if (k->open) ss_struck_after();
    k->open = 0;
    if (k->done == k->n) return 1;
    if (step % 3) return 0;
    k->open = 1;
    return strike_one(c, k);
  }
  while (k->done < k->n) {
    uint64_t ns = k->lib || k->apart ? 6000000 + xs(&k->s) % 4000000 : 200000 + xs(&k->s) % 800000;
    nanosleep(&(struct timespec){0, (long)ns}, NULL);
    if (strike_one(c, k)) return -1;
  }
  return 0;
}

static int m_strike(ss_ctx *c, const char *mode, unsigned long n) {
  struct strike k = {.n = n, .s = seed ? seed : 1, .lib = !strcmp(mode, "engine-resets-lib"), .idle = !strcmp(mode, "engine-resets-idle"), .apart = !strcmp(mode, "engine-resets-apart")};
  struct ss_traffic t = {.procs = procs, .lib = k.lib, .open = open_real, .during = strike, .arg = &k, .here = fk ? c : NULL};
  struct ss_traffic_out o = {0};
  struct ss_dbg_eng a = {0}, b = {0};
  struct ss_info x, y;
  uint64_t computed = 0, back, hit;
  unsigned long errors = 0;
  char fig[320];
  int r;
  if (n == 0 || engine_only(c, mode) || ss_gold_init(seed) || ss_info(c, &x)) return result(mode, "", 1);
  if ((r = dbg_eng(c, &a))) {
    printf("%s: refused (%s): an image without engine registers, or not a debug build of the driver\n", mode, strerror(-r));
    return result(mode, "", 1);
  }
  if (a.off || a.en != (1u << a.count) - 1 || (k.idle && a.count < 2)) {
    printf("CHECK FAILED %s: engine(s) off or disabled before the run: on 0x%02x, off 0x%02x\n", mode, a.en, a.off);
    return result(mode, "", 1);
  }
  k.count = a.count;
  r = ss_traffic_run(&t, &o);
  if (k.err) printf("CHECK FAILED the engine reset: %s\n", strerror(-k.err));
  if (r || k.done != n) errors++;
  if (k.idle && strike_eng(c, SS_DBG_ENG_EN, a.en, 0)) errors++;
  if (dbg_eng(c, &b) || ss_info(c, &y)) return result(mode, "", errors + 1);
  for (unsigned i = 0; i < b.count; i++) {
    computed += (uint32_t)(b.jobs[i] - a.jobs[i]);
    if (b.faults[i] != a.faults[i]) {
      printf("CHECK FAILED engine %u missed a deadline: %u faults, %u before\n", i, b.faults[i], a.faults[i]);
      errors++;
    }
  }
  back = y.completed - x.completed;
  hit = back - o.good[0]; /* jobs that came back without a right answer: ENGINE_FAULT. The library's own retries hide them from o */
  if (b.off || b.en != a.en) {
    printf("CHECK FAILED engines after the run: on 0x%02x, off 0x%02x\n", b.en, b.off);
    errors++;
  }
  if (computed != o.good[0]) {
    printf("CHECK FAILED the engines computed %llu answers, and the programs got %llu right ones\n",
           (unsigned long long)computed, (unsigned long long)o.good[0]);
    errors++;
  }
  if (k.idle ? hit != 0 : !ss_struck_enough(k.lib, n, k.found_idle, hit) || (!k.lib && hit != o.fault)) {
    printf("CHECK FAILED %lu resets, %lu of them of an engine without a job, failed %llu jobs (raw answers with ENGINE_FAULT: %llu)\n",
           n, k.found_idle, (unsigned long long)hit, (unsigned long long)o.fault);
    errors++;
  }
  /* Resets further apart than a job is out: each failed job has one reset to blame, and that can't have more than two */
  if (k.apart && (o.most > 2 || o.unsure * 2 > hit)) {
    printf("CHECK FAILED one engine reset failed %llu jobs, and an engine holds two (%llu of %llu failed jobs met more than one reset)\n",
           (unsigned long long)o.most, (unsigned long long)o.unsure, (unsigned long long)hit);
    errors++;
  }
  if (y.resets != x.resets || y.timeouts != x.timeouts || y.ring_errors != x.ring_errors || y.inflight || y.flags) {
    printf("CHECK FAILED the driver's counters: %llu card resets, %llu timeouts, %llu ring errors, %u in flight, flags %u\n",
           (unsigned long long)(y.resets - x.resets), (unsigned long long)(y.timeouts - x.timeouts),
           (unsigned long long)(y.ring_errors - x.ring_errors), y.inflight, y.flags);
    errors++;
  }
  snprintf(fig, sizeof fig, "resets=%lu found_idle=%lu engines=%u right=%llu failed_jobs=%llu most_on_one=%llu unsure=%llu twice=%llu wrong=%llu jobs_per_s=%.0f", k.done, k.found_idle,
           k.count, (unsigned long long)o.good[0], (unsigned long long)hit, (unsigned long long)o.most, (unsigned long long)o.unsure, (unsigned long long)o.twice,
           (unsigned long long)o.bad, ss_traffic_rate(&o));
  return result(mode, fig, errors + o.bad);
}

/* scale: the mix with 1 engine on, then 2, up to all, ms milliseconds each, and what each engine did */
struct pause {
  unsigned long ms;
};
static int pause_for(ss_ctx *c, unsigned long step, void *arg) {
  unsigned long ms = ((struct pause *)arg)->ms;
  (void)c;
  if (fk) return step >= ms;
  nanosleep(&(struct timespec){(time_t)(ms / 1000), (long)(ms % 1000) * 1000000}, NULL);
  return 0;
}

static int m_scale(ss_ctx *c, unsigned long ms, const char *word) {
  struct pause w = {ms};
  struct ss_traffic t = {.procs = procs, .open = open_real, .during = pause_for, .arg = &w, .here = fk ? c : NULL};
  struct ss_dbg_eng a = {0}, b;
  unsigned long errors = 0;
  double one = 0, all = 0;
  char fig[160];
  int r, op = op_of(word);
  if (op < 0 || ms == 0 || engine_only(c, "scale") || ss_gold_init(seed)) return result("scale", "", 1);
  t.op = (unsigned)op;
  if ((r = dbg_eng(c, &a)) || a.off) {
    printf("scale: %s\n", r ? strerror(-r) : "an engine is off");
    return result("scale", "", 1);
  }
  for (unsigned m = 1; m <= a.count && !errors; m++) {
    struct ss_traffic_out o;
    uint64_t sum = 0;
    uint32_t least = ~0u, most = 0;
    if (strike_eng(c, SS_DBG_ENG_EN, (1u << m) - 1, 0)) errors++;
    if (dbg_eng(c, &a)) errors++; /* .set is 0: it only reads. No job is on the card now */
    if (ss_traffic_run(&t, &o)) errors++;
    b = (struct ss_dbg_eng){0};
    if (dbg_eng(c, &b)) errors++;
    for (unsigned k = 0; k < b.count; k++) {
      uint32_t d = b.jobs[k] - a.jobs[k];
      sum += d;
      if (k < m) {
        least = d < least ? d : least;
        most = d > most ? d : most;
      } else if (d) {
        printf("CHECK FAILED engine %u is disabled and computed %u jobs\n", k, d);
        errors++;
      }
    }
    if (sum != o.good[0] || least == 0) {
      printf("CHECK FAILED %u engines: %llu answers computed, %llu right ones, the idlest engine did %u\n", m,
             (unsigned long long)sum, (unsigned long long)o.good[0], least);
      errors++;
    }
    errors += o.bad + o.fault + o.twice;
    all = ss_traffic_rate(&o);
    if (m == 1) one = all;
    printf("SCALE op=%s engines=%u jobs_per_s=%.0f times_one=%.2f least=%u most=%u\n", op_name[op], m, all, all / one, least, most);
    a = (struct ss_dbg_eng){.count = b.count};
  }
  if (strike_eng(c, SS_DBG_ENG_EN, 0xff, 0)) errors++;
  snprintf(fig, sizeof fig, "op=%s engines=%u one=%.0f all=%.0f", op_name[op], a.count, one, all);
  return result("scale", fig, errors);
}

/* alone: single calls, one at a time, and how long each took. Whole histogram in 10 us steps; every time, in
   the order they ran, in --out's alone-<op>.txt */
static int m_alone(ss_ctx *c, unsigned long n, const char *word) {
  uint64_t *ns = calloc(n ? n : 1, sizeof *ns);
  unsigned long errors = 0;
  int only = op_of(word);
  char fig[400] = "";
  if (!ns || n == 0 || only < 0 || engine_only(c, "alone") || ss_gold_init(seed)) return result("alone", "", 1);
  ss_alone(c, SS_OP_KEYGEN, 1, ns); /* the first call of a process maps its memory */
  for (unsigned op = 1; op <= 3; op++) {
    unsigned long over = 0;
    size_t at = strlen(fig);
    if (only && op != (unsigned)only) continue;
    errors += ss_alone(c, op, n, ns);
    if (outdir) {
      char p[300];
      FILE *f;
      snprintf(p, sizeof p, "%s/alone-%s.txt", outdir, op_name[op]);
      if (!(f = fopen(p, "w"))) errors++;
      else {
        for (unsigned long i = 0; i < n; i++) fprintf(f, "%llu\n", (unsigned long long)ns[i]);
        if (fclose(f)) errors++;
      }
    }
    qsort(ns, n, sizeof *ns, cmp_u64);
    for (unsigned long i = 0; i < n;) {
      uint64_t b = ns[i] / 10000;
      unsigned long k = i;
      while (i < n && ns[i] / 10000 == b) i++;
      printf("HIST op=%s from_us=%llu calls=%lu\n", op_name[op], (unsigned long long)b * 10, i - k);
    }
    for (unsigned long i = n; i > 0 && ns[i - 1] > 150000; i--) over++;
    printf("ALONE op=%s calls=%lu p50_us=%.1f p90_us=%.1f p99_us=%.1f p999_us=%.1f max_us=%.1f over_150=%lu\n", op_name[op], n,
           ss_quantile(ns, n, 500) / 1e3, ss_quantile(ns, n, 900) / 1e3, ss_quantile(ns, n, 990) / 1e3,
           ss_quantile(ns, n, 999) / 1e3, ns[n - 1] / 1e3, over);
    snprintf(fig + at, sizeof fig - at, "%s%s_p50_us=%.1f %s_p99_us=%.1f", at ? " " : "", op_name[op],
             ss_quantile(ns, n, 500) / 1e3, op_name[op], ss_quantile(ns, n, 990) / 1e3);
  }
  free(ns);
  return result("alone", fig, errors);
}

/* --awake 1: one process per CPU that only counts, at SCHED_IDLE: it runs when nothing else wants that CPU, so no
   CPU has a reason to sleep, and any other task takes the CPU from it at once. Needs no root */
static pid_t awake_pid[256];
static unsigned awake_n;

static void awake_stop(void) {
  while (awake_n) {
    kill(awake_pid[--awake_n], SIGKILL);
    waitpid(awake_pid[awake_n], NULL, 0);
  }
}

static int awake_start(void) {
  pid_t me = getpid();
  cpu_set_t may;
  if (sched_getaffinity(0, sizeof may, &may)) return -1;
  fflush(stdout);
  for (int i = 0; i < CPU_SETSIZE && awake_n < 256; i++) {
    pid_t pid;
    if (!CPU_ISSET(i, &may)) continue;
    if ((pid = fork()) == 0) {
      cpu_set_t one;
      struct sched_param p = {0};
      volatile unsigned long x = 0;
      ss_die_with(me);
      CPU_ZERO(&one);
      CPU_SET(i, &one);
      if (sched_setscheduler(0, SCHED_IDLE, &p) || sched_setaffinity(0, sizeof one, &one)) _exit(1);
      for (;;) ++x;
    }
    if (pid < 0) return -1;
    awake_pid[awake_n++] = pid;
  }
  nanosleep(&(struct timespec){0, 100000000}, NULL);
  for (unsigned i = 0; i < awake_n; i++)
    if (waitpid(awake_pid[i], NULL, WNOHANG)) return -1; /* it couldn't get its class or its CPU */
  printf("AWAKE cpus=%u\n", awake_n);
  return 0;
}

static int m_ct_sweep(ss_ctx *c, unsigned long n) {
  unsigned long jobs = 0, bad, found = 0;
  char fig[96];
  if (n == 0 || engine_only(c, "ct-sweep")) return result("ct-sweep", "", 1);
  bad = ss_ct_sweep(c, (unsigned)n, seed, &jobs, &found);
  snprintf(fig, sizeof fig, "rounds=%lu jobs=%lu findings=%lu", n, jobs, found);
  return result("ct-sweep", fig, bad);
}

static int m_ct(ss_ctx *c, const char *cmp) {
  static struct ss_ct_set set;
  struct ss_ct_result r;
  struct ss_ct_cfg g;
  unsigned id = 0;
  unsigned long bad;
  while (id < SS_CT_NID && (!cmp || strcmp(cmp, ss_ct_names[id]))) id++;
  if (id == SS_CT_NID || engine_only(c, "ct")) return result("ct", "", 1);
  ss_ct_defaults(&g, fake != NULL);
  g.seed = seed;
  g.out = outdir;
  g.load = load > 64 ? 64 : (unsigned)load; /* 64 is refused with its reason */
  g.clk_mhz = clk_mhz;
  if (ss_ct_build(&set, (enum ss_ct_id)id, &g)) {
    printf("CHECK FAILED ct %s: setup fault: its inputs could not be built\n", cmp);
    return result("ct", "", 1);
  }
  ss_ct_run(c, &set, &g, &r);
  bad = ss_ct_print(&set, &r);
  free(r.s);
  ss_ct_free(&set);
  return bad ? 1 : 0;
}

/* ct-judge: one run's verdict from its samples, or the final one from a run and its repeat */
static int m_ct_judge(const char *a, const char *b) {
  struct ss_ct_result r[2] = {{.n = 0}, {.n = 0}};
  enum ss_ct_id id[2] = {SS_CT_AA, SS_CT_AA};
  char fig[160];
  unsigned long bad = 0;
  enum ss_ct_verdict v = SS_CT_INCONCLUSIVE;
  if (!a || ss_ct_load(a, &id[0], &r[0]) || (b && ss_ct_load(b, &id[1], &r[1]))) {
    printf("CHECK FAILED ct-judge: not a readable sample file\n");
    bad = 1;
  } else if (id[0] == SS_CT_AA || id[0] == SS_CT_KNOWN || id[0] == SS_CT_INJECT) {
    printf("CHECK FAILED ct-judge: %s is judged in the run itself, whose rule needs more than its samples\n", ss_ct_names[id[0]]);
    bad = 1;
  } else if (b && id[0] != id[1]) {
    printf("CHECK FAILED ct-judge: %s and %s aren't the same comparison\n", ss_ct_names[id[0]], ss_ct_names[id[1]]);
    bad = 1;
  } else if (b && (r[0].load != r[1].load || r[0].clk_mhz != r[1].clk_mhz)) {
    printf("CHECK FAILED ct-judge: the runs differ in load (%u and %u) or clk_mhz %g and %g\n", r[0].load, r[1].load,
           r[0].clk_mhz, r[1].clk_mhz);
    bad = 1;
  } else if (b && r[0].seed == r[1].seed) { /* the same coin flips and secrets would repeat a chance detection */
    printf("CHECK FAILED ct-judge: both runs used seed %llu, so the second is no repeat\n", (unsigned long long)r[0].seed);
    bad = 1;
  } else v = ss_ct_judge(&r[0].st, b ? &r[1].st : NULL);
  for (int i = 0; i < (b ? 2 : 1) && !bad; i++)
    printf("run %d: n=%zu t_all=%.2f t_p99=%.2f t_p90=%.2f t_var=%.2f t_tail=%.2f t_crop=%.2f t_share=%.2f "
           "diff_ns=%.2f ci99=%.2f resolve_ns=%.2f kept=%.3f resolve_all_ns=%.2f\n", i + 1,
           r[i].n, r[i].st.t[SS_CT_ALL], r[i].st.t[SS_CT_P99], r[i].st.t[SS_CT_P90], r[i].st.t[SS_CT_VAR],
           r[i].st.t[SS_CT_TAIL], r[i].st.t[SS_CT_CROP], r[i].st.t[SS_CT_SHARE], r[i].st.diff, r[i].st.ci99, r[i].st.resolve,
           r[i].st.kept, r[i].st.resolve_all);
  snprintf(fig, sizeof fig, "cmp=%s runs=%d verdict=%s", bad ? "none" : ss_ct_names[id[0]], b ? 2 : 1,
           bad ? "none" : ss_ct_verdict_name(v));
  free(r[0].s);
  free(r[1].s);
  return result("ct-judge", fig, bad);
}

static int run(const char *mode, const char *word, const char *word2) {
  unsigned long arg = word ? strtoul(word, NULL, 0) : 0;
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
  else if (!strcmp(mode, "holdoff")) rc = m_holdoff(c, arg);
  else if (!strcmp(mode, "engines")) rc = m_engines(c, mode, 0, 0);
  else if (!strcmp(mode, "engines-on")) rc = m_engines(c, mode, SS_DBG_ENG_EN, arg);
  else if (!strcmp(mode, "engine-reset")) rc = m_engines(c, mode, SS_DBG_ENG_RESET, arg);
  else if (!strcmp(mode, "stream") || !strcmp(mode, "calls")) rc = m_stream(c, mode, arg, word2);
  else if (!strncmp(mode, "engine-resets", 13)) rc = m_strike(c, mode, arg);
  else if (!strcmp(mode, "scale")) rc = m_scale(c, arg, word2);
  else if (!strcmp(mode, "alone")) rc = m_alone(c, arg, word2);
  else if (!strcmp(mode, "times")) rc = m_times(c, arg, 0);
  else if (!strcmp(mode, "times-low")) rc = m_times(c, arg, 1);
  else if (!strcmp(mode, "idle")) rc = m_idle(c, arg);
  else if (!strcmp(mode, "recover")) rc = m_recover(c);
  else if (!strcmp(mode, "reset")) rc = m_reset(c, arg);
  else if (!strcmp(mode, "nudge")) rc = m_nudge(c, arg);
  else if (!strcmp(mode, "hold")) rc = m_hold(c, arg);
  else if (!strcmp(mode, "kill")) rc = m_kill(c, arg);
  else if (!strcmp(mode, "cycles")) rc = m_cycles(c, arg);
  else if (!strcmp(mode, "ct-sweep")) rc = m_ct_sweep(c, arg);
  else if (!strcmp(mode, "ct")) rc = m_ct(c, word);
  else {
    printf("unknown mode %s\n", mode);
    rc = 2;
  }
  ss_close(c);
  return rc;
}

static int m_procs(unsigned p, const char *mode, const char *arg) {
  unsigned long errors = 0;
  char fig[256];
  struct cpu a = cpu_now(RUSAGE_CHILDREN);
  uint64_t t0 = now_ns();
  const pid_t me = getpid();
  fflush(stdout);
  for (unsigned i = 0; i < p; i++) {
    pid_t pid = fork();
    if (pid == 0) {
      ss_die_with(me);
      counted = 1;
      seed += (uint64_t)(i + 1) * 1000003u;
      _exit(run(mode, arg, NULL));
    }
    if (pid < 0) errors++;
  }
  for (unsigned i = 0; i < p; i++) {
    int st;
    if (wait(&st) < 0 || !WIFEXITED(st) || WEXITSTATUS(st) != 0) errors++;
  }
  snprintf(fig, sizeof fig, "procs=%u of=%s wall=%.1f", p, mode, (double)(now_ns() - t0) / 1e6);
  cpu_fig(fig, sizeof fig, RUSAGE_CHILDREN, &a, 1e6);
  return result("procs", fig, errors);
}

static int usage(void) {
  fprintf(stderr, "usage: slotshield-tool [--dev PATH | --fake loopback|engine] [--vectors DIR] [--seed N] [--out DIR] [--load K] [--clk-mhz F] [--procs P] [--awake 1]\n"
                  "       info | kat | chains N | statuses | loop MIB | rate N | latency N | holdoff US | times N | times-low N | idle N |\n"
                  "       recover | reset N | nudge N | hold [S] | kill N | cycles N |\n"
                  "       engines | engines-on MASK | engine-reset K | engine-resets[-lib|-apart|-idle] N | scale MS [OP] |\n"
                  "       stream N [OP] | calls N [OP] | alone N [OP] |\n"
                  "       ct-sweep N | ct aa|dec|enc|next|known|inject | ct-judge A [B] | procs P MODE [ARG]\n");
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
    else if (!strcmp(argv[i], "--out")) outdir = argv[i + 1];
    else if (!strcmp(argv[i], "--load")) load = strtoul(argv[i + 1], NULL, 0);
    else if (!strcmp(argv[i], "--clk-mhz")) clk_mhz = strtod(argv[i + 1], NULL);
    else if (!strcmp(argv[i], "--procs")) procs = (unsigned)strtoul(argv[i + 1], NULL, 0);
    else if (!strcmp(argv[i], "--awake")) awake = !strcmp(argv[i + 1], "1");
    else return usage();
  }
  if (i >= argc) return usage();
  if (!strcmp(argv[i], "procs")) {
    if (i + 2 >= argc) return usage();
    return m_procs((unsigned)strtoul(argv[i + 1], NULL, 0), argv[i + 2],
                   i + 3 < argc ? argv[i + 3] : NULL);
  }
  if (!strcmp(argv[i], "ct-judge")) return m_ct_judge(i + 1 < argc ? argv[i + 1] : NULL, i + 2 < argc ? argv[i + 2] : NULL);
  if (awake && awake_start()) {
    awake_stop();
    printf("cannot keep the CPUs awake\n");
    return result(argv[i], "", 1);
  }
  i = run(argv[i], i + 1 < argc ? argv[i + 1] : NULL, i + 2 < argc ? argv[i + 2] : NULL);
  awake_stop();
  return i;
}
