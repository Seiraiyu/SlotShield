/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ssdma_fake.h: an in-memory model of the card, for the unit tests and ssdma-loop --fake (plan 4.B
   decision 9). It keeps design 1670's register map and ring rules -- status words, EOP, the ERR codes
   and halts, soft reset, ring registers dropped while enabled, the 4 KiB alias -- and moves data at
   each doorbell, synchronously and only in whole packets. It models none of the RTL's timing: it
   tests the tool, and 4.A's benches test the RTL. Two knobs exercise the tool's failure paths; version makes it a v2 card (plan 6.B). */
#ifndef SSDMA_FAKE_H
#define SSDMA_FAKE_H

#include <stddef.h>
#include <stdint.h>

#include "ssdma.h"

#define SSDMA_FAKE_RSP_MAX 4096u /* the engine hook's answer is at most this long */

struct ssdma_fake {
  uint8_t *arena;
  uint64_t iova;
  size_t arena_len;
  uint64_t en, scratch, cycles;
  uint64_t base[2], log2[2], bytes[2], busy[2], err[2]; /* [0] H2C, [1] C2H */
  uint16_t tail[2], head[2];
  int halted[2];
  uint8_t *fifo; /* bytes H2C delivered that C2H has not taken: fifo[rd..len) */
  size_t rd, len, cap;
  uint32_t *pkt; /* the bytes left of each complete packet in the FIFO, oldest first */
  size_t npkt, pcap;
  uint32_t open; /* bytes of the packet still arriving */
  int stall;     /* knob: ignore doorbells, so the tool must time out */
  int corrupt;   /* knob: flip one bit of the next C2H buffer, so the compare must catch it */
  /* plan 6.A Task 9: the ring core's tests */
  size_t (*engine)(const uint8_t *req, size_t n, uint8_t *rsp); /* hook: answer each packet as the
                                                                  ML-KEM engine does (ss_mlkem_prog_job) */
  int stuck;   /* knob (plan 6.D): a soft reset never finishes, CTRL[8] reads 1 for good */
  int ones;    /* knob (plan 6.D): CTRL and IRQ_PEND read all ones, as when the link is down */
  int resetting; /* a stuck reset was asked for */
  int swap;    /* knob (plan 7.E): answers leave in pairs, the later one first, as from two engines */
  size_t kept; /* swap: bytes of the answer that waits in keep */
  uint8_t keep[SSDMA_FAKE_RSP_MAX];
  int halt;    /* knob: the next H2C descriptor halts the channel with ERR_DATA */
  int tagflip; /* knob: flip the tag's top bit in the next C2H packet (a generation never issued) */
  /* plan 6.B Task 11: register map v3. IRQ_PEND [0] is set by each C2H status with EOP and [1] when
     a channel halts (the first of the two); an MSI is a rising edge of |(IRQ_PEND & IRQ_EN), counted
     in msi; irq_wait returns how many came since its last call. A clear wins over a set, as in
     SsDmaRegs, though the fake never has the two at once. */
  int stale;   /* knob: a soft reset leaves the answers waiting for C2H in the FIFO (PR #84, finding 1) */
  int hang;    /* knob: a soft reset with an answer waiting never finishes: CTRL[8] reads 1 for good */
  int hung;    /* hang has struck */
  int version;      /* 2, 3 or 4 (ssdma_fake_init: 4) */
  uint64_t irq_en, irq_pend;
  uint64_t irq_hold; /* v4's IRQ_HOLD: kept and read back; the fake has no time, so it holds nothing off */
  uint32_t eng_count; /* ENG_COUNT (ss 7.D): 0 without engines */
  uint32_t eng_en, eng_rst; /* ENG_EN, and the last ENG_RESET, for the tests to see */
  uint32_t eng_next, eng_hit[8], eng_jobs[8]; /* plan 7.E: the round robin; jobs an ENG_RESET will still fail, two for
                                                 an engine that is on; and ENG_JOBS. No engine ever misses a deadline */
  int miscount; /* knob (plan 7.E): ENG_JOBS counts every 8th answer twice */
  int harsh;    /* knob: an engine reset fails three jobs, one more than the engine can hold */
  int neighbour; /* knob: an engine reset fails a job of the next engine too */
  uint64_t rds;      /* register reads so far */
  int irq_line;     /* |(IRQ_PEND & IRQ_EN) after the last change */
  uint64_t msi, msi_seen;
  uint64_t link;    /* knob: what LINK reads (the shell's i_link and i_irq_hw) */
};

int ssdma_fake_init(struct ssdma_fake *f, struct ssdma_dev *d, size_t arena_len, uint64_t iova);
void ssdma_fake_free(struct ssdma_fake *f);

#endif
