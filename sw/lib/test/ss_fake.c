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

/* An answer the soft reset left inside PF_PCIE reaches memory, with its status, in C2H slot 0 */
static void f_land(struct ss_fake *f) {
  uint32_t st = (uint32_t)SSDMA_ST_DONE | (uint32_t)SSDMA_ST_EOP | 64u;
  memset(f->buf[1][0], 0xA5, 64);
  memcpy(f->mem.desc[1] + 0x10, &st, sizeof st);
  f->straggler = 0;
}

static uint64_t f_rd(void *ctx, u32 off) {
  struct ss_fake *f = ctx;
  return f->dev.rd(f->dev.ctx, off);
}

static void f_wr(void *ctx, u32 off, u64 v) {
  struct ss_fake *f = ctx;
  if (off == SSDMA_OFF_R_CTRL && (v & 0x100u)) {
    f->resets++;
    if (f->straggler) f->straggler = 2;
  }
  f->dev.wr(f->dev.ctx, off, v);
  /* nobody waited for it: it lands once the rings are set up again */
  if (off == SSDMA_OFF_R_CTRL && !(v & 0x100u) && f->straggler == 2) f_land(f);
}

static u64 f_now(void *ctx) {
  struct timespec t;
  (void)ctx;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (u64)t.tv_sec * 1000000000u + (u64)t.tv_nsec;
}

static void f_delay(void *ctx, unsigned int us) {
  struct ss_fake *f = ctx;
  struct timespec t = {0, (long)us * 1000};
  nanosleep(&t, NULL);
  if (f->straggler == 2 && us >= SS_RING_DRAIN_US) f_land(f);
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

/* plat->done: what the driver's ss_cdev_done and REAP do together, done at once in-process */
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

/* The driver turns bus mastering off and flushes. Until then a stuck card can still write. */
static void f_dma_off(void *ctx) {
  struct ss_fake *f = ctx;
  if (f->late) memset(f->buf[1][0], 0xA5, 64);
  f->late = 0;
  f->card.en = 0;
  f->dma_offs++;
}

/* The driver turns bus mastering on. What a stuck card still held goes out at once. */
static void f_dma_on(void *ctx) {
  struct ss_fake *f = ctx;
  if (f->held) memset(f->held, 0xA5, 64);
  f->held = NULL;
  f->on_quiet = f->resets > 0 && !(f->dev.rd(f->dev.ctx, SSDMA_OFF_R_CTRL) & 0x103u);
  f->dma_ons++;
}

int ss_fake_setup(struct ss_fake *f, int engine, unsigned log2) {
  size_t n = (size_t)1 << log2, dpage = (n * 32 + 4095) & ~(size_t)4095, arena, off;
  int ch;
  memset(f, 0, sizeof *f);
  if (log2 < 1 || log2 > 12) return -EINVAL;
  arena = 2 * dpage + (2 * n + SS_FAKE_SPARES) * SS_RING_BUF_BYTES;
  if (ssdma_fake_init(&f->card, &f->dev, arena, FAKE_IOVA)) return -ENOMEM;
  if (engine) f->card.engine = ss_mlkem_prog_job;
  if (engine) f->card.eng_count = 8;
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
  for (int i = 0; i < SS_FAKE_SPARES; i++) {
    f->spare[i] = f->dev.arena + off;
    f->spare_bus[i] = FAKE_IOVA + off;
    off += SS_RING_BUF_BYTES;
  }
  f->plat = (struct ss_ring_plat){f, f_rd, f_wr, f_now, f_delay, f_done, f_dma_off, f_dma_on};
  return 0;
}

int ss_fake_start(struct ss_fake *f, unsigned log2, uint64_t timeout_ns) {
  int rc;
  rc = ss_ring_init(&f->ring, &f->plat, &f->mem, f->jobs, log2, timeout_ns);
  if (rc) return rc;
  rc = ss_ring_probe_image(&f->ring);
  if (rc < 0) return rc;
  f->image = rc;
  return 0;
}

int ss_fake_init(struct ss_fake *f, int engine, unsigned log2, uint64_t timeout_ns) {
  int rc = ss_fake_setup(f, engine, log2);
  return rc ? rc : ss_fake_start(f, log2, timeout_ns);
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

/* As the driver's ss_ioctl_submit: chunks of up to a set of spares, copied first and then posted */
int ss_fake_submit(struct ss_fake *f, const struct ss_job *jobs, unsigned n) {
  struct fake_job *fj[SS_FAKE_SPARES];
  unsigned ok = 0;
  int rc = 0;
  if (n == 0 || n > SS_MAX_BATCH) return -EINVAL;
  while (ok < n && !rc) {
    unsigned want = n - ok < SS_FAKE_SPARES ? n - ok : SS_FAKE_SPARES, room, k, i;
    if (f->ring.dead) {
      rc = -ENODEV;
      break;
    }
    room = ss_ring_file_room(&f->ring, f->ring.inflight, (u32)(f->qt - f->qh));
    if (room > want) room = want;
    room = ss_ring_room(&f->ring, room);
    if (!room) break;
    for (k = 0; k < room; k++) {
      const struct ss_job *j = &jobs[ok + k];
      if (j->in_len < SS_RING_MIN_JOB || j->in_len > SS_MAX_JOB_BYTES || j->in_len % 8) {
        rc = -EINVAL;
        break;
      }
      if (!(fj[k] = malloc(sizeof **fj))) {
        rc = -ENOMEM;
        break;
      }
      fj[k]->user_tag = j->user_tag;
      fj[k]->out = (uint8_t *)(uintptr_t)j->out;
      fj[k]->out_len = j->out_len < SS_MAX_JOB_BYTES ? j->out_len : SS_MAX_JOB_BYTES;
      memcpy(f->spare[k], (const void *)(uintptr_t)j->in, j->in_len);
    }
    for (i = 0; i < k; i++) {
      int e = ss_ring_post(&f->ring, f, fj[i], jobs[ok + i].in_len, &f->spare[i], &f->spare_bus[i]);
      if (e) abort(); /* there was room, and nothing else runs here */
    }
    if (i) ss_ring_doorbell(&f->ring);
    ok += i;
  }
  return ok ? (int)ok : rc;
}

int ss_fake_reap(struct ss_fake *f, struct ss_cpl *out, unsigned max) {
  unsigned n = 0;
  if (!f->ring.dead) ss_ring_reap(&f->ring);
  while (n < max && f->qh < f->qt) out[n++] = f->q[f->qh++];
  if (n == 0 && f->ring.dead) return -ENODEV;
  return (int)n;
}

/* ---- the library backend (plan 6.A Task 15) ---- */
static int fb_info(void *b, struct ss_info *i) {
  struct ss_fake *f = b;
  memset(i, 0, sizeof *i);
  i->uapi_version = SS_UAPI_VERSION;
  i->regs_version = (uint32_t)f->ring.version;
  i->bar0_id = f->dev.rd(f->dev.ctx, SSDMA_OFF_R_ID);
  i->image = (uint32_t)f->image;
  i->mode = SS_MODE_POLL;
  i->ring_slots = f->ring.n;
  i->max_job_bytes = SS_MAX_JOB_BYTES;
  i->flags = f->ring.dead ? SS_INFO_DEAD : 0;
  i->inflight = f->ring.inflight;
  i->submitted = f->ring.st.submitted;
  i->completed = f->ring.st.completed;
  i->timeouts = f->ring.st.timeouts;
  i->resets = f->ring.st.resets;
  i->ring_errors = f->ring.st.ring_errors;
  i->mid_answer = f->ring.st.mid_answer;
  return 0;
}

static int fb_submit(void *b, const struct ss_job *jobs, unsigned n) { return ss_fake_submit(b, jobs, n); }

/* The driver's blocking REAP, in-process: reap until min arrive, nothing more can, or time is up */
static int fb_reap(void *b, struct ss_cpl *out, unsigned max, unsigned min, uint64_t timeout_ns) {
  struct ss_fake *f = b;
  uint64_t end = f_now(NULL) + (timeout_ns == SS_REAP_FOREVER ? 3600000000000ull : timeout_ns);
  unsigned got = 0;
  for (;;) {
    int r = ss_fake_reap(f, out + got, max - got);
    if (r < 0) return got ? (int)got : r;
    got += (unsigned)r;
    if (got >= min || got == max) return (int)got;
    if (f->ring.inflight == 0 && f->qh == f->qt) return (int)got;
    if (f_now(NULL) > end) return (int)got;
    f_delay(f, 10);
  }
}

static int fb_fd(void *b) {
  (void)b;
  return -1;
}

static void fb_close(void *b) {
  ss_fake_free(b);
  free(b);
}

static const struct ss_backend fb_ops = {fb_info, fb_submit, fb_reap, fb_fd, fb_close};

ss_ctx *ss_fake_open(int engine, unsigned log2, struct ss_fake **out) {
  struct ss_fake *f = malloc(sizeof *f);
  ss_ctx *c;
  if (!f) return NULL;
  if (ss_fake_init(f, engine, log2, 1000000000ull)) {
    free(f); /* a half-built fake leaks in a failing test rather than risk freeing it */
    return NULL;
  }
  if (!(c = ss_open_backend(&fb_ops, f))) {
    fb_close(f);
    return NULL;
  }
  if (out) *out = f;
  return c;
}
