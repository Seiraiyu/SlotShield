/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_prov_card.c: ML-KEM-768 on the card, and the failure policy (design 1829, "Failure policy").
   Each thread has its own context, opened on its first job, because a context is one open file and
   whoever reaps it takes any answer. A context from before a fork is closed and replaced. */
#include <errno.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include <openssl/crypto.h>

#include "ss_prov.h"
#include "ss_prov_selftest.h"

#define DOWN_NS 1000000000ull  /* a card marked down is tried again after this */
#define PROBE_NS 20000000ull   /* the end of the answer wait, kept to see if the card still works */
#define RING_NS 45000000ull    /* a full ring of decaps on one engine: the least worth waiting for an answer */
#define START_NS 1000000000ull /* the start-up check: nobody's handshake is waiting */
#define LOG_NS 60000000000ull

struct thread_ctx {
  ss_ctx *c;
  pid_t pid;
  unsigned outage; /* p->outage when it was opened */
};

static uint64_t now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000000000u + (uint64_t)t.tv_nsec;
}

static void drop(struct thread_ctx *t) {
  ss_close(t->c);
  t->c = NULL;
}

static void thread_end(void *vt) {
  struct thread_ctx *t = vt;
  drop(t);
  OPENSSL_free(t);
}

/* May a repeated line go out? Once a minute for each `at` */
static int log_due(_Atomic uint64_t *at) {
  uint64_t now = now_ns(), last = atomic_load(at);
  return (!last || now - last >= LOG_NS) && atomic_compare_exchange_strong(at, &last, now);
}

/* Down, or still down: counted and logged once, then at most a line a minute. `seen` is p->outage from
   when the failing context was opened. If it has moved on, another thread has reported this outage
   already and the card may be back: a stale context says nothing about it. down_until is set before
   outage is raised, so that nobody can open a context in between. */
static void mark_down(struct ss_prov *p, int err, unsigned seen) {
  int first;
  if (atomic_load(&p->outage) != seen) return;
  first = atomic_exchange(&p->down_until, now_ns() + DOWN_NS) == 0;
  atomic_compare_exchange_strong(&p->outage, &seen, seen + 1);
  if (first) SS_COUNT(p, DOWN);
  if (first || log_due(&p->last_log))
    ss_prov_log("card down (%s); on_card_failure = %s", strerror(err < 0 ? -err : err), p->software ? "software" : "fail");
}

static uint64_t min64(uint64_t a, uint64_t b) { return a < b ? a : b; }

/* One operation's time: every try, new context and known-answer check in it ends by `end` */
struct budget {
  uint64_t end, slot, answer; /* the most each wait may take */
};

/* Is there time for one more job? With less, a working card that is only busy would look slow. */
static int enough(const struct budget *b) { return now_ns() + RING_NS + PROBE_NS <= b->end; }

/* Share what is left between the slot wait, the answer wait (never under RING_NS) and moving()'s look */
static void limits(ss_ctx *c, const struct budget *b) {
  uint64_t now = now_ns(), left = now + RING_NS + PROBE_NS < b->end ? b->end - now - PROBE_NS : RING_NS;
  uint64_t slot = min64(b->slot, left - RING_NS);
  ss_set_wait(c, slot, min64(b->answer, left - slot));
}

/* Has any job finished within PROBE_NS? Then the card is working, and ours is only late. */
static int moving(ss_ctx *c) {
  const struct timespec ms = {0, 1000000};
  uint64_t end = now_ns() + PROBE_NS;
  struct ss_info a, b;
  if (ss_info(c, &a)) return 0;
  do {
    nanosleep(&ms, NULL);
    if (ss_info(c, &b)) return 0;
    if (b.completed != a.completed) return 1;
  } while (now_ns() < end);
  return 0;
}

/* One fixed encaps with a known answer: 0 if it's right, else an errno. *load is set when that says
   nothing against the card: it is busy, or someone's job had it reset. The caller then mustn't mark
   it down, but has no context either. */
static int known_answer(struct ss_prov *p, ss_ctx *x, const struct budget *b, int *load) {
  uint8_t c[SS_CT_BYTES], k[SS_KEY_BYTES];
  for (int try = 0;; try++) {
    struct ss_mlkem768_op o = {SS_OP_ENCAPS, ss_selftest_ek, ss_selftest_m, c, k, 0};
    int rc;
    if (!enough(b)) {
      SS_COUNT(p, SLOW);
      *load = 1;
      return ETIMEDOUT;
    }
    limits(x, b);
    if (try) SS_COUNT(p, RETRY);
    else SS_COUNT(p, SELFTEST);
    rc = ss_mlkem768_batch(x, &o, 1);
    if (rc == -EBUSY) {
      SS_COUNT(p, BUSY);
      *load = 1;
      return EBUSY;
    }
    if (rc == -ETIMEDOUT) {
      *load = moving(x);
      if (*load) SS_COUNT(p, SLOW);
      return ETIMEDOUT;
    }
    if (rc) return -rc;
    if (o.result == -EIO || o.result == -ETIMEDOUT) { /* the card was reset under our job */
      if (!try) continue;
      *load = 1;
      return -o.result;
    }
    if (o.result) return o.result < 0 ? -o.result : EPROTO;
    return memcmp(c, ss_selftest_c, sizeof c) || memcmp(k, ss_selftest_k, sizeof k) ? EPROTO : 0;
  }
}

/* An engine card that answers one fixed encaps correctly, or NULL with *err and *load */
static ss_ctx *open_checked(struct ss_prov *p, const struct budget *b, int *err, int *load) {
  struct ss_info i;
  ss_ctx *x;
  *load = !enough(b);
  *err = ETIMEDOUT;
  if (*load) {
    SS_COUNT(p, SLOW);
    return NULL;
  }
  if (!(x = ss_prov_open(p->device))) {
    *err = errno ? errno : EIO;
    return NULL;
  }
  *err = -ss_info(x, &i);
  if (!*err && (i.flags & SS_INFO_DEAD)) *err = ENODEV;
  if (!*err && i.image != SS_IMAGE_ENGINE) *err = EPROTO; /* a loopback image */
  if (!*err) *err = known_answer(p, x, b, load);
  if (!*err) return x;
  ss_close(x);
  return NULL;
}

/* This thread's context, or NULL: apply the policy. A context from before the last outage is replaced,
   so every thread checks a returning card before its next job. A new context that load kept from its
   check doesn't mark the card down; if it was down already, it stays so until the next second's try. */
static struct thread_ctx *get(struct ss_prov *p, const struct budget *b) {
  struct thread_ctx *t = pthread_getspecific(p->key);
  uint64_t down = atomic_load(&p->down_until), again;
  unsigned outage = atomic_load(&p->outage);
  int err, load;
  if (!t) {
    if (!(t = OPENSSL_zalloc(sizeof *t))) return NULL;
    if (pthread_setspecific(p->key, t)) {
      OPENSSL_free(t);
      return NULL;
    }
  }
  if (t->c && t->pid != getpid()) drop(t); /* the parent's: closing our copy doesn't touch its jobs */
  if (t->c && t->outage != outage) drop(t);
  if (down) { /* once a second one thread tries the card; the policy serves the others meanwhile */
    if (now_ns() < down) return NULL;
    again = now_ns() + DOWN_NS;
    if (!atomic_compare_exchange_strong(&p->down_until, &down, again)) return NULL;
    down = again;
  }
  if (!t->c) {
    if (!(t->c = open_checked(p, b, &err, &load))) {
      if (!load) mark_down(p, err, outage);
      return NULL;
    }
    t->pid = getpid();
    t->outage = outage;
  }
  if (down && atomic_compare_exchange_strong(&p->down_until, &down, 0)) ss_prov_log("card back");
  return t;
}

static int on_card(struct ss_prov *p, const struct ss_be_op *b) {
  const struct budget all = {now_ns() + p->slot_wait_ns + p->answer_wait_ns, p->slot_wait_ns, p->answer_wait_ns - PROBE_NS};
  for (int try = 0, lost = 0;; try++) {
    struct ss_mlkem768_op o = {b->op, b->a, b->b, b->x, b->y, 0};
    unsigned seen;
    int rc;
    struct thread_ctx *t = get(p, &all);
    if (!t) return SS_BE_FAIL;
    if (lost && log_due(&p->last_away)) ss_prov_log("the card was away; it is back and gave a right answer");
    if (!enough(&all)) { /* a new thread's self-test, or the first try, took too long */
      SS_COUNT(p, SLOW);
      return SS_BE_FAIL;
    }
    /* The same m and key give the same answer: there is no second secret. After a dead context this isn't
       counted: the card that is there now never saw the first try, and the gate compares with its driver */
    if (try && !lost) SS_COUNT(p, RETRY);
    limits(t->c, &all);
    seen = t->outage;
    rc = ss_mlkem768_batch(t->c, &o, 1);
    if (rc == 0) {
      if (o.result == SS_OK) return SS_BE_OK;
      if (o.result > 0) return SS_BE_REFUSED;
      rc = o.result;
      /* the card was reset, or an engine failed and the library's own second try didn't help (ss 7): the
         context is still good, and the library kept to the limits above */
      if (rc != -EIO && rc != -ETIMEDOUT) drop(t);
    } else if (rc == -EBUSY) { /* full rings: our job never went, and the context is still good */
      SS_COUNT(p, BUSY);
      return SS_BE_FAIL;
    } else if (rc == -ETIMEDOUT) {
      int alive = moving(t->c);
      drop(t);
      if (alive) SS_COUNT(p, SLOW);
      else mark_down(p, rc, seen);
      return SS_BE_FAIL;
    } else {
      drop(t);
    }
    /* A context whose card went away. The card may be back already, and an idle process learns of it only now,
       so try a new context first: if the card is still gone, get() finds out and marks it down. This is the
       operation's second and last try, as after a reset: a reset right after the return fails it (README) */
    lost = rc == -ENODEV;
    if (lost && try && seen == atomic_load(&p->outage)) {
      mark_down(p, rc, seen);
      return SS_BE_FAIL;
    }
    if (try) return SS_BE_FAIL;
  }
}

int ss_be_run(struct ss_prov *p, const struct ss_be_op *o) {
  int r = on_card(p, o);
  if (r == SS_BE_OK) {
    switch (o->op) {
    case SS_OP_KEYGEN: SS_COUNT(p, KEYGEN); break;
    case SS_OP_ENCAPS: SS_COUNT(p, ENCAPS); break;
    case SS_OP_DECAPS: SS_COUNT(p, DECAPS); break;
    default: SS_COUNT(p, CHECKS); break;
    }
    return r;
  }
  if (r == SS_BE_FAIL && p->software) {
    r = ss_soft_run(p, o);
    if (r != SS_BE_FAIL) SS_COUNT(p, FALLBACK);
    if (log_due(&p->last_log))
      ss_prov_log("ML-KEM-768 ran on the CPU: fallbacks=%llu so far",
                  (unsigned long long)atomic_load(&p->st->n[SS_N_FALLBACK]));
  }
  if (r == SS_BE_REFUSED) SS_COUNT(p, REFUSED);
  if (r == SS_BE_FAIL) SS_COUNT(p, FAILED);
  return r;
}

/* One look at the card before anyone forks: the context closes again at once. It has a second, so that
   a busy card still passes. Without a right answer by then the card counts as down, load or not:
   "ready" promises that the known answer was right (slotshield-provcheck). */
int ss_be_init(struct ss_prov *p) {
  const struct budget b = {now_ns() + START_NS, START_NS / 4, START_NS};
  ss_ctx *c;
  int err, load;
  if (pthread_key_create(&p->key, thread_end)) return 0;
  p->have_key = 1;
  c = open_checked(p, &b, &err, &load);
  if (c) {
    ss_close(c);
    ss_prov_log("ML-KEM-768 on the card; on_card_failure = %s", p->software ? "software" : "fail");
    return 1;
  }
  mark_down(p, err, 0); /* fail: refuse until a card is there; software: the CPU does it until then */
  return 1;
}

int ss_be_ready(struct ss_prov *p) { return p->software || atomic_load(&p->down_until) == 0; }

void ss_be_teardown(struct ss_prov *p) {
  struct thread_ctx *t;
  if (!p->have_key) return;
  t = pthread_getspecific(p->key);
  pthread_key_delete(p->key); /* threads still running keep their context until the process ends */
  if (t) thread_end(t);
}
