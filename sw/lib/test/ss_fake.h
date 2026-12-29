/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_fake.h: the ring core (sw/driver/ss_ring.c) running in-process against sw/bench's card fake,
   with SUBMIT and REAP as the driver does them (design 1765, "The library"; plan 6.A Task 10).
   engine = 1 makes the card answer each job as ss 5's engine does (verif/mlkem/prog). Verification
   only: built into the tests and slotshield-tool, never into libslotshield. */
#ifndef SS_FAKE_H
#define SS_FAKE_H

#include <stddef.h>
#include <stdint.h>

#include "ss_ring.h"
#include "ssdma_fake.h"
#include "slotshield.h"
#include "uapi/slotshield.h"

struct ss_fake {
  struct ssdma_fake card; /* knobs: card.stall, card.halt, card.tagflip, card.corrupt */
  struct ssdma_dev dev;
  struct ss_ring ring;
  struct ss_ring_plat plat;
  struct ss_ring_mem mem;
  struct ss_ring_job *jobs;
  uint8_t **buf[2];
  uint64_t *bus[2];
  struct ss_cpl *q; /* finished, not yet reaped: q[qh..qt) */
  size_t qh, qt, qcap;
  int late;          /* knob (plan 6.D): a stuck card writes one last answer just before its DMA ends */
  unsigned dma_offs; /* how often the core ended the card's DMA */
  int image; /* what ss_ring_probe_image found */
};

int ss_fake_init(struct ss_fake *f, int engine, unsigned log2, uint64_t timeout_ns);
void ss_fake_free(struct ss_fake *f);
/* The driver's SUBMIT: accepted (0..n), or -EINVAL/-ENODEV if the first job can't go */
int ss_fake_submit(struct ss_fake *f, const struct ss_job *jobs, unsigned n);
/* The driver's REAP without waiting: completions written (0..max), or -ENODEV once dead and empty */
int ss_fake_reap(struct ss_fake *f, struct ss_cpl *out, unsigned max);

/* A library context over a new fake card (engine 0: loopback, 1: ML-KEM engine). *out, if not NULL,
   gets the fake so a test can turn its knobs. ss_close frees both. */
ss_ctx *ss_fake_open(int engine, unsigned log2, struct ss_fake **out);

#endif
