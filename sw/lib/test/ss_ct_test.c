/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss-ct-test <part> <dir> <seed>: ss CT's timing harness (design 1827, "Verifying the harness on
   Subaya"). The parts don't depend on each other. sw-build runs stats on every push; ct-harness runs the
   other two, side by side, nightly:
     stats    the predicted cycles, and the statistics on made-up samples
     clean    whole comparisons on the fake card with its made-up clock: they must pass, and the
              controls must find their delays
     spoiled  leaks, noise, wrong keys and wrong answers: each must be named for what it is
   <dir> takes the captures. Prints CHECK FAILED lines and CT_RESULT part=<p> checks=<n> errors=<e>;
   exits 1 on any error. Lines the harness itself prints in part spoiled are expected. */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ss_checks.h"
#include "ss_ct.h"
#include "ss_fake.h"
#include "ss_fips202.h"
#include "ss_mlkem.h"
#include "ss_mlkem_prog_exec.h"
#include "ss_vectors.h"
#include "ssmlkem_job.h"

static struct ss_tally t;
#define T(ok, what) ss_tally_check(&t, (ok), (what), 0)

/* ---- the predicted cycles ---- */
static uint64_t xs(uint64_t *s) { /* slotshield-tool's generator, to rebuild run 557's jobs */
  *s ^= *s << 13;
  *s ^= *s >> 7;
  *s ^= *s << 17;
  return *s;
}

static void t_cycles(void) {
  /* The lowest and highest job_cycles of `slotshield-tool cycles`, seed 1, whose 24 jobs are rebuilt here,
     for the overlapped engine (plan 7.B): computed by a second model of the sequencer, mlkem_sched.py's
     replay(). The kit's own numbers come with 7.D's image. The engine of build 1050 ran one micro-op at a time
     and measured 9009..9055, 11809..11842 and 16657..16695 (run 557, docs/hw/runs/hw-532-563.md). */
  static const uint32_t lo[4] = {0, 4488, 5006, 7728}, hi[4] = {0, 4488, 5008, 7740};
  static uint8_t ek[SS_EK_BYTES], dk[SS_DK_BYTES], ct[SS_CT_BYTES], q[SS_MAX_JOB_BYTES], p[SS_MAX_JOB_BYTES];
  uint32_t a[4] = {~0u, ~0u, ~0u, ~0u}, b[4] = {0}, smp, job;
  uint64_t s = 1;
  int same = 1, plain = 1;
  for (unsigned i = 0; i < 24; i++) {
    uint8_t r[96], k[32], *rho = ek + SS_EK_BYTES - 32;
    unsigned op = 1 + i % 3;
    size_t n = 8;
    for (unsigned j = 0; j < 96; j += 8) {
      uint64_t v = xs(&s);
      memcpy(r + j, &v, 8);
    }
    ss_mlkem768_keygen_internal(ek, dk, r, r + 32);
    ss_mlkem768_encaps_internal(k, ct, ek, r + 64);
    if (ss_mlkem_prog_cycles(4, rho, &smp, &job) || job != 407 || smp != 0) plain = 0; /* no SAMPLE: one value */
    if (ss_mlkem_prog_cycles(5, rho, &smp, &job) || job != 388 || smp != 0) plain = 0;
    if (ss_mlkem_prog_cycles(op, rho, &smp, &job)) same = 0;
    if (job < a[op]) a[op] = job;
    if (job > b[op]) b[op] = job;
    memset(q, 0, sizeof q);
    q[0] = SSMLKEM_REQ_MAGIC & 0xff;
    q[1] = SSMLKEM_REQ_MAGIC >> 8;
    q[2] = SSMLKEM_VERSION;
    q[3] = (uint8_t)op;
    if (op == 1) memcpy(q + n, r, 64), n += 64;
    if (op == 2) memcpy(q + n, ek, sizeof ek), memcpy(q + n + sizeof ek, r + 64, 32), n += sizeof ek + 32;
    if (op == 3) memcpy(q + n, dk, sizeof dk), memcpy(q + n + sizeof dk, ct, sizeof ct), n += sizeof dk + sizeof ct;
    ss_mlkem_prog_job(q, n, p);
    if (ss_le32(p + 8) != smp << 8 || ss_le32(p + 12) != job) same = 0;
  }
  printf("predicted job_cycles: keygen %u..%u encaps %u..%u decaps %u..%u\n", a[1], b[1], a[2], b[2], a[3], b[3]);
  T(memcmp(a + 1, lo + 1, 12) == 0 && memcmp(b + 1, hi + 1, 12) == 0, "the predicted cycles are those of the generator's own model");
  T(plain, "the two key checks take one time, whatever rho is");
  T(same, "the prediction from op and rho equals the program run's counters");
  T(ss_mlkem_prog_cycles(9, ek, &smp, &job) == -1, "an unknown op has no prediction");
}

static int near(double a, double b, double e) { return fabs(a - b) <= e; }

/* ---- statistics ---- */
static void t_worked(void) {
  /* Class 0: 1 2 3 4 5 (mean 3, variance 2.5). Class 1: 3 5 7 9 11 (mean 7, variance 10).
     t = 4 / sqrt(2.5/5 + 10/5) = 4 / sqrt(2.5) = 2.5298 */
  uint32_t s[10];
  struct ss_ct_limits l = {1000, 1000, 1000, 5};
  struct ss_ct_stats o;
  for (unsigned i = 0; i < 5; i++) {
    s[2 * i] = 1 + i;
    s[2 * i + 1] = (3 + 2 * i) | SS_CT_CLASS;
  }
  ss_ct_compute(s, 10, &l, &o);
  T(near(o.t[SS_CT_ALL], 2.5298, 1e-3) && near(o.t[SS_CT_P90], 2.5298, 1e-3) && near(o.t[SS_CT_CROP], 2.5298, 1e-3), "Welch's t, worked by hand");
  T(near(o.diff, 4, 1e-6) && near(o.shrink, 1, 1e-6), "the difference; a crop above every sample shrinks nothing");
  T(near(o.ci99, 2.576 * sqrt(2.5), 1e-3) && near(o.resolve, 5.78 * sqrt(2.5), 1e-3), "interval and resolution");
  T(near(o.resolve_all, 5.78 * sqrt(2.5), 1e-3) && near(o.kept, 1, 1e-9), "the resolution over all jobs, and the share kept");
  l.p99 = l.p90 = 5; /* class 1 keeps 3 and 5: mean 4, variance 2: t = 1 / sqrt(2.5/5 + 2/2) = 0.8165 */
  ss_ct_compute(s, 10, &l, &o);
  T(near(o.t[SS_CT_P90], 0.8165, 1e-3), "the crop keeps samples up to its limit, the same for both classes");
  /* tail: class 0 has none of 5, class 1 has 3 of 5: 0.6 / sqrt(0.3/5) = 2.4495 */
  T(near(o.t[SS_CT_TAIL], 2.4495, 1e-3), "the share above the limit");
  l.crop = 5; /* the same crop as the main one; class 0 has 5 of 5 below it, class 1 has 2 of 5: -0.6 / sqrt(0.3/5) */
  ss_ct_compute(s, 10, &l, &o);
  T(near(o.t[SS_CT_CROP], 0.8165, 1e-3) && near(o.kept, 0.7, 1e-9), "the main mean uses its own crop");
  T(near(o.t[SS_CT_SHARE], -2.4495, 1e-3), "the share below the crop");
  /* spread: squares about the mean, 4 1 0 1 4 (mean 2, variance 3.5) and 1 1 (mean 1, variance 0):
     t = -1 / sqrt(3.5/5) = -1.1952 */
  T(near(o.t[SS_CT_VAR], -1.1952, 1e-3), "the spread");
}

static double gauss(uint64_t *s) {
  double u = 0;
  for (unsigned i = 0; i < 12; i++) u += (double)(ss_ct_rand(s) >> 11) * 0x1p-53;
  return u - 6;
}

static void t_pilot(void) {
  static uint32_t s[20000];
  struct ss_ct_limits l;
  uint64_t r = 7;
  for (unsigned i = 0; i < 20000; i++) s[i] = i + 1000;
  T(ss_ct_pilot(s, 20000, 1, 100000000, &l) == 0 && l.p90 == 18999 && l.p99 == 20799, "the pilot's percentiles");
  /* Even noise: half of any shift survives any crop, and a crop at share s has spread 5773.5 x s, so the
     lowest candidate resolves best: 25%, 5,000 values. Their variance is 5000^2/12 = 2.0833e6;
     n = 2 x 2.0833e6 x (0.578 / 0.5)^2 / 0.25 = 22.27 million */
  T(l.crop == 5999, "the pilot's crop is the best candidate, and never below the 25th percentile");
  T(near(l.n, 22272800, 60000), "the sample size from the spread, the share and the shrink at that crop");
  ss_ct_pilot(s, 20000, 60000, 1000000, &l);
  T(l.n == 1000000, "never above the cap");
  for (unsigned i = 0; i < 20000; i++) s[i] = (uint32_t)(100000 + 100 * gauss(&r));
  ss_ct_pilot(s, 20000, 60000, 1000000, &l);
  T(l.n == 60000, "never below the floor");
}

static void t_null(void) {
  /* 1,000 comparisons with no difference: 7,000 statistics, about 0.05 false alarms expected */
  static uint32_t s[4000];
  struct ss_ct_limits l;
  struct ss_ct_stats o;
  uint64_t r = 11;
  unsigned hits = 0, wide = 0;
  double sum = 0, sq = 0;
  for (unsigned k = 0; k < 1000; k++) {
    for (unsigned i = 0; i < 4000; i++)
      s[i] = (uint32_t)(100000 + 300 * gauss(&r)) | (ss_ct_rand(&r) >> 63 ? SS_CT_CLASS : 0);
    ss_ct_pilot(s, 4000, 1, 10, &l);
    ss_ct_compute(s, 4000, &l, &o);
    for (unsigned i = 0; i < SS_CT_NSTAT; i++) hits += fabs(o.t[i]) >= SS_CT_T;
    wide += fabs(o.t[SS_CT_CROP]) > 1.96;
    sum += o.t[SS_CT_CROP];
    sq += o.t[SS_CT_CROP] * o.t[SS_CT_CROP];
  }
  printf("no difference, 1000 times: %u detections, %u beyond 1.96, sd %.3f\n", hits, wide, sqrt(sq / 1000 - sum * sum / 1e6));
  T(hits <= 1, "no more false alarms than the threshold predicts");
  T(wide >= 25 && wide <= 80, "about 1 in 20 beyond 1.96, as for a normal distribution");
}

/* bc2's kind of noise (run 571): 58% of the jobs near 192 us in two narrow peaks, 42% 89 us later.
   A job's group is drawn apart from its class, so nothing here depends on the class but `shift` ns
   and `move`, by which class 1 is slow more often: jobs of the second peak if positive, of the first if
   negative */
static void two_groups(uint32_t *s, unsigned n, double shift, double move, uint64_t *r) {
  for (unsigned i = 0; i < n; i++) {
    unsigned k = (unsigned)(ss_ct_rand(r) >> 63);
    double u = (double)(ss_ct_rand(r) >> 11) * 0x1p-53, v = 192200 + 300 * gauss(r);
    if (u >= 0.40) v = 196200 + 300 * gauss(r);
    if (u >= 0.58 - (k && move > 0 ? move : 0) || (k && u < -move)) v = 281600 + 7600 * gauss(r);
    s[i] = (uint32_t)(v + (k ? shift : 0)) | (k ? SS_CT_CLASS : 0);
  }
}

static void t_groups(void) {
  static uint32_t s[60000], q[20000];
  struct ss_ct_limits l, m;
  struct ss_ct_stats o;
  uint64_t r = 23;
  unsigned in = 0, low = 0, high = 0, odd = 0;
  double sum[2] = {0, 0};
  static const double shift[2] = {20, 100};
  for (unsigned k = 0; k < 20; k++) {
    two_groups(q, 20000, 0, 0, &r);
    ss_ct_pilot(q, 20000, 1, 100000000, &l);
    low += l.crop < 192200;
    high += l.crop > 200000;
    for (unsigned i = 0; i < 20000; i++) q[i] ^= SS_CT_CLASS;
    ss_ct_pilot(q, 20000, 1, 100000000, &m);
    odd += memcmp(&l, &m, sizeof l) != 0;
  }
  T(low == 0 && high == 0, "a fast and a slow group: the crop lands in the fast one, above its middle");
  T(odd == 0, "and doesn't depend on the classes");
  for (unsigned k = 0; k < 400; k++) { /* 60,000 jobs resolve about 30 ns, so this looks at size, not detection */
    double d = shift[k & 1];
    two_groups(s, 60000, d, 0, &r);
    ss_ct_compute(s, 60000, &l, &o);
    in += fabs(o.diff - d) <= o.ci99;
    sum[k & 1] += o.diff / 200;
  }
  printf("two groups: 20 ns came back as %.2f, 100 ns as %.2f; %u of 400 inside the 99%% interval\n", sum[0], sum[1], in);
  T(near(sum[0], 20, 1.5) && near(sum[1], 100, 1.5), "shifts of 20 and 100 ns come back at their size");
  T(in >= 388, "inside the 99% interval about 99 times in 100");
  T(o.resolve < 60 && o.resolve_all > 500, "fine below the crop, coarse over all jobs, and both are said");
  /* a leak that shifts neither group but makes class 1 slow more often. The crop lies between the fast
     group's two peaks, so which statistic sees it depends on the peak the jobs come from */
  two_groups(s, 60000, 0, -0.03, &r);
  ss_ct_compute(s, 60000, &l, &o);
  T(fabs(o.t[SS_CT_CROP]) < SS_CT_T && o.t[SS_CT_SHARE] <= -SS_CT_T, "jobs that move from below the crop to the slow group: the share finds it");
  two_groups(s, 60000, 0, 0.03, &r);
  ss_ct_compute(s, 60000, &l, &o);
  T(fabs(o.t[SS_CT_SHARE]) < SS_CT_T && o.t[SS_CT_ALL] >= SS_CT_T, "jobs that move from above the crop: the mean of all jobs finds it");
  /* a big shift against a narrow noise: the correction for 20 ns alone overstates it by half and more */
  for (unsigned i = 0; i < 60000; i++) {
    unsigned k = i & 1;
    s[i] = (uint32_t)(192000 + 30 * gauss(&r) + (k ? 100 : 0)) | (k ? SS_CT_CLASS : 0);
  }
  l.crop = 192150;
  ss_ct_compute(s, 60000, &l, &o);
  T(near(o.diff, 100, 3), "a shift of three times the noise comes back at its size too");
}

static void t_judge(void) {
  struct ss_ct_stats a = {.resolve = 10}, b = a, c = a, d = a, wide = {.resolve = 20.1};
  a.t[SS_CT_P90] = 4.6;
  b.t[SS_CT_P90] = -4.6;
  c.t[SS_CT_TAIL] = 9;
  T(ss_ct_judge(&d, NULL) == SS_CT_PASS, "nothing found, enough resolution: pass");
  T(ss_ct_judge(&wide, NULL) == SS_CT_INCONCLUSIVE, "nothing found, too little resolution: inconclusive");
  T(ss_ct_judge(&a, NULL) == SS_CT_REPEAT, "a detection asks for the repeat");
  T(ss_ct_judge(&a, &a) == SS_CT_LEAK, "the same detection twice: a leak");
  T(ss_ct_judge(&a, &d) == SS_CT_INCONCLUSIVE, "a clean repeat doesn't make it a pass");
  T(ss_ct_judge(&d, &a) == SS_CT_INCONCLUSIVE, "nor does a detection in the second run only");
  T(ss_ct_judge(&d, &wide) == SS_CT_INCONCLUSIVE, "nor a second run that could see too little");
  T(ss_ct_judge(&d, &d) == SS_CT_PASS, "two clean runs pass");
  T(ss_ct_judge(&a, &b) == SS_CT_INCONCLUSIVE, "nor does the opposite sign");
  T(ss_ct_judge(&a, &c) == SS_CT_INCONCLUSIVE, "nor another statistic");
}

static void t_known(void) {
  struct ss_ct_stats o = {.diff = 20, .ci99 = 4.5, .shrink = 0.7};
  o.t[SS_CT_CROP] = 11.5;
  T(ss_ct_known_ok(&o, 20), "known found at its size");
  o.diff = 20 * o.shrink;
  T(!ss_ct_known_ok(&o, 20), "known's size without the crop's correction is refused");
  o.diff = 24.6;
  T(!ss_ct_known_ok(&o, 20), "and one just outside the interval");
  o.diff = 20;
  o.t[SS_CT_CROP] = 4.4;
  o.t[SS_CT_P90] = 9;
  T(!ss_ct_known_ok(&o, 20), "and one that wasn't detected");
}

/* ---- comparisons on the fake card ---- */
static struct ss_ct_cfg cfg;
static int leak_cycles;  /* the fake engine adds this to job_cycles on a rejection */
static int wrong_key;    /* or answers a rejection with a wrong K, and a wrong count too */
static unsigned leak_ns; /* or takes this much longer, with normal counters */

/* ss_mlkem_prog_job with a memory: the pools hold few different jobs, and the model takes about 1 ms */
static size_t model(const uint8_t *q, size_t n, uint8_t *p) {
  static struct {
    size_t n, m;
    uint8_t q[SS_MAX_JOB_BYTES], p[SS_MAX_JOB_BYTES];
  } seen[64];
  static unsigned next;
  unsigned i = 0;
  while (i < 64 && !(seen[i].n == n && n > 8 && q[3] == seen[i].q[3] && memcmp(q + 8, seen[i].q + 8, n - 8) == 0)) i++;
  if (i == 64) {
    i = next++ % 64;
    seen[i].m = ss_mlkem_prog_job(q, n, seen[i].p);
    seen[i].n = n;
    memcpy(seen[i].q, q, n);
  }
  memcpy(p, seen[i].p, seen[i].m);
  memcpy(p + 4, q + 4, 4); /* the tag */
  return seen[i].m;
}

static size_t engine(const uint8_t *q, size_t n, uint8_t *p) {
  size_t m = model(q, n, p);
  uint8_t kbar[32];
  if (q[3] != SSMLKEM_OP_DECAPS || n != SSMLKEM_REQ_WORDS_DECAPS * 8u) return m;
  ss_shake256(kbar, 32, q + 8 + SS_DK_BYTES - 32, 32 + SS_CT_BYTES); /* J(z, c), FIPS 203 Algorithm 18 */
  if (memcmp(p + 16, kbar, 32) != 0) return m;
  p[12] = (uint8_t)(p[12] + leak_cycles + wrong_key);
  p[16] = (uint8_t)(p[16] ^ wrong_key);
  cfg.synth.extra += leak_ns;
  return m;
}

static struct ss_ct_result go(enum ss_ct_id id, void (*spoil)(struct ss_ct_set *)) {
  struct ss_ct_set *s = malloc(sizeof *s);
  struct ss_ct_result r;
  struct ss_fake *f = NULL;
  ss_ctx *c = ss_fake_open(1, 8, &f);
  memset(&r, 0, sizeof r);
  r.errors = 99;
  T(s && c, "a set and a fake card");
  if (!s || !c) return r;
  f->card.engine = engine;
  T(ss_ct_build(s, id, &cfg) == 0, "the inputs are built");
  if (spoil) spoil(s);
  ss_ct_run(c, s, &cfg, &r);
  ss_ct_print(s, &r);
  ss_ct_free(s);
  free(s);
  ss_close(c);
  free(r.s);
  r.s = NULL;
  return r;
}

static void other_key(struct ss_ct_set *s) { /* class 1 under another rho, and its word to match */
  s->word[1] += (uint64_t)3 << 32 | 3 << 8;
}

static void swap_keys(struct ss_ct_set *s) {
  uint8_t x[SS_EK_BYTES];
  memcpy(x, s->a[0], sizeof x);
  memcpy(s->a[0], s->a[1], sizeof x);
  memcpy(s->a[1], x, sizeof x);
}

static void third_key(struct ss_ct_set *s) { s->word[1] += (uint64_t)1 << 32 | 1 << 8; }

static unsigned long found; /* sweep's findings */
static unsigned long sweep(void) {
  struct ss_fake *f = NULL;
  ss_ctx *c = ss_fake_open(1, 8, &f);
  unsigned long jobs = 0, bad;
  if (!c) return 99;
  f->card.engine = engine;
  bad = ss_ct_sweep(c, 2, cfg.seed, &jobs, &found);
  T(jobs == 46, "23 jobs a round");
  ss_close(c);
  return bad;
}

static void t_clean(const char *dir, uint64_t seed) {
  struct ss_ct_result r, back;
  enum ss_ct_id id;
  char path[512];
  ss_ct_defaults(&cfg, 1);
  cfg.seed = seed;
  T(sweep() == 0, "the sweep passes on a good engine");
  cfg.out = dir;
  r = go(SS_CT_AA, NULL);
  T(r.errors == 0 && r.verdict == SS_CT_PASS, "aa passes");
  snprintf(path, sizeof path, "%s/ct-aa.raw", dir);
  T(ss_ct_load(path, &id, &back) == 0 && id == SS_CT_AA && back.n == r.n && back.seed == seed &&
        memcmp(back.st.t, r.st.t, sizeof r.st.t) == 0,
    "the samples read back give the same t and seed");
  free(back.s);
  cfg.out = NULL;
  r = go(SS_CT_DEC, NULL);
  T(r.errors == 0 && r.verdict == SS_CT_PASS, "dec passes");
  r = go(SS_CT_ENC, NULL);
  T(r.errors == 0 && r.verdict == SS_CT_PASS, "enc passes");
  r = go(SS_CT_NEXT, NULL);
  T(r.errors == 0 && r.verdict == SS_CT_PASS, "next passes behind one job");
  cfg.load = 7;
  r = go(SS_CT_NEXT, NULL);
  T(r.errors == 0 && r.verdict == SS_CT_PASS, "next passes behind seven, as on a cluster of eight");
  cfg.load = 1;
  r = go(SS_CT_KNOWN, NULL);
  T(r.errors == 0 && r.st.t[SS_CT_CROP] >= SS_CT_T, "known is found, at its size");
  r = go(SS_CT_INJECT, NULL);
  T(r.errors == 0 && r.st.t[SS_CT_CROP] >= SS_CT_T, "inject is found");

  cfg.synth.burst = 300;
  r = go(SS_CT_AA, NULL);
  T(r.errors == 0 && r.st.sd >= 0.85 && r.st.sd <= 1.15, "bursts of noise: aa passes, and relabelling agrees");
  cfg.synth.burst = 0;
  cfg.synth.odd = 50;
  r = go(SS_CT_AA, NULL);
  T(r.errors == 0, "every second job 50 ns slower: the coin flip spreads it over both classes");
  cfg.synth.odd = 0;
  cfg.synth.slow = 0.42;
  r = go(SS_CT_AA, NULL);
  T(r.errors == 0 && r.verdict == SS_CT_PASS && r.st.kept < 0.6, "a slow group like bc2's: aa passes, on the fast group");
  r = go(SS_CT_DEC, NULL);
  T(r.errors == 0 && r.verdict == SS_CT_PASS, "and dec");
  r = go(SS_CT_KNOWN, NULL);
  T(r.errors == 0 && r.detected, "and known is found, at its size");
  cfg.synth.slow = 0;
}

static void t_spoiled(uint64_t seed) {
  struct ss_ct_result r;
  unsigned long bad;
  ss_ct_defaults(&cfg, 1);
  cfg.seed = seed;
  printf("the runs below are meant to fail, or not to pass; CHECK FAILED lines from them are expected\n");
  leak_ns = 50;
  T(sweep() == 0, "a delay outside the counters: the sweep can't see it");
  r = go(SS_CT_DEC, NULL);
  T(r.errors == 1 && r.verdict == SS_CT_REPEAT, "a delay outside the counters: dec finds it");
  r = go(SS_CT_NEXT, NULL);
  T(r.verdict == SS_CT_REPEAT, "a rejection that delays the job behind it: next finds it");
  leak_ns = 0;
  leak_cycles = 1;
  bad = sweep();
  T(bad > 0 && found == bad, "one cycle more in job_cycles on a rejection: the sweep reports possible leaks");
  r = go(SS_CT_DEC, NULL);
  T(r.errors == 1 && r.n == 0 && r.finding, "and so does dec, on the counters");
  leak_cycles = 0;
  wrong_key = 1;
  bad = sweep();
  T(bad > 0 && found == 0, "a wrong answer is an error, not a leak: sweep");
  r = go(SS_CT_DEC, NULL);
  T(r.errors == 1 && r.n == 0 && !r.finding, "and dec");
  wrong_key = 0;
  cfg.synth.sigma = 3000;
  r = go(SS_CT_DEC, NULL);
  T(r.errors == 0 && r.verdict == SS_CT_INCONCLUSIVE, "too much noise is inconclusive, not a pass");
  r = go(SS_CT_AA, NULL);
  T(r.errors == 1, "and aa then fails as a control");
  r = go(SS_CT_KNOWN, NULL);
  T(r.errors == 1, "a delay that drowns in noise is a missed control");
  cfg.synth.sigma = 30;
  for (unsigned i = SS_CT_AA; i <= SS_CT_NEXT; i++) {
    r = go((enum ss_ct_id)i, other_key);
    T(r.errors == 1 && r.jobs == 0 && !r.finding, "classes with different public sampling are refused");
  }
  r = go(SS_CT_KNOWN, swap_keys);
  T(r.errors == 1 && r.n == 0 && !r.finding, "known with its keys swapped fails, as a setup fault");
  r = go(SS_CT_KNOWN, third_key);
  T(r.errors == 1 && r.n == 0, "known with a third value fails");
}

int main(int argc, char **argv) {
  const char *part = argc == 4 ? argv[1] : "";
  uint64_t seed = argc == 4 ? strtoull(argv[3], NULL, 0) : 0;
  if (!strcmp(part, "stats")) {
    t_cycles();
    t_worked();
    t_pilot();
    t_null();
    t_groups();
    t_judge();
    t_known();
  } else if (!strcmp(part, "clean")) {
    t_clean(argv[2], seed);
  } else if (!strcmp(part, "spoiled")) {
    t_spoiled(seed);
  } else {
    fprintf(stderr, "usage: ss-ct-test stats|clean|spoiled <dir> <seed>\n");
    return 2;
  }
  printf("CT_RESULT part=%s checks=%lu errors=%lu\n", part, t.checks, t.errors);
  return t.errors || t.checks == 0;
}
