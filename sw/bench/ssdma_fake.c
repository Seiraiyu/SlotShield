/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ssdma_fake.c: see ssdma_fake.h. */
#define _POSIX_C_SOURCE 200809L
#include "ssdma_fake.h"

#include <stdlib.h>
#include <string.h>

static uint8_t *fk_va(struct ssdma_fake *f, uint64_t a, uint64_t n) {
  if (a < f->iova || n > f->arena_len || a - f->iova > f->arena_len - n) return NULL;
  return f->arena + (a - f->iova);
}

static void fk_status(uint8_t *slot, uint32_t st) {
  __atomic_store_n((uint32_t *)(void *)(slot + 0x10), st, __ATOMIC_RELEASE);
}

/* The MSI edge: |(IRQ_PEND & IRQ_EN) rising */
static void fk_irq(struct ssdma_fake *f) {
  int line = (f->irq_pend & f->irq_en) != 0;
  if (line && !f->irq_line) f->msi++;
  f->irq_line = line;
}

static void fk_irq_set(struct ssdma_fake *f, uint64_t bits) {
  if (f->version < 3) return;
  f->irq_pend |= bits;
  fk_irq(f);
}

/* ssDmaPkg::f_check with a 32-bit AXI address. */
static uint64_t fk_check(uint64_t addr, uint32_t len) {
  if (len == 0 || len > SSDMA_MAX_LEN || (len & 7u) != 0) return SSDMA_ERR_LEN;
  if ((addr & 7u) != 0 || addr >> 32 != 0 || (addr + len - 1) >> 32 != 0) return SSDMA_ERR_ADDR;
  return SSDMA_ERR_NONE;
}

/* A halt: the slot's status gets ERR (not for a fetch error: there is no slot), ERR records the code
   and the descriptor index, and the channel's enable clears. */
static int fk_halt(struct ssdma_fake *f, int ch, uint64_t code, uint8_t *slot) {
  if (slot) fk_status(slot, (uint32_t)(SSDMA_ST_DONE | SSDMA_ST_ERR));
  f->err[ch] = code | (uint64_t)f->head[ch] << 16;
  if (!f->halted[0] && !f->halted[1]) fk_irq_set(f, SSDMA_IRQ_HALT);
  f->halted[ch] = 1;
  f->en &= ~(1ull << ch);
  return 0;
}

static uint8_t *fk_slot(struct ssdma_fake *f, int ch) {
  uint64_t idx = f->head[ch] & ((1ull << f->log2[ch]) - 1);
  return fk_va(f, f->base[ch] + idx * SSDMA_DESC_BYTES, SSDMA_DESC_BYTES);
}

static int fk_room(struct ssdma_fake *f, size_t n) {
  if (f->len + n > f->cap) {
    size_t cap = (f->len + n) * 2;
    uint8_t *q = realloc(f->fifo, cap);
    if (!q) return -1;
    f->fifo = q;
    f->cap = cap;
  }
  return 0;
}

/* Which engine takes this job (ss 7.D's round robin over those that are on), and whether it was reset under it.
   ENGINE_FAULT is two words: the header, and the status alone. */
static size_t fk_eng(struct ssdma_fake *f, uint8_t *rsp, size_t m) {
  uint32_t on = f->eng_en & ((1u << f->eng_count) - 1), k;
  if (on) {
    do k = f->eng_next++ % f->eng_count;
    while (!(on >> k & 1u));
    if (!f->eng_hit[k]) {
      f->eng_jobs[k] += f->miscount && f->eng_jobs[k] % 8 == 7 ? 2 : 1;
      return m;
    }
    f->eng_hit[k]--;
  }
  memset(rsp + 8, 0, 8);
  rsp[8] = 0x83; /* SSMLKEM_ST_ENGINE_FAULT */
  return 16;
}

static int fk_push(struct ssdma_fake *f, const uint8_t *p, uint32_t n, int eop) {
  if (fk_room(f, n)) return -1;
  memcpy(f->fifo + f->len, p, n);
  f->len += n;
  f->open += n;
  if (eop) {
    if (f->engine) { /* the packet leaves the FIFO and the engine's answer takes its place */
      uint8_t rsp[SSDMA_FAKE_RSP_MAX];
      size_t m = f->engine(f->fifo + f->len - f->open, f->open, rsp);
      if (f->eng_count) m = fk_eng(f, rsp, m);
      f->len -= f->open;
      if (m == 0 || m > sizeof rsp || fk_room(f, m)) return -1;
      if (f->swap && !f->kept) {
        memcpy(f->keep, rsp, m);
        f->kept = m;
        f->open = 0;
        return 0;
      }
      memcpy(f->fifo + f->len, rsp, m);
      f->len += m;
      f->open = (uint32_t)m;
    }
    if (f->npkt == f->pcap) {
      size_t cap = f->pcap ? f->pcap * 2 : 64;
      uint32_t *q = realloc(f->pkt, cap * sizeof *q);
      if (!q) return -1;
      f->pkt = q;
      f->pcap = cap;
    }
    f->pkt[f->npkt++] = f->open;
    f->open = 0;
    if (f->kept) { /* the pair's second answer has gone in: now the first, which kept its place in pkt's growth */
      size_t m = f->kept;
      if (fk_room(f, m) || f->npkt == f->pcap) return -1;
      f->kept = 0;
      memcpy(f->fifo + f->len, f->keep, m);
      f->len += m;
      f->pkt[f->npkt++] = (uint32_t)m;
    }
  }
  return 0;
}

static int fk_h2c(struct ssdma_fake *f) {
  struct ssdma_desc x;
  uint8_t *slot, *src;
  uint64_t code;
  int eop;
  if (!(f->en & 1u) || f->head[0] == f->tail[0]) return 0;
  if (!(slot = fk_slot(f, 0))) return fk_halt(f, 0, SSDMA_ERR_FETCH, NULL);
  ssdma_desc_unpack(&x, slot);
  if ((code = fk_check(x.addr, x.len)) != SSDMA_ERR_NONE) return fk_halt(f, 0, code, slot);
  if (!(src = fk_va(f, x.addr, x.len))) return fk_halt(f, 0, SSDMA_ERR_DATA, slot);
  if (f->halt) {
    f->halt = 0;
    return fk_halt(f, 0, SSDMA_ERR_DATA, slot);
  }
  eop = (x.flags & SSDMA_FLAG_EOP) != 0;
  if (fk_push(f, src, x.len, eop)) return fk_halt(f, 0, SSDMA_ERR_DATA, slot);
  fk_status(slot, (uint32_t)SSDMA_ST_DONE | (eop ? (uint32_t)SSDMA_ST_EOP : 0u) | x.len);
  f->head[0]++;
  f->bytes[0] += x.len;
  f->busy[0] += x.len / 8 + 16;
  return 1;
}

/* C2H starts a buffer only once H2C has delivered a whole packet (the fake's simplification). */
static int fk_c2h(struct ssdma_fake *f) {
  struct ssdma_desc x;
  uint8_t *slot, *dst;
  uint64_t code;
  uint32_t n;
  int eop;
  if (!(f->en & 2u) || f->head[1] == f->tail[1] || f->npkt == 0) return 0;
  if (!(slot = fk_slot(f, 1))) return fk_halt(f, 1, SSDMA_ERR_FETCH, NULL);
  ssdma_desc_unpack(&x, slot);
  if ((code = fk_check(x.addr, x.len)) != SSDMA_ERR_NONE) return fk_halt(f, 1, code, slot);
  if (!(dst = fk_va(f, x.addr, x.len))) return fk_halt(f, 1, SSDMA_ERR_DATA, slot);
  n = f->pkt[0] < x.len ? f->pkt[0] : x.len;
  memcpy(dst, f->fifo + f->rd, n);
  if (f->corrupt) {
    dst[0] ^= 1u;
    f->corrupt = 0;
  }
  if (f->tagflip && n >= 8) {
    dst[7] ^= 0x80u; /* header byte 7: the tag's top bit */
    f->tagflip = 0;
  }
  f->rd += n;
  f->pkt[0] -= n;
  eop = f->pkt[0] == 0;
  if (eop) {
    f->npkt--;
    memmove(f->pkt, f->pkt + 1, f->npkt * sizeof *f->pkt);
  }
  if (f->rd == f->len) f->rd = f->len = 0;
  fk_status(slot, (uint32_t)SSDMA_ST_DONE | (eop ? (uint32_t)SSDMA_ST_EOP : 0u) | n);
  if (eop) fk_irq_set(f, SSDMA_IRQ_C2H);
  f->head[1]++;
  f->bytes[1] += n;
  f->busy[1] += n / 8 + 16;
  return 1;
}

static void fk_run(struct ssdma_fake *f) {
  if (f->stall) return;
  while (fk_h2c(f) | fk_c2h(f)) {
  }
}

/* Soft reset: power-on state, except RING_BASE and RING_LOG2, which survive it (SsDmaRegs). */
static void fk_reset(struct ssdma_fake *f) {
  if (f->hang && f->npkt) f->hung = 1;
  f->en = 0;
  for (int ch = 0; ch < 2; ch++) {
    f->halted[ch] = 0;
    f->tail[ch] = 0;
    f->head[ch] = 0;
    f->bytes[ch] = 0;
    f->busy[ch] = 0;
    f->err[ch] = 0;
  }
  if (!f->stale) {
    f->rd = 0;
    f->len = 0;
    f->npkt = 0;
    f->open = 0;
  }
  memset(f->eng_hit, 0, sizeof f->eng_hit);
  memset(f->eng_jobs, 0, sizeof f->eng_jobs);
  f->irq_en = 0;
  f->irq_hold = 0;
  f->irq_pend = 0;
  f->irq_line = 0;
}

static int fk_chan(uint32_t off) {
  if ((off & ~0x3fu) == SSDMA_OFF_R_H2C_BLK) return 0;
  if ((off & ~0x3fu) == SSDMA_OFF_R_C2H_BLK) return 1;
  return -1;
}

static uint64_t fk_rd(void *ctx, uint32_t off) {
  struct ssdma_fake *f = ctx;
  int ch;
  off &= 0xff8u; /* the 4 KiB window aliases; 64-bit words */
  f->cycles += 50;
  f->rds++;
  switch (off) {
  case SSDMA_OFF_R_ID: return 0x5353504300000000ull | (uint64_t)f->version;
  case SSDMA_OFF_R_SCRATCH: return f->scratch;
  case SSDMA_OFF_R_LINK: return f->link;
  case SSDMA_OFF_R_CTRL:
    if (f->ones) return ~0ull;
    if (f->hung) return 0x100u;
    return f->en | (f->resetting ? 0x100u : 0u);
  case SSDMA_OFF_R_STATUS: return (uint64_t)f->halted[0] << 8 | (uint64_t)f->halted[1] << 9;
  case SSDMA_OFF_R_CYCLES: return f->cycles;
  case SSDMA_OFF_R_IRQ_EN: return f->version >= 3 ? f->irq_en : 0;
  case SSDMA_OFF_R_IRQ_HOLD: return f->version >= 4 ? f->irq_hold : 0;
  case SSDMA_OFF_R_ENG_COUNT: return f->ones ? ~0ull : f->eng_count;
  case SSDMA_OFF_R_ENG_EN: return f->eng_en & ((1u << f->eng_count) - 1);
  case SSDMA_OFF_R_IRQ_PEND: return f->ones ? ~0ull : f->version >= 3 ? f->irq_pend : 0;
  default: break;
  }
  if (off >= SSDMA_OFF_R_ENG_JOBS && off < SSDMA_OFF_R_ENG_JOBS + 64) return f->eng_jobs[(off - SSDMA_OFF_R_ENG_JOBS) / 8];
  if ((ch = fk_chan(off)) < 0) return 0;
  switch (off & 0x3fu) {
  case SSDMA_OFF_C_BASE: return f->base[ch];
  case SSDMA_OFF_C_LOG2: return f->log2[ch];
  case SSDMA_OFF_C_TAIL: return f->tail[ch];
  case SSDMA_OFF_C_HEAD: return f->head[ch];
  case SSDMA_OFF_C_BYTES: return f->bytes[ch];
  case SSDMA_OFF_C_BUSY: return f->busy[ch];
  case SSDMA_OFF_C_ERR: return f->err[ch];
  default: return 0;
  }
}

static void fk_wr(void *ctx, uint32_t off, uint64_t v) {
  struct ssdma_fake *f = ctx;
  int ch;
  off &= 0xff8u;
  if (off == SSDMA_OFF_R_SCRATCH) {
    f->scratch = v;
    return;
  }
  if (off == SSDMA_OFF_R_IRQ_EN || off == SSDMA_OFF_R_IRQ_PEND) {
    if (f->version < 3) return;
    if (off == SSDMA_OFF_R_IRQ_EN) f->irq_en = v & 3u;
    else f->irq_pend &= ~(v & 3u);
    fk_irq(f);
    return;
  }
  if (off == SSDMA_OFF_R_ENG_EN || off == SSDMA_OFF_R_ENG_RESET) {
    if (off == SSDMA_OFF_R_ENG_EN) f->eng_en = v & 0xffu;
    else {
      f->eng_rst = v & 0xffu;
      for (int k = 0; k < 8; k++)
        if (v >> k & 1u && f->eng_en >> k & 1u) f->eng_hit[k] = f->harsh ? 3 : 2; /* its two input banks were full */
      for (uint32_t k = 0; f->neighbour && k < f->eng_count; k++)
        if (v >> k & 1u) f->eng_hit[(k + 1) % f->eng_count] = 1;
    }
    return;
  }
  if (off == SSDMA_OFF_R_IRQ_HOLD) {
    if (f->version >= 4) f->irq_hold = v & 0x3ffu;
    return;
  }
  if (off == SSDMA_OFF_R_CTRL) {
    if (v & 0x100u) {
      if (f->stuck) f->resetting = 1;
      else fk_reset(f);
    } else {
      f->en = v & 3u & ~((uint64_t)f->halted[0] | (uint64_t)f->halted[1] << 1);
      fk_run(f);
    }
    return;
  }
  if ((ch = fk_chan(off)) < 0) return;
  switch (off & 0x3fu) {
  case SSDMA_OFF_C_BASE:
    if (!(f->en >> ch & 1u) && v >> 32 == 0) f->base[ch] = v & ~0xfffull;
    break;
  case SSDMA_OFF_C_LOG2:
    if (!(f->en >> ch & 1u) && v >= 1 && v <= 12) f->log2[ch] = v;
    break;
  case SSDMA_OFF_C_TAIL:
    f->tail[ch] = (uint16_t)v;
    fk_run(f);
    break;
  default:
    break;
  }
}

/* The fake moves data at each doorbell, so every MSI has already happened: nothing to wait for. */
static int fk_irq_wait(void *ctx, unsigned timeout_ms) {
  struct ssdma_fake *f = ctx;
  uint64_t n = f->msi - f->msi_seen;
  (void)timeout_ms;
  f->msi_seen = f->msi;
  return n > 1000000u ? 1000000 : (int)n;
}

int ssdma_fake_init(struct ssdma_fake *f, struct ssdma_dev *d, size_t arena_len, uint64_t iova) {
  memset(f, 0, sizeof *f);
  if (arena_len == 0 || (arena_len & 0xfffu) != 0) return -1;
  if (!(f->arena = aligned_alloc(4096, arena_len))) return -1;
  memset(f->arena, 0, arena_len);
  f->iova = iova;
  f->arena_len = arena_len;
  f->log2[0] = 1;
  f->log2[1] = 1;
  f->version = 4;
  f->eng_en = 0xff;
  d->ctx = f;
  d->rd = fk_rd;
  d->wr = fk_wr;
  d->irq_wait = fk_irq_wait;
  d->arena = f->arena;
  d->arena_iova = iova;
  d->arena_len = arena_len;
  return 0;
}

void ssdma_fake_free(struct ssdma_fake *f) {
  free(f->arena);
  free(f->fifo);
  free(f->pkt);
  memset(f, 0, sizeof *f);
}
