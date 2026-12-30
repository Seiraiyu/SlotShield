/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ssdma-loop: the ss 4 loopback bench tool (design 1670, "Host access on bc2" and the bench table in
   "Testing approach"). It owns the card through VFIO (or the in-memory fake with --fake), sends
   packets host -> card -> host through the loopback FIFO, compares every byte and measures.
     ssdma-loop --bdf 0000:03:00.0 --group /dev/vfio/7 [--mode M] [--gib G] [--seed S] [--arena-mb N]
     ssdma-loop --fake [--mode M] ...
   Modes (plan 4.B decision 11):
     sweep       8 B, 64 B, 1184 B, 2400 B, 4 KiB and 64 KiB packets, and random scatter-gather on both
                 sides, until at least --gib GiB has come back
     throughput  64 KiB packets, --gib GiB: host MB/s each way and card-side BYTES / BUSY_CYCLES
     rate        1600-byte packets per second
     latency     one 1600-byte packet at a time, 10000 times: p50 and p99
     all         the four above (the default)
     red         a buffer at an unmapped IOVA must halt H2C with ERR_DATA; then soft reset and a green
                 batch (expect DMAR faults naming our device in the kernel log on the kit)
     id          stop after the soft reset and ring setup: print the ID, its version and LINK (plan 4.C R3;
                 LINK[15:8] is SsPcieIrq's status on v3)
     irq         register map v3 (plan 6.B): IRQ_EN and IRQ_PEND, one MSI per burst of completions, the
                 time from doorbell to the MSI's wake-up (p50, p99), and the halt MSI
   The last line is SSDMA_RESULT mode=<m> bytes=<n> errors=<n> and the mode's figures; the exit status
   is 0 only for errors=0. The tool reports; plan 4.C judges the figures against design 1670's bars. */
#define _POSIX_C_SOURCE 200809L
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ssdma.h"
#include "ssdma_fake.h"
#include "ssdma_vfio.h"

#define ARENA_IOVA 0x10000000ull /* below 4 GiB: design 1670's 32-bit host addresses in ss 4 */
#define RING_LOG2 12u
#define RING_SLOTS (1u << RING_LOG2)
#define H_OFF 0x00000u           /* H2C ring: 4096 x 32 bytes */
#define C_OFF 0x20000u           /* C2H ring */
#define SRC_OFF 0x40000u         /* then the H2C buffers, then (from dst_off) the C2H buffers */
#define MAXPKT RING_SLOTS
#define LAT_N 10000u

struct run {
  struct ssdma_dev d;
  struct ssdma_ring h, c;
  size_t src_off, dst_off;
  uint64_t seed;
  unsigned timeout_ms;
  int version; /* the image's register map: 2 or 3 */
  uint64_t bytes, errors;
  char first[256];
  char line[512];
  uint32_t nsplit[MAXPKT];
  uint32_t split[4 * MAXPKT];
};

__attribute__((format(printf, 2, 3))) static void add(struct run *r, const char *fmt, ...) {
  size_t n = strlen(r->line);
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(r->line + n, sizeof r->line - n, fmt, ap);
  va_end(ap);
}

static void note(struct run *r, const char *msg) {
  printf("%s\n", msg);
  if (r->errors++ == 0) snprintf(r->first, sizeof r->first, "%s", msg);
}

static uint64_t rnd(uint64_t *s) {
  *s ^= *s << 13;
  *s ^= *s >> 7;
  *s ^= *s << 17;
  return *s;
}

static uint64_t reg(const struct run *r, uint32_t off) { return r->d.rd(r->d.ctx, off); }

static int setup(struct run *r) {
  uint64_t id = reg(r, SSDMA_OFF_R_ID);
  r->version = ssdma_id_version(id);
  if (r->version < 0) {
    printf("BAR0 ID reads 0x%016llx, not SSPC v2, v3 or v4: not our image\n", (unsigned long long)id);
    return -1;
  }
  if (ssdma_reset(&r->d, 100)) {
    printf("the soft reset did not finish within 100 ms\n");
    return -1;
  }
  if (ssdma_ring_init(&r->d, &r->h, SSDMA_OFF_R_H2C_BLK, RING_LOG2, H_OFF) ||
      ssdma_ring_init(&r->d, &r->c, SSDMA_OFF_R_C2H_BLK, RING_LOG2, C_OFF)) {
    printf("ring setup failed\n");
    return -1;
  }
  ssdma_enable(&r->d, 1, 1);
  return 0;
}

/* One batch of the packets in r->nsplit/r->split. A batch that could not finish leaves the card
   reset and set up again, so the next mode starts clean. */
static int go(struct run *r, unsigned n, uint32_t c2h_buf, struct ssdma_result *res) {
  struct ssdma_batch b = { n, r->nsplit, r->split, c2h_buf };
  int rc = ssdma_run_batch(&r->d, &r->h, &r->c, &b, r->src_off, r->dst_off, r->seed++, r->timeout_ms, res);
  r->bytes += res->bytes;
  if (res->errors) {
    if (r->errors == 0) memcpy(r->first, res->first, sizeof r->first);
    r->errors += res->errors;
    printf("batch: %s\n", res->first);
  }
  if (rc && setup(r)) note(r, "setup after a failed batch failed");
  return rc || res->errors ? -1 : 0;
}

/* As many packets of len bytes (one H2C buffer each) as fit, at most want. */
static int uniform(struct run *r, unsigned want, uint32_t len, uint32_t c2h_buf, struct ssdma_result *res) {
  size_t per_src = (size_t)len + SSDMA_GAP;
  size_t nc = (len + c2h_buf - 1) / c2h_buf;
  size_t per_dst = nc * ((size_t)c2h_buf + SSDMA_GAP);
  size_t n = want < MAXPKT ? want : MAXPKT;
  if (n * nc > RING_SLOTS) n = RING_SLOTS / nc;
  if (n * per_src > r->dst_off - r->src_off) n = (r->dst_off - r->src_off) / per_src;
  if (n * per_dst > r->d.arena_len - r->dst_off) n = (r->d.arena_len - r->dst_off) / per_dst;
  for (size_t i = 0; i < n; i++) {
    r->nsplit[i] = 1;
    r->split[i] = len;
  }
  return go(r, (unsigned)n, c2h_buf, res);
}

/* Random packets (8 B to 64 KiB) over 1-4 H2C buffers each, back into C2H buffers of one random
   size, as many as fit. */
static int scatter(struct run *r, uint64_t *s, struct ssdma_result *res) {
  static const uint32_t bufs[] = { 256, 1184, 4096, 65536 };
  uint32_t cb = bufs[rnd(s) % 4];
  size_t src = 0, dst = 0, k = 0;
  unsigned n = 0, nh = 0, nc = 0;
  while (n < MAXPKT) {
    uint32_t len = (uint32_t)(rnd(s) % 8192 + 1) * 8, left;
    unsigned ns = (unsigned)(rnd(s) % 4) + 1, pc;
    if (ns > len / 8) ns = len / 8;
    pc = (len + cb - 1) / cb;
    if (nh + ns > RING_SLOTS || nc + pc > RING_SLOTS ||
        src + len + (size_t)ns * SSDMA_GAP > r->dst_off - r->src_off ||
        dst + (size_t)pc * (cb + SSDMA_GAP) > r->d.arena_len - r->dst_off)
      break;
    left = len;
    for (unsigned j = 0; j < ns; j++) {
      uint32_t part = left;
      if (j + 1 < ns) part = (uint32_t)(rnd(s) % ((left - 8 * (ns - 1 - j)) / 8) + 1) * 8;
      r->split[k++] = part;
      left -= part;
    }
    r->nsplit[n++] = ns;
    nh += ns;
    nc += pc;
    src += len + (size_t)ns * SSDMA_GAP;
    dst += (size_t)pc * (cb + SSDMA_GAP);
  }
  return go(r, n, cb, res);
}

static int sweep(struct run *r, double gib) {
  static const uint32_t sizes[] = { 8, 64, 1184, 2400, 4096, 65536 };
  uint64_t target = (uint64_t)(gib * 1073741824.0), start = r->bytes;
  uint64_t s = r->seed * 0x9e3779b97f4a7c15ull | 1u;
  struct ssdma_result res;
  unsigned rounds = 0;
  while (r->bytes - start < target) {
    for (unsigned i = 0; i < 6; i++) {
      if (uniform(r, MAXPKT, sizes[i], 65536, &res)) return -1;
    }
    if (scatter(r, &s, &res)) return -1;
    rounds++;
  }
  printf("sweep: %u rounds of 8 B, 64 B, 1184 B, 2400 B, 4 KiB and 64 KiB packets and random "
         "scatter-gather; %llu bytes back, all compared\n",
         rounds, (unsigned long long)(r->bytes - start));
  add(r, " sweep_bytes=%llu", (unsigned long long)(r->bytes - start));
  return 0;
}

static int throughput(struct run *r, double gib) {
  uint64_t target = (uint64_t)(gib * 1073741824.0), moved = 0, ns = 0;
  uint64_t hb = reg(r, SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_BYTES);
  uint64_t hc = reg(r, SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_BUSY);
  uint64_t cb = reg(r, SSDMA_OFF_R_C2H_BLK + SSDMA_OFF_C_BYTES);
  uint64_t cc = reg(r, SSDMA_OFF_R_C2H_BLK + SSDMA_OFF_C_BUSY);
  struct ssdma_result res;
  double host, card_h, card_c;
  while (moved < target) {
    if (uniform(r, MAXPKT, 65536, 65536, &res)) return -1;
    moved += res.bytes;
    ns += res.ns;
  }
  hb = reg(r, SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_BYTES) - hb;
  hc = reg(r, SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_BUSY) - hc;
  cb = reg(r, SSDMA_OFF_R_C2H_BLK + SSDMA_OFF_C_BYTES) - cb;
  cc = reg(r, SSDMA_OFF_R_C2H_BLK + SSDMA_OFF_C_BUSY) - cc;
  host = ns ? (double)moved * 1000.0 / (double)ns : 0.0;   /* bytes per ns x 1000 = MB/s */
  card_h = hc ? (double)hb * 100.0 / (double)hc : 0.0;     /* 100 MHz: bytes x 100 / cycles = MB/s */
  card_c = cc ? (double)cb * 100.0 / (double)cc : 0.0;
  printf("throughput: %llu bytes each way in 64 KiB packets, H2C and C2H concurrent: host %.1f MB/s "
         "each way; card H2C %.1f MB/s, C2H %.1f MB/s (BYTES / BUSY_CYCLES at 100 MHz)\n",
         (unsigned long long)moved, host, card_h, card_c);
  add(r, " MBps=%.1f card_h2c_MBps=%.1f card_c2h_MBps=%.1f", host, card_h, card_c);
  return 0;
}

static int rate(struct run *r) {
  uint64_t pkts = 0, ns = 0;
  struct ssdma_result res;
  double pps;
  for (unsigned i = 0; i < 20; i++) {
    if (uniform(r, 2048, 1600, 1600, &res)) return -1;
    pkts += res.bytes / 1600;
    ns += res.ns;
  }
  pps = ns ? (double)pkts * 1e9 / (double)ns : 0.0;
  printf("rate: %llu packets of 1600 bytes in batches of 2048: %.0f packets/s\n", (unsigned long long)pkts, pps);
  add(r, " pps=%.0f", pps);
  return 0;
}

static int cmp64(const void *a, const void *b) {
  uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
  return (x > y) - (x < y);
}

static int latency(struct run *r) {
  uint64_t *lat = malloc(LAT_N * sizeof *lat);
  struct ssdma_result res;
  double p50, p99;
  if (!lat) return -1;
  for (unsigned i = 0; i < LAT_N; i++) {
    if (uniform(r, 1, 1600, 1600, &res)) {
      free(lat);
      return -1;
    }
    lat[i] = res.ns;
  }
  qsort(lat, LAT_N, sizeof *lat, cmp64);
  p50 = (double)lat[LAT_N / 2] / 1000.0;
  p99 = (double)lat[LAT_N * 99 / 100] / 1000.0;
  printf("latency: one 1600-byte packet at a time, doorbell to C2H DONE, %u times: p50 %.1f us, p99 %.1f us\n",
         LAT_N, p50, p99);
  add(r, " p50_us=%.1f p99_us=%.1f", p50, p99);
  free(lat);
  return 0;
}

static int red(struct run *r) {
  uint64_t bad = r->d.arena_iova + r->d.arena_len + 0x1000000u; /* 16 MiB past the arena: never mapped */
  uint64_t end = ssdma_now_ns() + (uint64_t)r->timeout_ms * 1000000u, st, err;
  struct ssdma_desc x = { 0, 0, 0, 0 };
  struct ssdma_result res;
  int got;
  ssdma_post(&r->d, &r->h, bad, 4096, SSDMA_FLAG_EOP);
  ssdma_doorbell(&r->d, &r->h);
  while (!(got = ssdma_reap(&r->d, &r->h, &x)) && ssdma_now_ns() < end) {
  }
  st = reg(r, SSDMA_OFF_R_STATUS);
  err = reg(r, SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_ERR);
  printf("red: a 4 KiB H2C buffer at unmapped IOVA 0x%llx: slot status 0x%08x, STATUS 0x%llx, ERR 0x%llx\n",
         (unsigned long long)bad, got ? (unsigned)x.status : 0u, (unsigned long long)st, (unsigned long long)err);
  if (!got || !(x.status & SSDMA_ST_ERR)) note(r, "red: the bad descriptor did not come back with ERR");
  if (!(st & 0x100u)) note(r, "red: STATUS does not show H2C halted");
  if ((err & 0xffu) != SSDMA_ERR_DATA) note(r, "red: ERR's code is not ERR_DATA (4)");
  if (setup(r)) {
    note(r, "red: the soft reset and ring setup after the halt failed");
    return -1;
  }
  if (uniform(r, 256, 1184, 4096, &res)) return -1;
  printf("red: soft reset, then %llu bytes back clean on the same programming\n", (unsigned long long)res.bytes);
  add(r, " red_err=%llu recovered=1", (unsigned long long)(err & 0xffu));
  return 0;
}

/* setup() has already checked ID; print it with LINK. LINK[7:0] is the LTSSM state SsPcieTop
   synchronises in; on v3, LINK[15:8] is SsPcieIrq's status (fpga/pcie/SsPcieIrq.sv). */
static int ident(struct run *r) {
  uint64_t id = reg(r, SSDMA_OFF_R_ID), link = reg(r, SSDMA_OFF_R_LINK);
  unsigned s = (unsigned)(link >> 8) & 0xffu;
  printf("id: BAR0 ID 0x%016llx (v%d), LINK 0x%llx\n", (unsigned long long)id, r->version, (unsigned long long)link);
  add(r, " id=0x%016llx version=%d link=0x%llx", (unsigned long long)id, r->version, (unsigned long long)link);
  if (r->version >= 3) {
    printf("id: interrupt path: bridge %s, APB error %u, APB timeout %u, IMASK_HOST written %u, %u pulses (mod 16)\n",
           (s & 1u) ? "found" : "NOT found", s >> 1 & 1u, s >> 2 & 1u, s >> 3 & 1u, s >> 4);
    add(r, " irq_bridge=%u irq_apb_err=%u irq_apb_tmo=%u irq_mask=%u", s & 1u, s >> 1 & 1u, s >> 2 & 1u,
        s >> 3 & 1u);
  }
  return 0;
}

/* MSIs within ms (the first) and 2 ms more (any extra) */
static int msis(struct run *r, unsigned ms) {
  int a = r->d.irq_wait(r->d.ctx, ms), b;
  if (a <= 0) return a;
  b = r->d.irq_wait(r->d.ctx, 2);
  return b < 0 ? b : a + b;
}

static void pend_clear(struct run *r, uint64_t bits) {
  r->d.wr(r->d.ctx, SSDMA_OFF_R_IRQ_PEND, bits);
  (void)reg(r, SSDMA_OFF_R_IRQ_PEND); /* the read flushes the posted write, as the driver does */
}

/* One 1600-byte packet by hand: both buffers posted, both doorbells, then the MSI's wake-up.
   Returns the doorbell-to-wake time in ns, or 0 on any failure (noted). */
static uint64_t wake_one(struct run *r) {
  struct ssdma_desc x;
  uint64_t t0, t1, end;
  int n, got;
  memset(r->d.arena + r->src_off, 0x5a, 1600);
  ssdma_post(&r->d, &r->c, r->d.arena_iova + r->dst_off, 1600, 0);
  ssdma_doorbell(&r->d, &r->c);
  ssdma_post(&r->d, &r->h, r->d.arena_iova + r->src_off, 1600, SSDMA_FLAG_EOP);
  t0 = ssdma_now_ns();
  ssdma_doorbell(&r->d, &r->h);
  n = r->d.irq_wait(r->d.ctx, 100);
  t1 = ssdma_now_ns();
  if (n != 1) {
    note(r, n == 0 ? "irq: no MSI within 100 ms of a packet" : "irq: more than one MSI, or an eventfd error");
    return 0;
  }
  got = ssdma_reap(&r->d, &r->c, &x);
  if (!got || (x.status & (SSDMA_ST_DONE | SSDMA_ST_EOP | SSDMA_ST_ERR | SSDMA_BYTES_MASK)) !=
                  (SSDMA_ST_DONE | SSDMA_ST_EOP | 1600u)) {
    note(r, "irq: at the MSI's wake-up the C2H status was not DONE | EOP | 1600 in host memory");
    return 0;
  }
  end = ssdma_now_ns() + 100000000u;
  while (!ssdma_reap(&r->d, &r->h, &x) && ssdma_now_ns() < end) {
  }
  pend_clear(r, SSDMA_IRQ_C2H);
  return t1 - t0;
}

static int irq(struct run *r) {
  uint64_t s = r->seed * 0x9e3779b97f4a7c15ull | 1u, *lat, msi = 0, st;
  struct ssdma_desc x = { 0, 0, 0, 0 };
  struct ssdma_result res;
  unsigned bursts = 0;
  double p50, p99;
  int n, halt_msi;
  if (r->version < 3) {
    note(r, "irq: the image is register map v2: no interrupts (program a v3 build)");
    return -1;
  }
  if (!r->d.irq_wait) {
    note(r, "irq: no MSI to wait on");
    return -1;
  }
  (void)r->d.irq_wait(r->d.ctx, 0); /* anything from before setup() */
  /* 1. Reset values; a completion sets IRQ_PEND[0] and sends nothing while IRQ_EN is 0. */
  if (reg(r, SSDMA_OFF_R_IRQ_EN) != 0 || reg(r, SSDMA_OFF_R_IRQ_PEND) != 0)
    note(r, "irq: IRQ_EN or IRQ_PEND not 0 after the soft reset");
  if (uniform(r, 1, 1600, 1600, &res)) return -1;
  if (reg(r, SSDMA_OFF_R_IRQ_PEND) != SSDMA_IRQ_C2H) note(r, "irq: a C2H packet did not set IRQ_PEND[0] alone");
  if (msis(r, 20) != 0) note(r, "irq: an MSI while IRQ_EN is 0");
  /* 2. Enabling with something pending is an edge: one MSI. */
  r->d.wr(r->d.ctx, SSDMA_OFF_R_IRQ_EN, SSDMA_IRQ_C2H | SSDMA_IRQ_HALT);
  if ((n = msis(r, 100)) != 1) note(r, "irq: IRQ_EN written with IRQ_PEND[0] set did not give exactly one MSI");
  msi += n > 0 ? (uint64_t)n : 0;
  /* 3. Nothing while IRQ_PEND stays set. */
  if (uniform(r, 4, 1600, 1600, &res)) return -1;
  if (msis(r, 20) != 0) note(r, "irq: an MSI while IRQ_PEND[0] stayed set");
  /* 4. Write 1 to clear; 0 clears nothing; a clear sends nothing. */
  r->d.wr(r->d.ctx, SSDMA_OFF_R_IRQ_PEND, 0);
  if (reg(r, SSDMA_OFF_R_IRQ_PEND) != SSDMA_IRQ_C2H) note(r, "irq: writing 0 to IRQ_PEND changed it");
  pend_clear(r, SSDMA_IRQ_C2H);
  if (reg(r, SSDMA_OFF_R_IRQ_PEND) != 0) note(r, "irq: writing 1 did not clear IRQ_PEND[0]");
  if (msis(r, 20) != 0) note(r, "irq: an MSI for a clear");
  /* 5. 1000 bursts of 1-16 packets: one MSI each, then the driver's clear. */
  for (unsigned i = 0; i < 1000 && r->errors == 0; i++) {
    if (uniform(r, (unsigned)(rnd(&s) % 16) + 1, 1600, 1600, &res)) return -1;
    if ((n = msis(r, 100)) != 1) {
      char m[96];
      snprintf(m, sizeof m, "irq: burst %u gave %d MSIs, not 1", i, n);
      note(r, m);
    }
    msi += n > 0 ? (uint64_t)n : 0;
    bursts++;
    pend_clear(r, SSDMA_IRQ_C2H);
  }
  /* 6. Wake-up: one packet at a time, the MSI as the only signal, the status visible at wake-up. */
  if (!(lat = malloc(1000 * sizeof *lat))) return -1;
  for (unsigned i = 0; i < 1000; i++) {
    if (!(lat[i] = wake_one(r))) {
      free(lat);
      return -1;
    }
    msi++;
  }
  qsort(lat, 1000, sizeof *lat, cmp64);
  p50 = (double)lat[500] / 1000.0;
  p99 = (double)lat[990] / 1000.0;
  free(lat);
  /* 7. A halt: a 12-byte H2C buffer (ERR_LEN: no DMA, so no DMAR fault) sets IRQ_PEND[1] and sends one. */
  ssdma_post(&r->d, &r->h, r->d.arena_iova + r->src_off, 12, SSDMA_FLAG_EOP);
  ssdma_doorbell(&r->d, &r->h);
  halt_msi = msis(r, 100);
  st = reg(r, SSDMA_OFF_R_STATUS);
  (void)ssdma_reap(&r->d, &r->h, &x);
  if (halt_msi != 1) note(r, "irq: the halt did not give exactly one MSI");
  if (reg(r, SSDMA_OFF_R_IRQ_PEND) != SSDMA_IRQ_HALT) note(r, "irq: IRQ_PEND is not [1] alone after the halt");
  if (!(st & 0x100u)) note(r, "irq: STATUS does not show H2C halted");
  if (setup(r)) {
    note(r, "irq: the soft reset after the halt failed");
    return -1;
  }
  if (reg(r, SSDMA_OFF_R_IRQ_EN) != 0 || reg(r, SSDMA_OFF_R_IRQ_PEND) != 0)
    note(r, "irq: soft reset left IRQ_EN or IRQ_PEND set");
  msi += halt_msi > 0 ? (uint64_t)halt_msi : 0;
  printf("irq: %u bursts of 1-16 packets with one MSI each; doorbell to the MSI's wake-up, 1000 times: "
         "p50 %.1f us, p99 %.1f us; the halt's MSI %d\n", bursts, p50, p99, halt_msi);
  add(r, " msi_bursts=%u msi=%llu wake_p50_us=%.1f wake_p99_us=%.1f halt_msi=%d", bursts, (unsigned long long)msi,
      p50, p99, halt_msi);
  return r->errors ? -1 : 0;
}

static void usage(void) {
  fprintf(stderr, "usage: ssdma-loop (--bdf <dddd:bb:dd.f> --group /dev/vfio/<n> | --fake)\n"
                  "                  [--mode all|sweep|throughput|rate|latency|red|id|irq] [--gib G] [--seed S]"
                  " [--arena-mb N]\n");
  exit(2);
}

int main(int argc, char **argv) {
  static struct ssdma_fake fk;
  static struct ssdma_vfio vf;
  const char *bdf = NULL, *group = NULL, *mode = "all";
  double gib = 10.0;
  unsigned long long seed = 1;
  unsigned long arena_mb = 64;
  int fake = 0, rc, all;
  struct run *r;
  size_t alen;

  for (int i = 1; i < argc; i++) {
    const char *a = argv[i], *v = i + 1 < argc ? argv[i + 1] : NULL;
    if (!strcmp(a, "--fake")) {
      fake = 1;
      continue;
    }
    if (!v) usage();
    if (!strcmp(a, "--bdf")) bdf = v;
    else if (!strcmp(a, "--group")) group = v;
    else if (!strcmp(a, "--mode")) mode = v;
    else if (!strcmp(a, "--gib")) gib = strtod(v, NULL);
    else if (!strcmp(a, "--seed")) seed = strtoull(v, NULL, 0);
    else if (!strcmp(a, "--arena-mb")) arena_mb = strtoul(v, NULL, 0);
    else usage();
    i++;
  }
  all = !strcmp(mode, "all");
  if ((!fake && (!bdf || !group)) || !(gib > 0) || arena_mb < 4 || arena_mb > 1024 ||
      !(all || !strcmp(mode, "sweep") || !strcmp(mode, "throughput") || !strcmp(mode, "rate") ||
        !strcmp(mode, "latency") || !strcmp(mode, "red") || !strcmp(mode, "id") ||
        !strcmp(mode, "irq")))
    usage();
  if (!(r = calloc(1, sizeof *r))) return 1;
  alen = (size_t)arena_mb << 20;
  if (fake ? ssdma_fake_init(&fk, &r->d, alen, ARENA_IOVA)
           : ssdma_vfio_open(&vf, &r->d, group, bdf, alen, ARENA_IOVA)) {
    printf("SSDMA_RESULT mode=%s bytes=0 errors=1 open=failed\n", mode);
    free(r);
    return 1;
  }
  if (!fake && !strcmp(mode, "irq") && ssdma_vfio_irq_on(&vf, &r->d)) {
    printf("SSDMA_RESULT mode=%s bytes=0 errors=1 open=no_msi\n", mode);
    ssdma_vfio_close(&vf);
    free(r);
    return 1;
  }
  r->src_off = SRC_OFF;
  r->dst_off = SRC_OFF + (((alen - SRC_OFF) / 2) & ~(size_t)0xfff);
  r->seed = seed;
  r->timeout_ms = 2000;
  printf("ssdma-loop: %s, arena %lu MiB at IOVA 0x%llx, mode %s\n", fake ? "in-memory fake" : bdf, arena_mb,
         ARENA_IOVA, mode);
  rc = setup(r);
  if (!rc && (all || !strcmp(mode, "sweep"))) rc = sweep(r, gib);
  if (!rc && (all || !strcmp(mode, "throughput"))) rc = throughput(r, gib);
  if (!rc && (all || !strcmp(mode, "rate"))) rc = rate(r);
  if (!rc && (all || !strcmp(mode, "latency"))) rc = latency(r);
  if (!rc && !strcmp(mode, "red")) rc = red(r);
  if (!rc && !strcmp(mode, "id")) rc = ident(r);
  if (!rc && !strcmp(mode, "irq")) rc = irq(r);
  ssdma_reset(&r->d, 100);
  if (fake) ssdma_fake_free(&fk);
  else ssdma_vfio_close(&vf);
  if (rc && r->errors == 0) note(r, "the run stopped early");
  printf("SSDMA_RESULT mode=%s bytes=%llu errors=%llu%s\n", mode, (unsigned long long)r->bytes,
         (unsigned long long)r->errors, r->line);
  if (r->errors) printf("first error: %s\n", r->first);
  rc = r->errors ? 1 : 0;
  free(r);
  return rc;
}
