/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_traffic.c: see ss_traffic.h. */
#include "ss_traffic.h"

#include <errno.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "ss_mlkem.h"
#include "ss_mlkem_prog_exec.h"

#define WIN 64u     /* jobs a process keeps on the card */
#define REAP_MIN 16u /* and it refills when this many are back: 48 are left, three for each of 8 engines' two banks */
#define SEC 1000000000ull
#define RESETS 32768u /* resets whose failed jobs are counted one by one */
#define POISON 0xa5 /* what an answer's buffer holds before each job, so an answer of an earlier job can't stay in it */

struct ss_gold ss_gold[SS_GOLD];

/* What the processes share. begun and ended count engine resets, so a process can tell whether one of its
   jobs was on the card during a reset. That makes ENGINE_FAULT without a cause an error, not a statistic. */
struct shared {
  _Atomic uint64_t ready, go, stop, begun, ended, unsure;
  _Atomic uint32_t hit[RESETS]; /* ENGINE_FAULT answers by engine reset */
  struct {
    uint64_t good[4], fault, twice, bad, t0, t1;
  } w[SS_WORKERS];
};
static struct shared *sh;

static uint64_t now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * SEC + (uint64_t)t.tv_nsec;
}

static void nap(void) { nanosleep(&(struct timespec){0, 200000}, NULL); }

static uint32_t le32(const uint8_t *b) {
  return (uint32_t)b[0] | (uint32_t)b[1] << 8 | (uint32_t)b[2] << 16 | (uint32_t)b[3] << 24;
}

static uint64_t xs(uint64_t *s) {
  *s ^= *s << 13;
  *s ^= *s >> 7;
  *s ^= *s << 17;
  return *s;
}

int ss_gold_init(uint64_t seed) {
  static uint8_t ek[SS_EK_BYTES], dk[SS_DK_BYTES], ct[SS_CT_BYTES], k[32], r[96], rsp[SS_RSP_MAX];
  uint64_t s = seed ? seed : 1;
  for (unsigned i = 0; i < SS_GOLD; i++) {
    struct ss_gold *g = &ss_gold[i];
    uint8_t *p = g->req + 8;
    for (unsigned b = 0; b < sizeof r; b += 8) {
      uint64_t v = xs(&s);
      memcpy(r + b, &v, 8);
    }
    ss_mlkem768_keygen_internal(ek, dk, r, r + 32);
    ss_mlkem768_encaps_internal(k, ct, ek, r + 64);
    g->op = SS_OP_KEYGEN + i % 3;
    if (g->op == SS_OP_KEYGEN) {
      memcpy(p, r, 64);
      memcpy(g->pay, ek, sizeof ek);
      memcpy(g->pay + sizeof ek, dk, sizeof dk);
      g->in_len = SSMLKEM_REQ_WORDS_KEYGEN * 8u;
      g->len = SSMLKEM_RSP_WORDS_KEYGEN * 8u;
    } else if (g->op == SS_OP_ENCAPS) {
      memcpy(p, ek, sizeof ek);
      memcpy(p + sizeof ek, r + 64, 32);
      memcpy(g->pay, ct, sizeof ct);
      memcpy(g->pay + sizeof ct, k, 32);
      g->in_len = SSMLKEM_REQ_WORDS_ENCAPS * 8u;
      g->len = SSMLKEM_RSP_WORDS_ENCAPS * 8u;
    } else {
      memcpy(p, dk, sizeof dk);
      memcpy(p + sizeof dk, ct, sizeof ct);
      memcpy(g->pay, k, 32);
      g->in_len = SSMLKEM_REQ_WORDS_DECAPS * 8u;
      g->len = SSMLKEM_RSP_WORDS_DECAPS * 8u;
    }
    g->req[0] = SSMLKEM_REQ_MAGIC & 0xff;
    g->req[1] = SSMLKEM_REQ_MAGIC >> 8;
    g->req[2] = SSMLKEM_VERSION;
    g->req[3] = (uint8_t)g->op;
    if (ss_mlkem_prog_job(g->req, g->in_len, rsp) != g->len || rsp[8] != SSMLKEM_ST_OK ||
        memcmp(rsp + 16, g->pay, g->len - 16)) {
      printf("CHECK FAILED golden job %u: the golden model and the engine's program disagree\n", i);
      return -1;
    }
    memcpy(g->w1, rsp + 8, 8);
  }
  return 0;
}

/* The golden job for a process's x-th one: all of them in turn, or one op's eight */
static const struct ss_gold *pick(unsigned op, uint64_t x) {
  return &ss_gold[op ? x % (SS_GOLD / 3) * 3 + op - SS_OP_KEYGEN : x % SS_GOLD];
}

static void bad(unsigned me, const char *what, const struct ss_gold *g, long a, long b) {
  if (sh->w[me].bad++ < 5) printf("CHECK FAILED process %u, op %u: %s (%ld, %ld)\n", me, g ? g->op : 0, what, a, b);
}

/* One process's raw jobs: WIN slots, refilled as they come back, in whatever order that is */
struct raw_slot {
  const struct ss_gold *g;
  uint64_t ended; /* the engine resets that were over when it was sent */
  int busy;
  uint8_t in[SS_REQ_MAX], out[SS_RSP_MAX];
};

/* 1 if this was the answer to a job that is out */
static unsigned raw_take(unsigned me, struct raw_slot *s, const struct ss_cpl *p) {
  struct raw_slot *x = p->user_tag < WIN ? &s[p->user_tag] : NULL;
  const uint8_t *o;
  if (!x || !x->busy) {
    bad(me, "an answer to no job of ours: tag, err", x ? x->g : NULL, (long)p->user_tag, p->err);
    return 0;
  }
  x->busy = 0;
  o = x->out;
  if (p->err) bad(me, "the driver failed the job: err, len", x->g, p->err, p->len);
  else if (p->len < 16 || o[0] != (SSMLKEM_RSP_MAGIC & 0xff) || o[1] != SSMLKEM_RSP_MAGIC >> 8 ||
           o[2] != SSMLKEM_VERSION || o[3] != x->g->op || memcmp(o + 4, x->in + 4, 4))
    bad(me, "not this job's header: len, op", x->g, p->len, o[3]);
  else if (o[8] == SSMLKEM_ST_ENGINE_FAULT && p->len == 16) {
    uint64_t b = atomic_load(&sh->begun);
    if (b > x->ended) {
      sh->w[me].fault++;
      if (b == x->ended + 1 && b <= RESETS) atomic_fetch_add(&sh->hit[b - 1], 1);
      else atomic_fetch_add(&sh->unsure, 1);
    } else bad(me, "ENGINE_FAULT, and no engine was reset while the job was on the card", x->g, 0, 0);
  } else if (p->len != x->g->len || memcmp(o + 16, x->g->pay, x->g->len - 16))
    bad(me, "a wrong answer: len, status", x->g, p->len, o[8]);
  else if (memcmp(o + 8, x->g->w1, 8))
    bad(me, "the status or a cycle count isn't the engine model's: job_cycles, and the model's", x->g,
        (long)le32(o + 12), (long)le32(x->g->w1 + 4));
  else {
    sh->w[me].good[0]++;
    sh->w[me].good[x->g->op]++;
  }
  return 1;
}

static void raw_work(ss_ctx *c, const struct ss_traffic *t, unsigned me) {
  struct raw_slot *s = calloc(WIN, sizeof *s);
  struct ss_job j[WIN];
  struct ss_cpl p[WIN];
  unsigned held = 0, out = 0; /* jobs made and not accepted yet; accepted and not back */
  uint64_t made = 0, last = now_ns();
  unsigned long step = 0;
  uint32_t tag = (uint32_t)me << 28;
  if (!s) {
    bad(me, "no memory", NULL, 0, 0);
    return;
  }
  for (;;) {
    int r, end = t->n ? made == t->n : atomic_load(&sh->stop) != 0;
    if (t->here && t->during && !end && t->during(c, step++, t->arg)) atomic_store(&sh->stop, 1);
    for (unsigned i = 0; !end && i < WIN && (!t->n || made < t->n); i++) {
      struct raw_slot *x = &s[i];
      if (x->busy) continue;
      x->g = pick(t->op, made++ + 7u * me);
      memcpy(x->in, x->g->req, x->g->in_len);
      memcpy(x->in + 4, &tag, 4);
      tag++;
      memset(x->out, POISON, sizeof x->out);
      x->busy = 1;
      j[held++] = (struct ss_job){i, (uintptr_t)x->in, (uintptr_t)x->out, x->g->in_len, SS_RSP_MAX};
    }
    if (!held && !out) break;
    if (held) {
      uint64_t e = atomic_load(&sh->ended);
      for (unsigned i = 0; i < held; i++) s[j[i].user_tag].ended = e;
      r = ss_submit(c, j, held);
      if (r < 0) {
        bad(me, "submit: errno", NULL, -r, 0);
        break;
      }
      held -= (unsigned)r;
      out += (unsigned)r;
      memmove(j, j + r, held * sizeof *j);
    }
    r = out ? ss_reap(c, p, WIN, out < REAP_MIN ? out : REAP_MIN, SEC) : 0;
    if (r < 0 || (r == 0 && now_ns() - last > 10 * SEC)) {
      bad(me, "no answer for 10 s, or reap: errno, jobs out", NULL, -r, out);
      break;
    }
    if (r) last = now_ns();
    for (int i = 0; i < r; i++) out -= raw_take(me, s, &p[i]);
    if (sh->w[me].bad > 100) break;
  }
  if (!out) free(s); /* a job that is still on the card may write into it */
}

/* One process's library calls, as a program makes them. The library retries a failed engine's jobs once */
static void lib_work(ss_ctx *c, const struct ss_traffic *t, unsigned me) {
  static uint8_t x[WIN][SS_DK_BYTES], y[WIN][SS_DK_BYTES];
  struct ss_mlkem768_op o[WIN];
  uint64_t made = 0;
  unsigned long step = 0;
  while (t->n ? made < t->n : !atomic_load(&sh->stop)) {
    unsigned k = t->n && t->n - made < WIN ? (unsigned)(t->n - made) : WIN;
    const struct ss_gold *g[WIN];
    uint64_t e;
    int rc;
    if (t->here && t->during && t->during(c, step++, t->arg)) atomic_store(&sh->stop, 1);
    for (unsigned i = 0; i < k; i++) {
      const uint8_t *q;
      g[i] = pick(t->op, made++ + 7u * me);
      q = g[i]->req + 8;
      memset(x[i], POISON, sizeof x[i]);
      memset(y[i], POISON, sizeof y[i]);
      o[i] = (struct ss_mlkem768_op){g[i]->op, q,
                                     q + (g[i]->op == SS_OP_KEYGEN ? 32 : g[i]->op == SS_OP_ENCAPS ? SS_EK_BYTES : SS_DK_BYTES),
                                     x[i], y[i], 0};
    }
    e = atomic_load(&sh->ended);
    if ((rc = ss_mlkem768_batch(c, o, k))) {
      bad(me, "ss_mlkem768_batch: errno", NULL, -rc, 0);
      return;
    }
    for (unsigned i = 0; i < k; i++) {
      size_t a = g[i]->op == SS_OP_KEYGEN ? SS_EK_BYTES : g[i]->op == SS_OP_ENCAPS ? SS_CT_BYTES : 32;
      if (o[i].result == -EIO && atomic_load(&sh->begun) >= e + 2) sh->w[me].twice++;
      else if (o[i].result != SS_OK) bad(me, "a call failed: result", g[i], o[i].result, 0);
      else if (memcmp(x[i], g[i]->pay, a) || memcmp(y[i], g[i]->pay + a, g[i]->len - 16 - a))
        bad(me, "a wrong answer from the library", g[i], 0, 0);
      else {
        sh->w[me].good[0]++;
        sh->w[me].good[g[i]->op]++;
      }
    }
    if (sh->w[me].bad > 100) return;
  }
}

static void work(ss_ctx *c, const struct ss_traffic *t, unsigned me) {
  sh->w[me].t0 = now_ns();
  if (t->lib) lib_work(c, t, me);
  else raw_work(c, t, me);
  sh->w[me].t1 = now_ns();
}

void ss_struck_before(void) { atomic_fetch_add(&sh->begun, 1); }
void ss_struck_after(void) { atomic_fetch_add(&sh->ended, 1); }

double ss_traffic_rate(const struct ss_traffic_out *o) { return (double)o->good[0] / o->secs; }

void ss_die_with(pid_t parent) {
  if (prctl(PR_SET_PDEATHSIG, SIGKILL) || getppid() != parent) _exit(1);
}

uint64_t ss_quantile(const uint64_t *sorted, unsigned long n, unsigned permille) {
  return sorted[(unsigned long)((uint64_t)n * permille / 1000)];
}

int ss_struck_enough(int lib, uint64_t n, uint64_t idle, uint64_t failed) {
  uint64_t busy = lib ? n - idle : n;
  return idle <= n && failed <= 2 * n && failed * 10 >= busy * 9 && busy * 10 >= n;
}

int ss_struck_ok(enum ss_struck mode, uint64_t n, uint64_t idle, uint64_t failed, uint64_t faults) {
  if (mode == SS_STRUCK_IDLE) return failed == 0;
  return ss_struck_enough(mode == SS_STRUCK_LIB, n, idle, failed) && (mode == SS_STRUCK_LIB || failed == faults);
}

int ss_blame_ok(uint64_t most, uint64_t unsure, uint64_t failed) { return most <= 2 && unsure * 2 <= failed; }

int ss_traffic_run(const struct ss_traffic *t, struct ss_traffic_out *o) {
  unsigned p = t->here ? 1 : t->procs, up = 0;
  uint64_t t0 = ~0ull, t1 = 0;
  int rc = 0;
  memset(o, 0, sizeof *o);
  if (p < 1 || p > SS_WORKERS) return -1;
  sh = mmap(NULL, sizeof *sh, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
  if (sh == MAP_FAILED) return -1;
  if (t->here) work(t->here, t, 0);
  else {
    ss_ctx *c = NULL;
    pid_t me = getpid();
    fflush(stdout);
    for (; up < p; up++) {
      pid_t pid = fork();
      if (pid < 0) break;
      if (pid == 0) {
        ss_die_with(me);
        c = t->open();
        if (!c) _exit(1);
        atomic_fetch_add(&sh->ready, 1);
        while (!atomic_load(&sh->go)) nap();
        if (atomic_load(&sh->go) == 1) work(c, t, up);
        fflush(stdout);
        ss_close(c);
        _exit(0);
      }
    }
    for (uint64_t end = now_ns() + 10 * SEC; atomic_load(&sh->ready) < p && up == p && now_ns() < end;) nap();
    if (atomic_load(&sh->ready) < p || (t->during && !(c = t->open()))) rc = -1;
    atomic_store(&sh->go, rc ? 2 : 1); /* 2: go home */
    if (!rc && t->during) rc = t->during(c, 0, t->arg);
    if (c) ss_close(c);
    atomic_store(&sh->stop, 1);
    for (unsigned i = 0; i < up; i++) {
      int st;
      if (wait(&st) < 0 || !WIFEXITED(st) || WEXITSTATUS(st)) rc = -1;
    }
  }
  for (unsigned i = 0; i < p; i++) {
    for (unsigned k = 0; k < 4; k++) o->good[k] += sh->w[i].good[k];
    o->fault += sh->w[i].fault;
    o->twice += sh->w[i].twice;
    o->bad += sh->w[i].bad;
    if (sh->w[i].t0 < t0) t0 = sh->w[i].t0;
    if (sh->w[i].t1 > t1) t1 = sh->w[i].t1;
  }
  for (unsigned i = 0; i < RESETS; i++)
    if (sh->hit[i] > o->most) o->most = sh->hit[i];
  o->unsure = sh->unsure;
  o->secs = t1 > t0 ? (double)(t1 - t0) / 1e9 : 1e-9;
  munmap(sh, sizeof *sh);
  return rc;
}

unsigned long ss_alone(ss_ctx *c, unsigned op, unsigned long n, uint64_t *ns) {
  static uint8_t x[SS_DK_BYTES], y[SS_DK_BYTES];
  unsigned long wrong = 0;
  for (unsigned long i = 0; i < n && wrong < 5; i++) {
    const struct ss_gold *g = pick(op, i);
    const uint8_t *q = g->req + 8;
    size_t a = op == SS_OP_KEYGEN ? SS_EK_BYTES : op == SS_OP_ENCAPS ? SS_CT_BYTES : 32;
    uint64_t t0;
    int r;
    memset(x, POISON, sizeof x);
    memset(y, POISON, sizeof y);
    t0 = now_ns();
    r = op == SS_OP_KEYGEN ? ss_mlkem768_keygen(c, q, q + 32, x, y)
        : op == SS_OP_ENCAPS ? ss_mlkem768_encaps(c, q, q + SS_EK_BYTES, x, y)
                             : ss_mlkem768_decaps(c, q, q + SS_DK_BYTES, x);
    ns[i] = now_ns() - t0;
    if (r != SS_OK || memcmp(x, g->pay, a) || memcmp(y, g->pay + a, g->len - 16 - a)) {
      printf("CHECK FAILED op %u, call %lu: result %d, or a wrong answer\n", op, i, r);
      wrong++;
    }
  }
  return wrong;
}
