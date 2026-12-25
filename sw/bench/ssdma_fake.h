/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ssdma_fake.h: an in-memory model of the card, for the unit tests and ssdma-loop --fake (plan 4.B
   decision 9). It keeps design 1670's register map and ring rules -- status words, EOP, the ERR codes
   and halts, soft reset, ring registers dropped while enabled, the 4 KiB alias -- and moves data at
   each doorbell, synchronously and only in whole packets. It models none of the RTL's timing: it
   tests the tool, and 4.A's benches test the RTL. Two knobs exercise the tool's failure paths. */
#ifndef SSDMA_FAKE_H
#define SSDMA_FAKE_H

#include <stddef.h>
#include <stdint.h>

#include "ssdma.h"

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
};

int ssdma_fake_init(struct ssdma_fake *f, struct ssdma_dev *d, size_t arena_len, uint64_t iova);
void ssdma_fake_free(struct ssdma_fake *f);

#endif
