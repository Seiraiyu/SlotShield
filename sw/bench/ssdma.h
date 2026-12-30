/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ssdma.h: the core of ssdma-loop, the ss 4 bench tool (design 1670, "Host access on bc2"):
   descriptors, rings and one loopback batch, against any BAR0 and DMA arena. ssdma_vfio.c gives it
   the kit through VFIO; ssdma_fake.c gives it an in-memory model of the card for the unit tests and
   --fake. x86-64 Linux: descriptors are little-endian and the status word is read in place. */
#ifndef SSDMA_H
#define SSDMA_H

#include <stddef.h>
#include <stdint.h>

#include "ssdma_regs.h"

#define SSDMA_FLAG_EOP 1u         /* descriptor flags [0]: the last H2C buffer of a packet */
#define SSDMA_BYTES_MASK 0x1ffffu /* status [16:0]: bytes transferred */
#define SSDMA_GAP 64u             /* poisoned bytes after every buffer, so an overrun shows */

/* A BAR0 and a DMA arena. */
struct ssdma_dev {
  void *ctx;
  uint64_t (*rd)(void *ctx, uint32_t off);           /* one 64-bit BAR0 read */
  void (*wr)(void *ctx, uint32_t off, uint64_t val); /* one 64-bit BAR0 write */
  uint8_t *arena;                                    /* the arena as the host sees it */
  uint64_t arena_iova;                               /* the card's address of arena[0] */
  size_t arena_len;
  /* plan 6.B: MSIs since the last call, waiting up to timeout_ms for the first (0: don't wait);
     0 if none came, -1 on an error. NULL where there is no interrupt (VFIO before
     ssdma_vfio_irq_on). */
  int (*irq_wait)(void *ctx, unsigned timeout_ms);
};

struct ssdma_desc {
  uint64_t addr;
  uint32_t len;
  uint32_t flags;
  uint32_t status;
};

struct ssdma_ring {
  uint32_t blk;  /* SSDMA_OFF_R_H2C_BLK or SSDMA_OFF_R_C2H_BLK */
  unsigned log2; /* the ring holds 2^log2 descriptors, 1..12 */
  size_t off;    /* its offset in the arena, 4 KiB aligned */
  uint16_t tail; /* the next slot the host fills (TAIL, free-running) */
  uint16_t head; /* the next slot the host reaps */
};

/* One loopback batch. Packet i goes out of nsplit[i] H2C buffers whose lengths are the next
   nsplit[i] entries of split[], and comes back into C2H buffers of c2h_buf bytes. Every length is
   a multiple of 8 (design 1670). */
struct ssdma_batch {
  unsigned npkt;
  const uint32_t *nsplit;
  const uint32_t *split;
  uint32_t c2h_buf;
};

struct ssdma_result {
  uint64_t bytes;  /* payload bytes that came back and were compared */
  uint64_t ns;     /* the first doorbell to the last DONE */
  uint64_t errors; /* wrong bytes, wrong status words, overruns */
  char first[256]; /* the first error */
};

static inline uint32_t ssdma_slot(const struct ssdma_ring *r, uint16_t idx) {
  return idx & ((1u << r->log2) - 1u);
}

static inline unsigned ssdma_free(const struct ssdma_ring *r) {
  return (1u << r->log2) - (uint16_t)(r->tail - r->head);
}

void ssdma_desc_pack(uint8_t out[32], const struct ssdma_desc *d);
void ssdma_desc_unpack(struct ssdma_desc *d, const uint8_t in[32]);
uint64_t ssdma_now_ns(void);
/* 2, 3 or 4 for a SlotShield BAR0 ID ("SSPC" and a version the tool knows), -1 for anything else.
   v2 is ss 4's map (build 912); v3 adds IRQ_EN and IRQ_PEND (plan 6.B); v4 adds
   IRQ_HOLD, and its DMA reads ahead (plan 7.C). */
int ssdma_id_version(uint64_t id);
int ssdma_check_id(const struct ssdma_dev *d);
int ssdma_reset(const struct ssdma_dev *d, unsigned timeout_ms);
void ssdma_enable(const struct ssdma_dev *d, int h2c, int c2h);
int ssdma_ring_init(const struct ssdma_dev *d, struct ssdma_ring *r, uint32_t blk, unsigned log2,
                    size_t off);
void ssdma_post(const struct ssdma_dev *d, struct ssdma_ring *r, uint64_t addr, uint32_t len,
                uint32_t flags);
void ssdma_doorbell(const struct ssdma_dev *d, const struct ssdma_ring *r);
int ssdma_reap(const struct ssdma_dev *d, struct ssdma_ring *r, struct ssdma_desc *out);
int ssdma_run_batch(const struct ssdma_dev *d, struct ssdma_ring *h, struct ssdma_ring *c,
                    const struct ssdma_batch *b, size_t src_off, size_t dst_off, uint64_t seed,
                    unsigned timeout_ms, struct ssdma_result *res);

#endif
