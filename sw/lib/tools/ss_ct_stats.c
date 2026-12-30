/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_ct_stats.c: see ss_ct_stats.h. */
#include "ss_ct_stats.h"

#include <math.h>
#include <stdlib.h>

struct acc { /* one class's running count, sum and sum of squares, about a common offset */
  double n, s, q;
};

static void add(struct acc *a, double x) {
  a->n += 1;
  a->s += x;
  a->q += x * x;
}

/* Welch's t of class 1 minus class 0; *diff and *se if not NULL. 0 when it isn't defined */
static double welch(const struct acc a[2], double *diff, double *se) {
  double m0, m1, v0, v1, e;
  if (diff) *diff = 0;
  if (se) *se = 0;
  if (a[0].n < 2 || a[1].n < 2) return 0;
  m0 = a[0].s / a[0].n;
  m1 = a[1].s / a[1].n;
  v0 = (a[0].q - a[0].n * m0 * m0) / (a[0].n - 1);
  v1 = (a[1].q - a[1].n * m1 * m1) / (a[1].n - 1);
  e = sqrt(v0 / a[0].n + v1 / a[1].n);
  if (diff) *diff = m1 - m0;
  if (se) *se = e;
  return e > 0 ? (m1 - m0) / e : 0;
}

uint64_t ss_ct_rand(uint64_t *s) {
  uint64_t z = (*s += 0x9e3779b97f4a7c15u);
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9u;
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebu;
  return z ^ (z >> 31);
}

static int cmp_u32(const void *a, const void *b) {
  uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b;
  return x < y ? -1 : x > y;
}

int ss_ct_pilot(const uint32_t *s, size_t n, uint32_t nmin, uint32_t nmax, struct ss_ct_limits *l) {
  uint32_t *v;
  struct acc a = {0, 0, 0};
  double m, var, want;
  if (n < 100 || !(v = malloc(n * sizeof *v))) return -1;
  for (size_t i = 0; i < n; i++) v[i] = SS_CT_NS(s[i]);
  qsort(v, n, sizeof *v, cmp_u32);
  l->p90 = v[n * 90 / 100 - 1];
  l->p99 = v[n * 99 / 100 - 1];
  l->crop = l->p90;
  for (size_t i = 0; i < n && v[i] <= l->p90; i++) add(&a, (double)v[i] - v[0]);
  free(v);
  m = a.s / a.n;
  var = (a.q - a.n * m * m) / (a.n - 1);
  want = 2 * var * (SS_CT_POWER / SS_CT_CYCLE_NS) * (SS_CT_POWER / SS_CT_CYCLE_NS);
  l->n = want >= nmax ? nmax : want <= nmin ? nmin : (uint32_t)ceil(want);
  return 0;
}

void ss_ct_compute(const uint32_t *s, size_t n, const struct ss_ct_limits *l, struct ss_ct_stats *o) {
  struct acc all[2] = {{0, 0, 0}, {0, 0, 0}}, p99[2] = {{0, 0, 0}, {0, 0, 0}}, p90[2] = {{0, 0, 0}, {0, 0, 0}};
  struct acc var[2] = {{0, 0, 0}, {0, 0, 0}}, tail[2] = {{0, 0, 0}, {0, 0, 0}};
  struct acc here = {0, 0, 0}, moved = {0, 0, 0};
  double diff, se, off = l->p90, m[2];
  for (size_t i = 0; i < n; i++) {
    unsigned c = s[i] >> 31;
    uint32_t v = SS_CT_NS(s[i]);
    double x = (double)v - off; /* a common offset keeps the squares small */
    add(&all[c], x);
    add(&tail[c], v > l->p99);
    if (v <= l->p99) add(&p99[c], x);
    if (v <= l->p90) add(&p90[c], x);
    /* the crop's effect on a real shift: move every job by KNOWN's 20 ns, crop again. Both classes
       together, so this looks at no class */
    if (v <= l->p90) add(&here, x);
    if (v + SS_CT_RESOLVE_NS <= l->p90) add(&moved, x + SS_CT_RESOLVE_NS);
  }
  for (unsigned c = 0; c < 2; c++) m[c] = p99[c].n > 0 ? p99[c].s / p99[c].n : 0;
  for (size_t i = 0; i < n; i++) {
    unsigned c = s[i] >> 31;
    double x = (double)SS_CT_NS(s[i]) - off - m[c];
    if (SS_CT_NS(s[i]) <= l->p99) add(&var[c], x * x);
  }
  o->t[SS_CT_ALL] = welch(all, NULL, NULL);
  o->t[SS_CT_P99] = welch(p99, NULL, NULL);
  o->t[SS_CT_VAR] = welch(var, NULL, NULL);
  o->t[SS_CT_TAIL] = welch(tail, NULL, NULL);
  o->t[SS_CT_P90] = welch(p90, &diff, &se);
  o->shrink = here.n > 0 && moved.n > 0 ? (moved.s / moved.n - here.s / here.n) / SS_CT_RESOLVE_NS : 0;
  if (o->shrink < 0.05 || se <= 0) { /* nothing left of a shift, or no spread: we can't see anything */
    o->diff = diff;
    o->ci99 = o->resolve = 1e9;
  } else {
    o->diff = diff / o->shrink;
    o->ci99 = 2.576 * se / o->shrink;
    o->resolve = SS_CT_POWER * se / o->shrink;
  }
  o->sd = 0;
  o->t[SS_CT_CROP] = o->t[SS_CT_SHARE] = o->resolve_all = o->kept = 0;
}

double ss_ct_relabel(const uint32_t *s, size_t n, const struct ss_ct_limits *l, unsigned times, uint64_t seed) {
  struct acc ts = {0, 0, 0};
  for (unsigned k = 0; k < times; k++) {
    struct acc a[2] = {{0, 0, 0}, {0, 0, 0}};
    uint64_t bits = 0;
    for (size_t i = 0; i < n; i++) {
      if (i % 64 == 0) bits = ss_ct_rand(&seed);
      if (SS_CT_NS(s[i]) <= l->p90) add(&a[bits & 1], (double)SS_CT_NS(s[i]) - l->p90);
      bits >>= 1;
    }
    add(&ts, welch(a, NULL, NULL));
  }
  return times < 2 ? 0 : sqrt((ts.q - ts.s * ts.s / ts.n) / (ts.n - 1));
}

enum ss_ct_verdict ss_ct_judge(const struct ss_ct_stats *first, const struct ss_ct_stats *second) {
  int found = 0; /* in either run: the order of the two must not matter */
  for (int i = 0; i < SS_CT_NSTAT; i++) {
    int f = fabs(first->t[i]) >= SS_CT_T, s = second && fabs(second->t[i]) >= SS_CT_T;
    if (f && s && (first->t[i] > 0) == (second->t[i] > 0)) return SS_CT_LEAK;
    found |= f || s;
  }
  if (found) return second ? SS_CT_INCONCLUSIVE : SS_CT_REPEAT;
  if (second && second->resolve > SS_CT_RESOLVE_NS) return SS_CT_INCONCLUSIVE;
  return first->resolve <= SS_CT_RESOLVE_NS ? SS_CT_PASS : SS_CT_INCONCLUSIVE;
}

int ss_ct_known_ok(const struct ss_ct_stats *o, double true_ns) {
  return o->t[SS_CT_P90] >= SS_CT_T && fabs(o->diff - true_ns) <= o->ci99;
}

const char *ss_ct_verdict_name(enum ss_ct_verdict v) {
  static const char *const name[] = {"pass", "repeat", "inconclusive", "leak"};
  return name[v];
}
