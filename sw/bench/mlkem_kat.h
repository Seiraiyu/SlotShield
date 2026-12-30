/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* mlkem_kat.h: the core of ssmlkem-kat (design 1738, "On the kit"; plan 5.C): ML-KEM-768 jobs
   through ss 4's rings (ssdma.h), checked three ways: against NIST's or the golden model's answer,
   word for word against the engine's program run in C (ss_mlkem_prog_job: header, tag, status, both
   cycle counters, outputs), and for constant time from the card's own counters. It doesn't use ss 6's
   library or driver, so a bug there can't hide one here. */
#ifndef MLKEM_KAT_H
#define MLKEM_KAT_H

#include <stddef.h>
#include <stdint.h>

#include "ssdma.h"

#define KAT_BATCH 64u        /* jobs posted together, so the engine runs them back to back */
#define KAT_BUF 4096u        /* one buffer: the longest request is 3496 bytes, response 3600 */
#define KAT_ARENA_MIN 0x100000u
#define KAT_NIST_CASES 167u  /* 25 + 50 + 52 + 20 + 20 (verif/kat/vectors/VENDOR.md) */

struct kat_job {
  const char *what;      /* for messages */
  unsigned long id;      /* NIST's tcId, or the chain number */
  unsigned op;           /* SSMLKEM_OP_* */
  uint8_t status;        /* the status the answer must carry */
  size_t req_len;
  uint8_t req[KAT_BUF];  /* the request packet; kat_batch writes the tag */
  size_t want_len;       /* bytes of want[], 0 when the job has no output to know */
  uint8_t want[KAT_BUF]; /* the output NIST or the golden model gives */
};

struct kat_run {
  struct ssdma_dev d;
  struct ssdma_ring h, c;
  unsigned timeout_ms;
  uint64_t id;             /* BAR0 ID as read */
  uint32_t tag;
  uint32_t lo[6], hi[6];   /* the lowest and highest job_cycles by op; 0 = not seen yet */
  uint64_t cases, checks, errors;
  uint64_t resets, hits;   /* kat_resets: resets made, and those that found the card in the state meant */
  char first[256];
};

void kat_note(struct kat_run *r, const char *msg);
int kat_setup(struct kat_run *r); /* ID (exactly SSPC v3), soft reset, rings, enable; 0 or -1 */
void kat_req(struct kat_job *j, unsigned op, const uint8_t *a, size_t an, const uint8_t *b, size_t bn);
int kat_batch(struct kat_run *r, struct kat_job *j, unsigned n); /* 0 when every answer came back */
int kat_nist(struct kat_run *r, const char *dir);
int kat_chains(struct kat_run *r, unsigned long n, uint64_t seed);
int kat_red(struct kat_run *r, uint64_t seed);
int kat_resets(struct kat_run *r, unsigned long n, uint64_t seed); /* n rounds of 8 soft resets mid-job */

#endif
