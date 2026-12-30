/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_ct_stats.h: the statistics of ss CT's timing test (design 1827, "The statistical method").
   Pure functions on recorded samples: no card, no clock, no output. A sample is one timed job:
   bits 30:0 are nanoseconds, bit 31 is the job's class. */
#ifndef SS_CT_STATS_H
#define SS_CT_STATS_H

#include <stddef.h>
#include <stdint.h>

#define SS_CT_CLASS 0x80000000u
#define SS_CT_NS(s) ((s) & 0x7fffffffu)
#define SS_CT_T 4.5             /* |t| from here on is a detection: about 7 in a million by chance */
#define SS_CT_POWER 5.78        /* 4.5 + 1.28: a shift of this many standard errors is found 9 times in 10 */
#define SS_CT_CYCLE_NS 10.0     /* the sample size aims at one engine cycle at 100 MHz */
#define SS_CT_RESOLVE_NS 20.0   /* a pass must be able to see this much: KNOWN's two cycles */
#define SS_CT_FLOOR 25          /* the pilot's crop is never below this percentile */
#define SS_CT_SURVIVE 0.05       /* a crop that lets less of a shift through than this shows nothing */
#define SS_CT_NMIN 60000u
#define SS_CT_NMAX 1000000u

/* the mean of all jobs, below p99, below p90; the spread below p99; the share above p99; and the main
   one, the mean below the crop the pilot picked, with the share of jobs below that crop */
enum { SS_CT_ALL, SS_CT_P99, SS_CT_P90, SS_CT_VAR, SS_CT_TAIL, SS_CT_CROP, SS_CT_SHARE, SS_CT_NSTAT };

/* What the pilot fixes, class unseen: crop limits (kept: ns <= limit) and jobs per class */
struct ss_ct_limits {
  uint32_t p90, p99, crop, n;
};

struct ss_ct_stats {
  double t[SS_CT_NSTAT]; /* positive: class 1 is slower, more spread, or more often above
                            p99, or below the crop */
  double diff, ci99;     /* mean difference below the crop and its 99% half-width, ns; both corrected for
                            the crop at the measured size */
  double resolve;        /* the difference found 9 times in 10, over shrink, ns */
  double shrink;         /* how much of a 20 ns shift survives the crop */
  double resolve_all;    /* the same as resolve for the mean of all jobs, which needs no correction */
  double kept;           /* the share of jobs below the crop, 0 to 1 */
  double sd;             /* standard deviation of the relabelled main t (ss_ct_relabel), else 0 */
};

enum ss_ct_verdict { SS_CT_PASS, SS_CT_REPEAT, SS_CT_INCONCLUSIVE, SS_CT_LEAK };

uint64_t ss_ct_rand(uint64_t *s); /* splitmix64: coin flips and noise, not cryptography */
int ss_ct_pilot(const uint32_t *s, size_t n, uint32_t nmin, uint32_t nmax, struct ss_ct_limits *l);
void ss_ct_compute(const uint32_t *s, size_t n, const struct ss_ct_limits *l, struct ss_ct_stats *o);
/* The standard deviation of the main t over `times` random relabellings of the same samples */
double ss_ct_relabel(const uint32_t *s, size_t n, const struct ss_ct_limits *l, unsigned times, uint64_t seed);
/* One run (second NULL): PASS, INCONCLUSIVE, or REPEAT when anything was detected. With its one
   repeat: LEAK if the same statistic was detected in both with the same sign, else INCONCLUSIVE.
   A comparison with a detection in either run never passes, and the order of the runs doesn't matter. */
enum ss_ct_verdict ss_ct_judge(const struct ss_ct_stats *first, const struct ss_ct_stats *second);
/* KNOWN's duty: found, and at its true size to within its own 99% interval. At the planned sample size
   that is about 4.5 ns of 20. By chance alone it fails 1 run in 100 */
int ss_ct_known_ok(const struct ss_ct_stats *o, double true_ns);
const char *ss_ct_verdict_name(enum ss_ct_verdict v);

#endif
