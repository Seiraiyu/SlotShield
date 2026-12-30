/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_prov_open_fake.c: ss_prov_open() on ss 6's in-process fake card, with faults a test can switch
   on (design 1829, "Testing approach"). Built only into the test module, never installed. */
#include "ss_prov_open_fake.h"

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#include "ss_fake.h"
#include "ss_prov.h"

struct wrap {
  ss_ctx *in;
  int fd;               /* the stand-in for the device node, or -1 */
  int losses;           /* ctl's count when this opened */
  uint64_t ghost;       /* jobs "another process" finished */
  uint64_t due, room;   /* when the answer is ready, and when the ring takes the job (lag_ms, full_ms) */
  int out;              /* jobs sent and not yet answered: 0 or 1 */
  uint64_t work;        /* how long the last submit computed: a real one only queues the job */
  struct ss_job last;   /* the provider sends one job at a time */
};

/* ss 5's program interpreter keeps its state in statics, so one fake card runs at a time */
static pthread_mutex_t one = PTHREAD_MUTEX_INITIALIZER;

static struct ss_fake_ctl *ctl(void) {
  static struct ss_fake_ctl none, *_Atomic at;
  struct ss_fake_ctl *c = atomic_load(&at);
  if (!c) {
    const char *path = getenv("SS_FAKE_CTL");
    int fd = path ? open(path, O_RDWR | O_CLOEXEC) : -1;
    c = fd < 0 ? &none : mmap(NULL, sizeof *c, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (fd >= 0) close(fd);
    if (c == MAP_FAILED) abort();
    atomic_store(&at, c);
  }
  return c;
}

static void enter(void) {
  pthread_mutex_lock(&one);
  ctl()->inside++;
}

static void leave(void) {
  ctl()->inside--;
  pthread_mutex_unlock(&one);
}

static int take(_Atomic int *n) { /* one of n, if any are left */
  int v = atomic_load(n);
  while (v > 0)
    if (atomic_compare_exchange_weak(n, &v, v - 1)) return 1;
  return 0;
}

static uint64_t now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000000000u + (uint64_t)t.tv_nsec;
}

static void sleep_ns(uint64_t ns) {
  struct timespec t = {(time_t)(ns / 1000000000u), (long)(ns % 1000000000u)};
  nanosleep(&t, NULL);
}

static int gone(const struct wrap *w) { return ctl()->mode == SS_FAKE_GONE || w->losses != ctl()->losses; }

static int w_info(void *b, struct ss_info *i) {
  struct wrap *w = b;
  int r = ss_info(w->in, i);
  if (ctl()->mode == SS_FAKE_SLOW || ctl()->lag_ms) w->ghost++;
  if (gone(w)) i->flags |= SS_INFO_DEAD;
  i->completed += w->ghost;
  return r;
}

static int w_submit(void *b, const struct ss_job *j, unsigned n) {
  struct wrap *w = b;
  uint64_t t0;
  int r;
  if (gone(w)) return -ENODEV;
  if (ctl()->mode == SS_FAKE_BUSY) return 0;
  if (ctl()->full_ms) {
    if (!w->room) w->room = now_ns() + (uint64_t)ctl()->full_ms * 1000000u;
    if (now_ns() < w->room) return 0;
    ctl()->full_ms = 0; /* the ring is the card's, so the next context finds it with room */
  }
  t0 = now_ns();
  enter();
  r = ss_submit(w->in, j, n);
  leave();
  w->work = now_ns() - t0;
  if (r > 0) {
    w->last = j[0];
    w->due = now_ns() + (uint64_t)ctl()->lag_ms * 1000000u;
    ctl()->jobs += r;
    if (take(&ctl()->lose_in) && !ctl()->lose_in) ctl()->losses++;
    w->out += r;
  }
  return r;
}

static int w_reap(void *b, struct ss_cpl *out, unsigned max, unsigned min, uint64_t ns) {
  struct wrap *w = b;
  int r;
  uint64_t now = now_ns(), until = now + ns, end = until - w->work, seen = ctl()->latest;
  if (gone(w)) return -ENODEV;
  while (seen < end && !atomic_compare_exchange_weak(&ctl()->latest, &seen, end)) {}
  if (ctl()->mode == SS_FAKE_SLOW || ctl()->mode == SS_FAKE_STUCK || until < w->due) {
    sleep_ns(ns);
    return 0;
  }
  if (now < w->due) sleep_ns(w->due - now);
  enter();
  r = ss_reap(w->in, out, max, min, ns);
  leave();
  if (r > 0) w->out -= r;
  for (int i = 0; i < r; i++) {
    uint8_t *rsp = (uint8_t *)(uintptr_t)w->last.out;
    if (take(&ctl()->op_err_n)) {
      out[i].err = ctl()->op_err;
      out[i].len = 0;
    }
    if (out[i].err == EIO || out[i].err == ETIMEDOUT) { /* the driver reset the card, with this job on it */
      ctl()->lost++;
      ctl()->resets++;
      if (out[i].err == ETIMEDOUT) ctl()->timeouts++;
    } else {
      ctl()->done++;
    }
    if (!out[i].len) continue; /* no answer to spoil */
    if (take(&ctl()->garble_n)) rsp[0] ^= 1;
    if (take(&ctl()->corrupt_n)) rsp[out[i].len - 1] ^= 1;
  }
  return r;
}

static int w_fd(void *b) {
  (void)b;
  return -1;
}

static void w_close(void *b) {
  struct wrap *w = b;
  ctl()->closes++;
  /* a job that nobody waited for: the driver counts it when the card finishes it, and a lost card never does */
  *(gone(w) ? &ctl()->lost : &ctl()->done) += w->out;
  enter();
  ss_close(w->in);
  leave();
  if (w->fd >= 0) close(w->fd);
  free(w);
}

static const struct ss_backend w_ops = {w_info, w_submit, w_reap, w_fd, w_close};

ss_ctx *ss_prov_open(const char *device) {
  struct wrap *w;
  ss_ctx *c = NULL;
  int fd = -1;
  sleep_ns((uint64_t)ctl()->open_ms * 1000000u);
  if (ctl()->open_err) {
    errno = ctl()->open_err;
    return NULL;
  }
  /* with a `device` setting, that file must be there and stays open, as the real node does */
  if (device[0] && (fd = open(device, O_RDWR | O_CLOEXEC)) < 0) return NULL;
  if (!(w = calloc(1, sizeof *w))) {
    if (fd >= 0) close(fd);
    return NULL;
  }
  w->fd = fd;
  w->losses = ctl()->losses;
  enter();
  w->in = ss_fake_open(!ctl()->loopback, 4, NULL);
  leave();
  if (w->in) c = ss_open_backend(&w_ops, w);
  if (!c) {
    if (fd >= 0) close(fd);
    free(w);
    errno = ENOMEM;
    return NULL;
  }
  ctl()->opens++;
  return c;
}
