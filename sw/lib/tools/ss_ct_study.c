/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss-ct-study: what a comparison's saved samples say about the noise and about our own statistics
   (design 1827, revision of 2026-12-30). It repeats the figures in docs/hw/runs/ from a ct-*.raw file.
   It never compares the file's two classes, and gives no verdict: ct-judge does that.
     ss-ct-study F.raw shape          the two groups, drift, and how a job depends on the one before
     ss-ct-study F.raw crops          the crop 100 pilots of 20,000 jobs would pick, and what it resolves
     ss-ct-study F.raw size D TRIALS  fresh coin flips, D ns added to class 1: is it found, and at its size?
   No card. Each trial takes a pilot's crop and sample size as ss_ct_run does. */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ss_ct_stats.h"

#define PILOT 20000u
#define SLOW 230000u /* ns, between bc2's two groups */

static uint32_t *v; /* the samples without their class */
static size_t n;

static int cmp_u32(const void *a, const void *b) {
  uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b;
  return x < y ? -1 : x > y;
}

static int load(const char *path) { /* the header of ss_ct.c: 48 bytes, the count at 20. Any version */
  uint8_t h[48];
  uint32_t m = 0;
  FILE *f = fopen(path, "rb");
  int ok = f && fread(h, sizeof h, 1, f) == 1 && memcmp(h, "SSCT", 4) == 0;
  if (ok) memcpy(&m, h + 20, 4);
  n = m;
  ok = ok && n >= 100 * PILOT && (v = malloc(n * sizeof *v)) && fread(v, sizeof *v, n, f) == n;
  if (f) fclose(f);
  for (size_t i = 0; ok && i < n; i++) v[i] = SS_CT_NS(v[i]);
  return ok ? 0 : -1;
}

static double us(const uint32_t *s, size_t k, unsigned permille) { return s[(k - 1) * permille / 1000] / 1e3; }

static void group(const char *name, const uint32_t *s, size_t k) {
  if (k) printf("%s: share %.3f p10 %.1f median %.1f p90 %.1f us\n", name, (double)k / (double)n, us(s, k, 100), us(s, k, 500), us(s, k, 900));
}

static int shape(void) {
  uint32_t *s = malloc(n * sizeof *s);
  size_t fast = 0, after[2] = {0, 0}, both[2] = {0, 0};
  double m = 0, q = 0;
  static const size_t lag[4] = {1, 2, 10, 100};
  if (!s) return -1;
  memcpy(s, v, n * sizeof *s);
  qsort(s, n, sizeof *s, cmp_u32);
  while (fast < n && s[fast] < SLOW) fast++;
  group("all", s, n);
  group("fast", s, fast);
  group("slow", s + fast, n - fast);
  for (size_t i = 1; i < n; i++) {
    after[v[i - 1] >= SLOW]++;
    both[v[i - 1] >= SLOW] += v[i] >= SLOW;
  }
  printf("slow after a fast job %.3f, after a slow one %.3f\n", (double)both[0] / (double)after[0], (double)both[1] / (double)after[1]);
  for (size_t i = 0; i < n; i++) m += v[i] / (double)n;
  for (size_t i = 0; i < n; i++) q += (v[i] - m) * (v[i] - m);
  for (unsigned k = 0; k < 4; k++) {
    double c = 0;
    for (size_t i = lag[k]; i < n; i++) c += (v[i] - m) * (v[i - lag[k]] - m);
    printf("correlation with the job %zu before: %.3f\n", lag[k], c / q);
  }
  for (size_t b = 0; b < 10; b++) {
    memcpy(s, v + b * (n / 10), n / 10 * sizeof *s);
    qsort(s, n / 10, sizeof *s, cmp_u32);
    printf("block %zu: p10 %.1f median %.1f p90 %.1f us\n", b, us(s, n / 10, 100), us(s, n / 10, 500), us(s, n / 10, 900));
  }
  free(s);
  return 0;
}

/* Random classes on k samples from `from` on, wrapping, with d ns added to class 1 */
static void flip(uint32_t *s, size_t k, size_t from, int d, uint64_t *seed) {
  uint64_t bits = 0;
  for (size_t i = 0; i < k; i++) {
    if (i % 64 == 0) bits = ss_ct_rand(seed);
    s[i] = v[(from + i) % n];
    if (bits & 1) s[i] = (uint32_t)((int64_t)s[i] + d) | SS_CT_CLASS;
    bits >>= 1;
  }
}

static int crops(void) {
  uint32_t *s = malloc(n * sizeof *s);
  uint64_t seed = 1;
  double lo[3] = {1e18, 1e18, 1e18}, hi[3] = {0, 0, 0};
  uint32_t a = ~0u, b = 0, na = ~0u, nb = 0;
  if (!s) return -1;
  flip(s, n, 0, 0, &seed);
  for (unsigned p = 0; p < 100; p++) {
    struct ss_ct_limits l;
    struct ss_ct_stats o;
    double x[3];
    if (ss_ct_pilot(v + p * PILOT, PILOT, SS_CT_NMIN, SS_CT_NMAX, &l)) return -1;
    if (l.crop < a) a = l.crop;
    if (l.crop > b) b = l.crop;
    if (l.n < na) na = l.n;
    if (l.n > nb) nb = l.n;
    if (p % 5) continue; /* 20 of them on all samples, scaled to the planned number of jobs */
    ss_ct_compute(s, n, &l, &o);
    x[0] = o.resolve * sqrt((double)n / 2 / l.n);
    x[1] = o.kept;
    x[2] = o.resolve_all * sqrt((double)n / 2 / l.n);
    for (unsigned i = 0; i < 3; i++) {
      if (x[i] < lo[i]) lo[i] = x[i];
      if (x[i] > hi[i]) hi[i] = x[i];
    }
  }
  printf("100 pilots: crop %.1f to %.1f us, %u to %u jobs per class\n", a / 1e3, b / 1e3, na, nb);
  printf("20 of them: share kept %.3f to %.3f; resolves %.1f to %.1f ns below the crop, %.0f to %.0f ns over all jobs\n",
         lo[1], hi[1], lo[0], hi[0], lo[2], hi[2]);
  free(s);
  return 0;
}

static int size(int d, unsigned trials) {
  uint32_t *s = malloc(n * sizeof *s);
  uint64_t seed = 1000003u * (uint64_t)(d + 1000);
  unsigned found = 0, in = 0, once = 0, other = 0;
  double sum = 0, sq = 0, ci = 0;
  if (!s || trials < 2) return -1;
  for (unsigned t = 0; t < trials; t++) {
    struct ss_ct_limits l;
    struct ss_ct_stats o;
    size_t from = ss_ct_rand(&seed) % n;
    if (ss_ct_pilot(v + t % 100 * PILOT, PILOT, SS_CT_NMIN, SS_CT_NMAX, &l) || 2 * (size_t)l.n > n) return -1;
    flip(s, 2 * (size_t)l.n, from, d, &seed);
    ss_ct_compute(s, 2 * (size_t)l.n, &l, &o);
    found += fabs(o.t[SS_CT_CROP]) >= SS_CT_T;
    for (unsigned i = 0; i < SS_CT_NSTAT; i++) other += i != SS_CT_CROP && fabs(o.t[i]) >= SS_CT_T;
    in += fabs(o.diff - d) <= o.ci99;
    /* the same with the correction for 20 ns alone, as before the revision: t x se / shrink, 2.576 x se / shrink */
    once += fabs(o.t[SS_CT_CROP] * o.resolve / SS_CT_POWER - d) <= 2.576 * o.resolve / SS_CT_POWER;
    sum += o.diff;
    sq += o.diff * o.diff;
    ci += o.ci99 / trials;
  }
  printf("size %d ns, %u trials: found %u, by the other six statistics %u; mean %.2f sd %.2f; inside the 99%% interval %u (%.2f%%), half-width %.2f ns; corrected once %u\n",
         d, trials, found, other, sum / trials, sqrt((sq - sum * sum / trials) / (trials - 1)), in, 100.0 * in / trials, ci, once);
  free(s);
  return 0;
}

int main(int argc, char **argv) {
  int r = -1;
  if (argc < 3 || (strcmp(argv[2], "size") == 0) != (argc == 5)) {
    fprintf(stderr, "usage: ss-ct-study F.raw shape | crops | size D TRIALS\n");
    return 2;
  }
  if (load(argv[1])) {
    fprintf(stderr, "ss-ct-study: %s isn't a capture with at least %u samples\n", argv[1], 100 * PILOT);
    return 1;
  }
  if (!strcmp(argv[2], "shape")) r = shape();
  else if (!strcmp(argv[2], "crops")) r = crops();
  else if (!strcmp(argv[2], "size")) r = size(atoi(argv[3]), (unsigned)strtoul(argv[4], NULL, 0));
  free(v);
  return r ? 1 : 0;
}
