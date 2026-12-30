/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ssdma-test: unit tests of ssdma-loop's core against the in-memory fake (plan 4.B Task 7): the
   descriptor layout, design 1670's register map, ring arithmetic across the 16-bit wrap, loopback
   batches with scatter-gather on both sides, and the failure paths (a corrupted byte, a bad length,
   an unmapped buffer, a card that never answers, soft reset). Run by ci/host/bench-build.sh; prints
   each failed check and a total, and exits 1 on any failure. */
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ssdma.h"
#include "ssdma_fake.h"

#define IOVA 0x10000000ull
#define ARENA (4u << 20)
#define SRC 0x40000u
#define DST 0x220000u

static unsigned checks, fails;
#define T(cond, what)                                       \
  do {                                                      \
    checks++;                                               \
    if (!(cond)) {                                          \
      fails++;                                              \
      printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, what); \
    }                                                       \
  } while (0)

static struct ssdma_fake f;
static struct ssdma_dev d;
static struct ssdma_ring h, c;

static uint64_t rd(uint32_t off) { return d.rd(d.ctx, off); }

static void up(unsigned log2) {
  ssdma_fake_free(&f);
  if (ssdma_fake_init(&f, &d, ARENA, IOVA)) {
    printf("FAIL: the fake did not initialise\n");
    exit(1);
  }
  T(ssdma_check_id(&d) == 0, "BAR0 ID is SSPC v4 (the fake's default)");
  T(ssdma_reset(&d, 10) == 0, "soft reset finishes");
  T(ssdma_ring_init(&d, &h, SSDMA_OFF_R_H2C_BLK, log2, 0) == 0, "H2C ring set up");
  T(ssdma_ring_init(&d, &c, SSDMA_OFF_R_C2H_BLK, log2, 0x20000) == 0, "C2H ring set up");
  ssdma_enable(&d, 1, 1);
}

static int batch(unsigned npkt, const uint32_t *nsplit, const uint32_t *split, uint32_t c2h_buf,
                 struct ssdma_result *res) {
  struct ssdma_batch b = { npkt, nsplit, split, c2h_buf };
  return ssdma_run_batch(&d, &h, &c, &b, SRC, DST, 42, 50, res);
}

static void test_pack(void) {
  struct ssdma_desc a = { 0x1122334455667788ull, 0x40, SSDMA_FLAG_EOP, 0x80000040u }, b;
  uint8_t raw[32];
  int zero = 1;
  ssdma_desc_pack(raw, &a);
  T(raw[0x00] == 0x88 && raw[0x07] == 0x11, "address little-endian at 0x00-0x07");
  T(raw[0x08] == 0x40 && raw[0x0b] == 0x00, "length at 0x08-0x0B");
  T(raw[0x0c] == 0x01, "flags at 0x0C, EOP is bit 0");
  T(raw[0x10] == 0x40 && raw[0x13] == 0x80, "status at 0x10-0x13, DONE is bit 31");
  for (int i = 0x14; i < 0x20; i++) zero &= raw[i] == 0;
  T(zero, "bytes 0x14-0x1F are zero");
  ssdma_desc_unpack(&b, raw);
  T(b.addr == a.addr && b.len == a.len && b.flags == a.flags && b.status == a.status,
    "unpack inverts pack");
}

/* Design 1670's register map and formats: a package change that moves them fails here as well as
   in bench-build's header compare. */
static void test_map(void) {
  T(SSDMA_OFF_R_ID == 0x000 && SSDMA_OFF_R_SCRATCH == 0x008 && SSDMA_OFF_R_LINK == 0x010,
    "ID, SCRATCH, LINK at 0x000, 0x008, 0x010");
  T(SSDMA_OFF_R_CTRL == 0x020 && SSDMA_OFF_R_STATUS == 0x028 && SSDMA_OFF_R_CYCLES == 0x030,
    "CTRL, STATUS, CYCLES at 0x020, 0x028, 0x030");
  T(SSDMA_OFF_R_H2C_BLK == 0x100 && SSDMA_OFF_R_C2H_BLK == 0x200, "channel blocks at 0x100, 0x200");
  T(SSDMA_OFF_C_BASE == 0x00 && SSDMA_OFF_C_LOG2 == 0x08 && SSDMA_OFF_C_TAIL == 0x10 &&
        SSDMA_OFF_C_HEAD == 0x18,
    "RING_BASE, RING_LOG2, TAIL, HEAD at +0x00..+0x18");
  T(SSDMA_OFF_C_BYTES == 0x20 && SSDMA_OFF_C_BUSY == 0x28 && SSDMA_OFF_C_ERR == 0x30,
    "BYTES, BUSY_CYCLES, ERR at +0x20..+0x30");
  T(SSDMA_ID_VALUE == 0x5353504300000004ull && SSDMA_DESC_BYTES == 32 && SSDMA_MAX_LEN == 65536,
    "ID value, descriptor size, largest buffer");
  T(SSDMA_ST_DONE == 0x80000000u && SSDMA_ST_ERR == 0x40000000u && SSDMA_ST_EOP == 0x20000000u,
    "status bits 31, 30, 29");
  T(SSDMA_ERR_LEN == 1 && SSDMA_ERR_ADDR == 2 && SSDMA_ERR_FETCH == 3 && SSDMA_ERR_DATA == 4 &&
        SSDMA_ERR_STATUS == 5 && SSDMA_ERR_STARVED == 6,
    "error codes");
}

static void test_ring_math(void) {
  struct ssdma_ring r = { 0, 3, 0, 2, 65534 }; /* tail 2, head 65534: four out, across the wrap */
  T(ssdma_free(&r) == 4, "free slots across the 16-bit wrap");
  T(ssdma_slot(&r, 65535) == 7 && ssdma_slot(&r, 2) == 2, "a slot is its index mod 2^log2");
  r.tail = 65534;
  T(ssdma_free(&r) == 8, "an empty ring has every slot free");
}

static void test_loop(void) {
  static const uint32_t nsplit[] = { 1, 1, 2, 2, 1 };
  static const uint32_t split[] = { 8, 64, 592, 592, 8, 2392, 4096 };
  static const uint32_t nsplit1[] = { 4 };
  static const uint32_t split1[] = { 16384, 16384, 16384, 16384 };
  struct ssdma_result res;
  up(12);
  T(batch(5, nsplit, split, 256, &res) == 0 && res.errors == 0,
    "8, 64, 1184, 2400 and 4096 bytes, H2C split, back in 256-byte C2H buffers");
  T(res.bytes == 7752, "every byte came back");
  T(rd(SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_HEAD) == 7 && rd(SSDMA_OFF_R_C2H_BLK + SSDMA_OFF_C_HEAD) == 33,
    "HEAD: 7 H2C descriptors, 33 C2H buffers");
  T(batch(1, nsplit1, split1, 65536, &res) == 0 && res.errors == 0 && res.bytes == 65536,
    "one 64 KiB packet from four H2C buffers into one C2H buffer");
}

static void test_wrap(void) {
  static const uint32_t nsplit[] = { 2 };
  static const uint32_t split[] = { 32, 32 };
  struct ssdma_result res;
  uint64_t errors = 0;
  up(2);
  for (unsigned i = 0; i < 33000; i++) {
    if (batch(1, nsplit, split, 64, &res) != 0) {
      errors++;
      break;
    }
    errors += res.errors;
  }
  T(errors == 0, "33000 batches through 4-slot rings");
  T(rd(SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_HEAD) == (uint16_t)66000u, "H2C HEAD rolled past 2^16");
  T(h.head == (uint16_t)66000u && c.head == (uint16_t)33000u, "the host's indices roll with it");
}

static void test_corrupt(void) {
  static const uint32_t nsplit[] = { 1 };
  static const uint32_t split[] = { 1184 };
  struct ssdma_result res;
  up(12);
  f.corrupt = 1;
  T(batch(1, nsplit, split, 4096, &res) == 0, "a corrupted batch still completes");
  T(res.errors == 1 && strstr(res.first, "mismatch") != NULL, "the compare finds the one flipped byte");
}

static void test_bad_len(void) {
  static const uint32_t nsplit[] = { 1 };
  static const uint32_t bad[] = { 12 };
  static const uint32_t good[] = { 1184 };
  struct ssdma_result res;
  uint64_t err;
  up(12);
  T(batch(1, nsplit, bad, 4096, &res) == -1 && strstr(res.first, "H2C halted") != NULL,
    "a 12-byte buffer halts H2C");
  err = rd(SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_ERR);
  T((err & 0xff) == SSDMA_ERR_LEN && (err >> 16 & 0xffff) == 0, "ERR: ERR_LEN at descriptor 0");
  T((rd(SSDMA_OFF_R_STATUS) & 0x100) != 0 && (rd(SSDMA_OFF_R_CTRL) & 1) == 0,
    "STATUS shows H2C halted, and its enable is clear");
  T(ssdma_reset(&d, 10) == 0, "soft reset");
  T(rd(SSDMA_OFF_R_STATUS) == 0 && rd(SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_ERR) == 0,
    "soft reset clears the halt and ERR");
  T(ssdma_ring_init(&d, &h, SSDMA_OFF_R_H2C_BLK, 12, 0) == 0 &&
        ssdma_ring_init(&d, &c, SSDMA_OFF_R_C2H_BLK, 12, 0x20000) == 0,
    "rings set up again");
  ssdma_enable(&d, 1, 1);
  T(batch(1, nsplit, good, 4096, &res) == 0 && res.errors == 0, "a good batch after the reset");
}

static void test_bad_iova(void) {
  struct ssdma_desc x = { 0, 0, 0, 0 };
  up(12);
  ssdma_post(&d, &h, IOVA + ARENA + 0x100000u, 4096, SSDMA_FLAG_EOP);
  ssdma_doorbell(&d, &h);
  T(ssdma_reap(&d, &h, &x) == 1 && (x.status & SSDMA_ST_ERR) != 0,
    "a buffer outside the arena comes back with ERR");
  T((rd(SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_ERR) & 0xff) == SSDMA_ERR_DATA, "ERR_DATA: the IOMMU-fault path");
}

static void test_timeout(void) {
  static const uint32_t nsplit[] = { 1 };
  static const uint32_t split[] = { 64 };
  struct ssdma_result res;
  uint64_t t0;
  up(12);
  f.stall = 1;
  t0 = ssdma_now_ns();
  T(batch(1, nsplit, split, 64, &res) == -1 && strstr(res.first, "timeout") != NULL,
    "a card that never answers times out");
  T(ssdma_now_ns() - t0 < 1000000000u, "within a second (the timeout is 50 ms)");
}

static void test_reset_counters(void) {
  static const uint32_t nsplit[] = { 1 };
  static const uint32_t split[] = { 4096 };
  struct ssdma_result res;
  up(12);
  T(batch(1, nsplit, split, 4096, &res) == 0 && rd(SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_BYTES) == 4096,
    "BYTES counts the payload");
  T(ssdma_reset(&d, 10) == 0, "soft reset");
  T(rd(SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_BYTES) == 0 && rd(SSDMA_OFF_R_C2H_BLK + SSDMA_OFF_C_HEAD) == 0 &&
        rd(SSDMA_OFF_R_CTRL) == 0,
    "soft reset clears BYTES, HEAD and the enables");
}

/* plan 6.B Task 11: the IDs the tool accepts */
static void test_versions(void) {
  T(ssdma_id_version(0x5353504300000002ull) == 2, "SSPC v2 accepted (build 912)");
  T(ssdma_id_version(0x5353504300000003ull) == 3, "SSPC v3 accepted");
  T(ssdma_id_version(0x5353504300000004ull) == 4, "SSPC v4 accepted (plan 7.C)");
  T(ssdma_id_version(0x5353504300000001ull) < 0 && ssdma_id_version(0x5353504300000005ull) < 0,
    "SSPC v1 and v5 refused");
  T(ssdma_id_version(0) < 0 && ssdma_id_version(~0ull) < 0, "0 and all-ones refused");
  up(4);
  f.version = 2;
  T(ssdma_check_id(&d) == 0 && rd(SSDMA_OFF_R_ID) == 0x5353504300000002ull, "the fake can be a v2 card");
  d.wr(d.ctx, SSDMA_OFF_R_IRQ_EN, 3);
  T(rd(SSDMA_OFF_R_IRQ_EN) == 0 && rd(SSDMA_OFF_R_IRQ_PEND) == 0, "a v2 card has no IRQ_EN or IRQ_PEND");
}

/* plan 6.B Task 11: IRQ_EN, IRQ_PEND and the MSI edge, as dma-irq checks them on the RTL */
static void test_irq(void) {
  static const uint32_t nsplit[] = { 1, 1, 1 };
  static const uint32_t split[] = { 64, 64, 64 };
  static const uint32_t bad_split[] = { 12 };
  struct ssdma_result res;
  up(4);
  T(d.irq_wait != NULL, "the fake has an MSI to wait on");
  T(rd(SSDMA_OFF_R_IRQ_EN) == 0 && rd(SSDMA_OFF_R_IRQ_PEND) == 0, "IRQ_EN and IRQ_PEND reset to 0");
  d.wr(d.ctx, SSDMA_OFF_R_IRQ_EN, 0xff);
  T(rd(SSDMA_OFF_R_IRQ_EN) == 3, "IRQ_EN keeps bits [1:0]");
  T(rd(SSDMA_OFF_R_IRQ_HOLD) == 0, "IRQ_HOLD resets to 0 (plan 7.C)");
  d.wr(d.ctx, SSDMA_OFF_R_IRQ_HOLD, 0xffff);
  T(rd(SSDMA_OFF_R_IRQ_HOLD) == 0x3ff, "IRQ_HOLD keeps bits [9:0]");
  d.wr(d.ctx, SSDMA_OFF_R_IRQ_HOLD, 0);
  d.wr(d.ctx, SSDMA_OFF_R_IRQ_EN, 0);
  d.wr(d.ctx, SSDMA_OFF_R_IRQ_PEND, 3);
  T(rd(SSDMA_OFF_R_IRQ_PEND) == 0, "IRQ_PEND can't be set by a write");
  T(batch(1, nsplit, split, 64, &res) == 0, "a packet");
  T(rd(SSDMA_OFF_R_IRQ_PEND) == SSDMA_IRQ_C2H, "a C2H EOP sets IRQ_PEND[0]");
  T(d.irq_wait(d.ctx, 0) == 0, "no MSI while IRQ_EN is 0");
  d.wr(d.ctx, SSDMA_OFF_R_IRQ_EN, SSDMA_IRQ_C2H);
  T(d.irq_wait(d.ctx, 0) == 1, "IRQ_EN[0] written with IRQ_PEND[0] set: one MSI");
  d.wr(d.ctx, SSDMA_OFF_R_IRQ_EN, SSDMA_IRQ_C2H);
  T(batch(3, nsplit, split, 64, &res) == 0 && d.irq_wait(d.ctx, 0) == 0,
    "IRQ_EN written again, and three packets while IRQ_PEND stays set: no MSI");
  d.wr(d.ctx, SSDMA_OFF_R_IRQ_PEND, 0);
  T(rd(SSDMA_OFF_R_IRQ_PEND) == SSDMA_IRQ_C2H, "writing 0 clears nothing");
  d.wr(d.ctx, SSDMA_OFF_R_IRQ_PEND, SSDMA_IRQ_C2H);
  T(rd(SSDMA_OFF_R_IRQ_PEND) == 0 && d.irq_wait(d.ctx, 0) == 0, "write 1 to clear; no MSI for a clear");
  T(batch(3, nsplit, split, 64, &res) == 0 && d.irq_wait(d.ctx, 0) == 1, "three packets after the clear: one MSI");
  d.wr(d.ctx, SSDMA_OFF_R_IRQ_PEND, SSDMA_IRQ_C2H);
  d.wr(d.ctx, SSDMA_OFF_R_IRQ_EN, SSDMA_IRQ_C2H | SSDMA_IRQ_HALT);
  T(batch(1, nsplit, bad_split, 64, &res) == -1, "a 12-byte buffer halts H2C");
  T(rd(SSDMA_OFF_R_IRQ_PEND) == SSDMA_IRQ_HALT && d.irq_wait(d.ctx, 0) == 1, "the halt sets IRQ_PEND[1]: one MSI");
  T(ssdma_reset(&d, 10) == 0 && rd(SSDMA_OFF_R_IRQ_EN) == 0 && rd(SSDMA_OFF_R_IRQ_PEND) == 0,
    "soft reset clears IRQ_EN and IRQ_PEND");
}

int main(void) {
  test_pack();
  test_map();
  test_ring_math();
  test_loop();
  test_wrap();
  test_corrupt();
  test_bad_len();
  test_bad_iova();
  test_timeout();
  test_reset_counters();
  test_versions();
  test_irq();
  ssdma_fake_free(&f);
  printf("ssdma-test: %u checks, %u failed\n", checks, fails);
  return fails ? 1 : 0;
}
