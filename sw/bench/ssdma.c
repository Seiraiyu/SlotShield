/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ssdma.c: see ssdma.h. */
#define _POSIX_C_SOURCE 200809L
#include "ssdma.h"

#include <stdio.h>
#include <string.h>
#include <time.h>

static void put32(uint8_t *p, uint32_t v) {
  for (int i = 0; i < 4; i++) p[i] = (uint8_t)(v >> (8 * i));
}

static uint32_t get32(const uint8_t *p) {
  return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

void ssdma_desc_pack(uint8_t out[32], const struct ssdma_desc *d) {
  memset(out, 0, 32);
  put32(out + 0x00, (uint32_t)d->addr);
  put32(out + 0x04, (uint32_t)(d->addr >> 32));
  put32(out + 0x08, d->len);
  put32(out + 0x0c, d->flags);
  put32(out + 0x10, d->status);
}

void ssdma_desc_unpack(struct ssdma_desc *d, const uint8_t in[32]) {
  d->addr = (uint64_t)get32(in) | (uint64_t)get32(in + 0x04) << 32;
  d->len = get32(in + 0x08);
  d->flags = get32(in + 0x0c);
  d->status = get32(in + 0x10);
}

uint64_t ssdma_now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000000000u + (uint64_t)t.tv_nsec;
}

int ssdma_id_version(uint64_t id) {
  uint32_t v = (uint32_t)id;
  if ((uint32_t)(id >> 32) != 0x53535043u || v < 2 || v > 3) return -1;
  return (int)v;
}

int ssdma_check_id(const struct ssdma_dev *d) {
  return ssdma_id_version(d->rd(d->ctx, SSDMA_OFF_R_ID)) < 0 ? -1 : 0;
}

/* CTRL[8] asks for a soft reset and reads 1 until the card has done it (SsDmaRegs). */
int ssdma_reset(const struct ssdma_dev *d, unsigned timeout_ms) {
  uint64_t end = ssdma_now_ns() + (uint64_t)timeout_ms * 1000000u;
  d->wr(d->ctx, SSDMA_OFF_R_CTRL, 1u << 8);
  while (d->rd(d->ctx, SSDMA_OFF_R_CTRL) & (1u << 8)) {
    if (ssdma_now_ns() > end) return -1;
  }
  return 0;
}

void ssdma_enable(const struct ssdma_dev *d, int h2c, int c2h) {
  d->wr(d->ctx, SSDMA_OFF_R_CTRL, (h2c ? 1u : 0u) | (c2h ? 2u : 0u));
}

/* After ssdma_reset (TAIL and HEAD are 0) and before ssdma_enable: the card drops ring-register
   writes while the channel is enabled. */
int ssdma_ring_init(const struct ssdma_dev *d, struct ssdma_ring *r, uint32_t blk, unsigned log2,
                    size_t off) {
  size_t bytes;
  if (log2 < 1 || log2 > 12 || (off & 0xfffu) != 0) return -1;
  bytes = ((size_t)1 << log2) * SSDMA_DESC_BYTES;
  if (off + bytes > d->arena_len) return -1;
  memset(d->arena + off, 0, bytes);
  r->blk = blk;
  r->log2 = log2;
  r->off = off;
  r->tail = 0;
  r->head = 0;
  d->wr(d->ctx, blk + SSDMA_OFF_C_BASE, d->arena_iova + off);
  d->wr(d->ctx, blk + SSDMA_OFF_C_LOG2, log2);
  return 0;
}

static uint8_t *slot_ptr(const struct ssdma_dev *d, const struct ssdma_ring *r, uint16_t idx) {
  return d->arena + r->off + (size_t)ssdma_slot(r, idx) * SSDMA_DESC_BYTES;
}

void ssdma_post(const struct ssdma_dev *d, struct ssdma_ring *r, uint64_t addr, uint32_t len,
                uint32_t flags) {
  struct ssdma_desc x = { addr, len, flags, 0 };
  ssdma_desc_pack(slot_ptr(d, r, r->tail), &x);
  r->tail++;
}

void ssdma_doorbell(const struct ssdma_dev *d, const struct ssdma_ring *r) {
  __atomic_thread_fence(__ATOMIC_SEQ_CST); /* the descriptors reach memory before the doorbell */
  d->wr(d->ctx, r->blk + SSDMA_OFF_C_TAIL, r->tail);
}

/* The slot at the host's head, once the card has written DONE or ERR into it. */
int ssdma_reap(const struct ssdma_dev *d, struct ssdma_ring *r, struct ssdma_desc *out) {
  uint8_t *p;
  uint32_t st;
  if (r->head == r->tail) return 0;
  p = slot_ptr(d, r, r->head);
  st = __atomic_load_n((uint32_t *)(void *)(p + 0x10), __ATOMIC_ACQUIRE);
  if (!(st & (SSDMA_ST_DONE | SSDMA_ST_ERR))) return 0;
  ssdma_desc_unpack(out, p);
  out->status = st;
  r->head++;
  return 1;
}

static void bad(struct ssdma_result *res, uint64_t n, const char *msg) {
  if (res->errors == 0) snprintf(res->first, sizeof res->first, "%s", msg);
  res->errors += n;
}

static uint64_t xs(uint64_t *s) {
  *s ^= *s << 13;
  *s ^= *s >> 7;
  *s ^= *s << 17;
  return *s;
}

/* Reaps every finished slot of one ring: the count, or -1 with the slot when one carries ERR (the
   channel has halted). */
static int drain(const struct ssdma_dev *d, struct ssdma_ring *r, struct ssdma_desc *x) {
  int n = 0;
  while (ssdma_reap(d, r, x)) {
    if (x->status & SSDMA_ST_ERR) return -1;
    n++;
  }
  return n;
}

/* One batch (decision 10): returns 0 when every slot came back (res->errors then counts wrong
   bytes and status words) and -1 when it could not finish: it did not fit, a channel halted, or the
   timeout passed. After -1, soft-reset and set the rings up again. Source buffers sit below
   dst_off and C2H buffers above it, each followed by SSDMA_GAP poisoned bytes. */
int ssdma_run_batch(const struct ssdma_dev *d, struct ssdma_ring *h, struct ssdma_ring *c,
                    const struct ssdma_batch *b, size_t src_off, size_t dst_off, uint64_t seed,
                    unsigned timeout_ms, struct ssdma_result *res) {
  const size_t cstride = (size_t)b->c2h_buf + SSDMA_GAP;
  const uint16_t h0 = h->tail, c0 = c->tail;
  size_t src_need = 0, nh = 0, nc = 0, so, k, bi;
  uint64_t s = seed | 1u, t0, end;
  char msg[256];

  memset(res, 0, sizeof *res);
  if (b->c2h_buf == 0 || (b->c2h_buf & 7u) != 0 || b->c2h_buf > SSDMA_MAX_LEN) {
    bad(res, 1, "the C2H buffer size is not a multiple of 8 in 8..65536");
    return -1;
  }
  k = 0;
  for (unsigned i = 0; i < b->npkt; i++) {
    uint64_t len = 0;
    for (unsigned j = 0; j < b->nsplit[i]; j++, k++) {
      len += b->split[k];
      src_need += (size_t)b->split[k] + SSDMA_GAP;
    }
    nh += b->nsplit[i];
    nc += (len + b->c2h_buf - 1) / b->c2h_buf;
  }
  if (nh > ssdma_free(h) || nc > ssdma_free(c) || src_off + src_need > dst_off ||
      dst_off + nc * cstride > d->arena_len) {
    bad(res, 1, "the batch does not fit the rings or the arena");
    return -1;
  }

  /* Poison the C2H side and post its buffers; fill, fence with a poisoned gap, and post the H2C
     buffers, EOP on each packet's last. */
  memset(d->arena + dst_off, 0xa5, nc * cstride);
  for (size_t i = 0; i < nc; i++) {
    ssdma_post(d, c, d->arena_iova + dst_off + i * cstride, b->c2h_buf, 0);
  }
  so = src_off;
  k = 0;
  for (unsigned i = 0; i < b->npkt; i++) {
    for (unsigned j = 0; j < b->nsplit[i]; j++, k++) {
      uint8_t *p = d->arena + so;
      for (uint32_t w = 0; w + 8 <= b->split[k]; w += 8) {
        uint64_t v = xs(&s);
        memcpy(p + w, &v, 8);
      }
      memset(p + b->split[k], 0x5a, SSDMA_GAP);
      ssdma_post(d, h, d->arena_iova + so, b->split[k], j + 1 == b->nsplit[i] ? SSDMA_FLAG_EOP : 0u);
      so += (size_t)b->split[k] + SSDMA_GAP;
    }
  }

  /* Both doorbells, then poll both rings until every slot is back. */
  t0 = ssdma_now_ns();
  end = t0 + (uint64_t)timeout_ms * 1000000u;
  ssdma_doorbell(d, c);
  ssdma_doorbell(d, h);
  for (;;) {
    struct ssdma_desc x = { 0, 0, 0, 0 };
    int a = drain(d, h, &x);
    int z = a < 0 ? 0 : drain(d, c, &x);
    if (a < 0 || z < 0) {
      const struct ssdma_ring *r = a < 0 ? h : c;
      res->ns = ssdma_now_ns() - t0;
      snprintf(msg, sizeof msg, "%s halted: status 0x%08x for the buffer at 0x%llx, ERR 0x%llx",
               a < 0 ? "H2C" : "C2H", (unsigned)x.status, (unsigned long long)x.addr,
               (unsigned long long)d->rd(d->ctx, r->blk + SSDMA_OFF_C_ERR));
      bad(res, 1, msg);
      return -1;
    }
    if (h->head == h->tail && c->head == c->tail) break;
    if (a == 0 && z == 0 && ssdma_now_ns() > end) {
      res->ns = ssdma_now_ns() - t0;
      snprintf(msg, sizeof msg, "timeout after %u ms: %u H2C and %u C2H slots still out", timeout_ms,
               (unsigned)(uint16_t)(h->tail - h->head), (unsigned)(uint16_t)(c->tail - c->head));
      bad(res, 1, msg);
      return -1;
    }
  }
  res->ns = ssdma_now_ns() - t0;

  /* Every status word, then every byte, then the gaps. */
  so = src_off;
  k = 0;
  bi = 0;
  {
    uint16_t hi = h0, ci = c0;
    for (unsigned i = 0; i < b->npkt; i++) {
      size_t sbase = so;
      uint32_t len = 0, soff = 0;
      unsigned sj = 0;
      for (unsigned j = 0; j < b->nsplit[i]; j++) {
        struct ssdma_desc x;
        uint32_t want = (uint32_t)SSDMA_ST_DONE |
                        (j + 1 == b->nsplit[i] ? (uint32_t)SSDMA_ST_EOP : 0u) | b->split[k + j];
        ssdma_desc_unpack(&x, slot_ptr(d, h, hi++));
        len += b->split[k + j];
        if (x.status != want) {
          snprintf(msg, sizeof msg, "packet %u: H2C status 0x%08x, expected 0x%08x", i,
                   (unsigned)x.status, (unsigned)want);
          bad(res, 1, msg);
        }
      }
      for (uint32_t left = len; left > 0;) {
        uint32_t n = left < b->c2h_buf ? left : b->c2h_buf;
        uint32_t want = (uint32_t)SSDMA_ST_DONE | (n == left ? (uint32_t)SSDMA_ST_EOP : 0u) | n;
        uint8_t *dp = d->arena + dst_off + bi * cstride;
        uint64_t wrong = 0;
        struct ssdma_desc x;
        ssdma_desc_unpack(&x, slot_ptr(d, c, ci++));
        if (x.status != want) {
          snprintf(msg, sizeof msg, "packet %u: C2H status 0x%08x, expected 0x%08x", i,
                   (unsigned)x.status, (unsigned)want);
          bad(res, 1, msg);
        }
        for (uint32_t done = 0; done < n;) {
          uint32_t avail = b->split[k + sj] - soff;
          uint32_t m = n - done < avail ? n - done : avail;
          const uint8_t *sp = d->arena + sbase + soff;
          for (uint32_t q = 0; q < m; q++) wrong += dp[done + q] != sp[q];
          done += m;
          soff += m;
          if (soff == b->split[k + sj]) {
            sbase += (size_t)b->split[k + sj] + SSDMA_GAP;
            sj++;
            soff = 0;
          }
        }
        if (wrong) {
          snprintf(msg, sizeof msg, "packet %u: %llu payload byte(s) mismatch in the C2H buffer at 0x%llx",
                   i, (unsigned long long)wrong, (unsigned long long)(d->arena_iova + dst_off + bi * cstride));
          bad(res, wrong, msg);
        }
        wrong = 0;
        for (size_t q = n; q < cstride; q++) wrong += dp[q] != 0xa5;
        if (wrong) {
          snprintf(msg, sizeof msg, "packet %u: %llu byte(s) written past the packet's end in a C2H buffer",
                   i, (unsigned long long)wrong);
          bad(res, wrong, msg);
        }
        res->bytes += n;
        left -= n;
        bi++;
      }
      so = sbase;
      k += b->nsplit[i];
    }
  }
  return 0;
}
