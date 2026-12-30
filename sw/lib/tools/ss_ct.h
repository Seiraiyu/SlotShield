/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_ct.h: ss CT's timing harness (design 1827). Two parts:
     ss_ct_sweep   jobs with specially structured secrets; every answer, counters included, must
                   equal the engine model's. Exact, no statistics.
     ss_ct_run     one comparison: two classes of secrets in random order, each job timed around the
                   public library call, judged by ss_ct_stats.
   ss_ct_run reaches the card through a probe: a library backend that passes every call on to the real
   context and looks at the answers on the way back. So the public call is what is timed, and the card's
   counters, which the library drops, can still be checked. Used by slotshield-tool and ss-ct-test. */
#ifndef SS_CT_H
#define SS_CT_H

#include <stdint.h>

#include "slotshield.h"
#include "ss_ct_stats.h"

#define SS_CT_POOL 1024u /* inputs per class */

enum ss_ct_id { SS_CT_AA, SS_CT_DEC, SS_CT_ENC, SS_CT_NEXT, SS_CT_KNOWN, SS_CT_INJECT, SS_CT_NID };

/* The fake card's clock (design 1827, "Verifying the harness on Subaya"): the C model behind it isn't
   constant-time, so its jobs get job_cycles at 10 ns plus made-up noise instead of a real time. */
struct ss_ct_synth {
  int on;
  double sigma;    /* ns, roughly Gaussian */
  double burst;    /* ns: every 500 jobs a new offset of up to this much */
  double odd;      /* ns: every second job is this much slower */
  double slow;     /* share of jobs that take 89 us longer, as on bc2 with interrupts (run 571) */
  uint64_t extra;  /* a fake engine adds a delay its counters don't show; read and cleared per job */
};

struct ss_ct_cfg {
  uint32_t pool, pilot, nmin, nmax; /* jobs; nmin and nmax per class */
  unsigned load;                    /* NEXT: jobs put in front of the timed one */
  double clk_mhz;                   /* the engine's clock, to turn KNOWN's cycles into ns */
  uint64_t seed;
  const char *out;                  /* a directory for the captures, or NULL */
  struct ss_ct_synth synth;
};

/* One comparison's inputs. The key a[] is dk or ek; b[c] is a pool of ciphertexts or seeds m. */
struct ss_ct_set {
  enum ss_ct_id id;
  unsigned op;
  uint32_t a_len, b_len, pool;
  uint8_t a[2][SS_DK_BYTES];
  uint8_t *b[2];        /* pool * b_len each */
  uint8_t *k[2];        /* pool * 32: the K the card must answer */
  uint8_t *honest[2];   /* pool * 32: the K of the untampered job; K differs from it on a rejection */
  uint8_t *fixed;       /* NEXT: the timed job's ciphertext, then its K */
  uint64_t word[2];     /* the answer's status and cycle counters, predicted from op and rho */
  uint32_t known_cycles;
};

struct ss_ct_result {
  struct ss_ct_limits lim;
  struct ss_ct_stats st;
  enum ss_ct_verdict verdict;
  unsigned long jobs, errors; /* errors: wrong answers or counters, or a control that failed */
  int detected;               /* known and inject: the control's own outcome, whatever else went wrong */
  int finding;                /* a right answer in the wrong number of cycles: a possible timing leak */
  uint64_t seed;              /* what the coin flips and the secrets came from */
  unsigned load;              /* the run's own options: see struct ss_ct_cfg */
  double clk_mhz;
  uint32_t *s;                /* the samples, in order; the caller frees them */
  size_t n;
};

extern const char *const ss_ct_names[SS_CT_NID];
void ss_ct_defaults(struct ss_ct_cfg *g, int fake);
int ss_ct_build(struct ss_ct_set *t, enum ss_ct_id id, const struct ss_ct_cfg *g);
void ss_ct_free(struct ss_ct_set *t);
/* Runs t on the card behind c. 0, or -1 when the run stopped early (counted in r->errors) */
int ss_ct_run(ss_ctx *c, const struct ss_ct_set *t, struct ss_ct_cfg *g, struct ss_ct_result *r);
/* Prints the SSLIB_RESULT line and returns its errors */
unsigned long ss_ct_print(const struct ss_ct_set *t, const struct ss_ct_result *r);
/* A run's samples as written by ss_ct_run, for ct-judge. 0 or -1 */
int ss_ct_load(const char *path, enum ss_ct_id *id, struct ss_ct_result *r);
/* rounds x 23 structured jobs (16 rounds in the design). Errors; *findings of them are right answers
   in the wrong number of cycles */
unsigned long ss_ct_sweep(ss_ctx *c, unsigned rounds, uint64_t seed, unsigned long *jobs, unsigned long *findings);

#endif
