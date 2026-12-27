/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_fake.c: see ss_fake.h. */
#include "ss_fake.h"

#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "ss_mlkem_prog_exec.h"

#define FAKE_IOVA 0x10000000ull

struct fake_job { /* the driver's struct ssc, in miniature */
  uint64_t user_tag;
  uint8_t *out;
  uint32_t out_len;
};

static uint64_t f_rd(void *ctx, u32 off) {
  struct ss_fake *f = ctx;
  return f->dev.rd(f->dev.ctx, off);
}

static void f_wr(void *ctx, u32 off, u64 v) {
  struct ss_fake *f = ctx;
  f->dev.wr(f->dev.ctx, off, v);
}

static u64 f_now(void *ctx) {
  struct timespec t;
  (void)ctx;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (u64)t.tv_sec * 1000000000u + (u64)t.tv_nsec;
}

static void f_delay(void *ctx, unsigned int us) {
  struct timespec t = {0, (long)us * 1000};
  (void)ctx;
  nanosleep(&t, NULL);
}

static int f_push(struct ss_fake *f, struct ss_cpl c) {
  if (f->qt == f->qcap) {
    if (f->qh > 0) { /* slide the live part down before growing */
      memmove(f->q, f->q + f->qh, (f->qt - f->qh) * sizeof *f->q);
      f->qt -= f->qh;
      f->qh = 0;
    }
    if (f->qt == f->qcap) {
      size_t cap = f->qcap ? f->qcap * 2 : 64;
      struct ss_cpl *q = realloc(f->q, cap * sizeof *q);
      if (!q) return -1;
      f->q = q;
      f->qcap = cap;
    }
  }
  f->q[f->qt++] = c;
  return 0;
}

/* plat->done: what the driver's ss_done and REAP do together, done at once in-process */
static void f_done(void *ctx, void *owner, void *priv, int err, const u8 *rsp, u32 len) {
  struct ss_fake *f = ctx;
  struct fake_job *j = priv;
  struct ss_cpl c = {j->user_tag, -err, len};
  (void)owner;
  if (!err) {
    memcpy(j->out, rsp, len < j->out_len ? len : j->out_len);
    if (len > j->out_len) c.err = EMSGSIZE;
  }
  free(j);
  if (f_push(f, c)) abort(); /* out of memory in a test */
}

int ss_fake_init(struct ss_fake *f, int engine, unsigned log2, uint64_t timeout_ns) {
  size_t n = (size_t)1 << log2, dpage = (n * 32 + 4095) & ~(size_t)4095, arena, off;
  int ch, rc;
  memset(f, 0, sizeof *f);
  if (log2 < 1 || log2 > 12) return -EINVAL;
  arena = 2 * dpage + 2 * n * SS_RING_BUF_BYTES;
  if (ssdma_fake_init(&f->card, &f->dev, arena, FAKE_IOVA)) return -ENOMEM;
  if (engine) f->card.engine = ss_mlkem_prog_job;
  f->jobs = calloc(n, sizeof *f->jobs);
  if (!f->jobs) return -ENOMEM;
  off = 0;
  for (ch = 0; ch < 2; ch++) {
    f->mem.desc[ch] = f->dev.arena + off;
    f->mem.desc_bus[ch] = FAKE_IOVA + off;
    off += dpage;
  }
  for (ch = 0; ch < 2; ch++) {
    f->buf[ch] = calloc(n, sizeof *f->buf[ch]);
    f->bus[ch] = calloc(n, sizeof *f->bus[ch]);
    if (!f->buf[ch] || !f->bus[ch]) return -ENOMEM;
    for (size_t i = 0; i < n; i++) {
      f->buf[ch][i] = f->dev.arena + off;
      f->bus[ch][i] = FAKE_IOVA + off;
      off += SS_RING_BUF_BYTES;
    }
    f->mem.buf[ch] = f->buf[ch];
    f->mem.buf_bus[ch] = f->bus[ch];
  }
  f->plat = (struct ss_ring_plat){f, f_rd, f_wr, f_now, f_delay, f_done};
  rc = ss_ring_init(&f->ring, &f->plat, &f->mem, f->jobs, log2, timeout_ns);
  if (rc) return rc;
  rc = ss_ring_probe_image(&f->ring);
  if (rc < 0) return rc;
  f->image = rc;
  return 0;
}

void ss_fake_free(struct ss_fake *f) {
  if (!f->ring.dead && f->jobs) ss_ring_shutdown(&f->ring, -ENODEV);
  f->qh = f->qt = 0; /* shutdown's ENODEV completions go nowhere */
  free(f->q);
  for (int ch = 0; ch < 2; ch++) {
    free(f->buf[ch]);
    free(f->bus[ch]);
  }
  free(f->jobs);
  ssdma_fake_free(&f->card);
  memset(f, 0, sizeof *f);
}

int ss_fake_submit(struct ss_fake *f, const struct ss_job *jobs, unsigned n) {
  unsigned ok = 0;
  int rc = 0;
  if (n == 0 || n > SS_MAX_BATCH) return -EINVAL;
  for (unsigned i = 0; i < n; i++) {
    const struct ss_job *j = &jobs[i];
    struct fake_job *fj;
    u8 *b;
    if (j->in_len < SS_RING_MIN_JOB || j->in_len > SS_MAX_JOB_BYTES || j->in_len % 8) {
      rc = -EINVAL;
      break;
    }
    if (f->ring.dead) {
      rc = -ENODEV;
      break;
    }
    if (!(b = ss_ring_reserve(&f->ring))) break;
    if (!(fj = malloc(sizeof *fj))) {
      rc = -ENOMEM;
      break;
    }
    fj->user_tag = j->user_tag;
    fj->out = (uint8_t *)(uintptr_t)j->out;
    fj->out_len = j->out_len < SS_MAX_JOB_BYTES ? j->out_len : SS_MAX_JOB_BYTES;
    memcpy(b, (const void *)(uintptr_t)j->in, j->in_len);
    if ((rc = ss_ring_commit(&f->ring, f, fj, j->in_len))) {
      free(fj);
      break;
    }
    ok++;
  }
  if (ok) ss_ring_doorbell(&f->ring);
  return ok ? (int)ok : rc;
}

int ss_fake_reap(struct ss_fake *f, struct ss_cpl *out, unsigned max) {
  unsigned n = 0;
  if (!f->ring.dead) ss_ring_reap(&f->ring);
  while (n < max && f->qh < f->qt) out[n++] = f->q[f->qh++];
  if (n == 0 && f->ring.dead) return -ENODEV;
  return (int)n;
}
