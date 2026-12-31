/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_mlkem768.c: libslotshield's layer 2 (design 1765, "The library"): ML-KEM-768 jobs in ss 5's
   format (sw/include/ssmlkem_job.h, design 1738 "Job format"), checked field by field on the way
   back, with every buffer that held a secret wiped. */
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "ss_lib_int.h"
#include "ssmlkem_job.h"

#define WIN 64u                                 /* jobs on the card at once per call */
#define REQ_MAX (SSMLKEM_REQ_WORDS_DECAPS * 8u) /* the longest request: DECAPS, 3496 */
#define RSP_MAX (SSMLKEM_RSP_WORDS_KEYGEN * 8u) /* the longest response: KEYGEN, 3600 */

_Static_assert(SS_OP_KEYGEN == SSMLKEM_OP_KEYGEN && SS_OP_ENCAPS == SSMLKEM_OP_ENCAPS &&
                   SS_OP_DECAPS == SSMLKEM_OP_DECAPS && SS_OP_CHECK_EK == SSMLKEM_OP_EKCHECK &&
                   SS_OP_CHECK_DK == SSMLKEM_OP_DKCHECK,
               "layer 2's op numbers are the engine's");
_Static_assert(SS_OK == SSMLKEM_ST_OK && SS_EK_INVALID == SSMLKEM_ST_EK_INVALID &&
                   SS_DK_INVALID == SSMLKEM_ST_DK_INVALID,
               "layer 2's results are the engine's statuses");

/* Inside this file only: the card answered ENGINE_FAULT. The batch call never returns with one of these */
#define AGAIN (-EAGAIN)

struct slot {
  uint8_t req[REQ_MAX];
  uint8_t rsp[RSP_MAX];
  uint32_t tag;
};

static void put64(uint8_t *b, uint64_t v) {
  for (unsigned j = 0; j < 8; j++) b[j] = (uint8_t)(v >> (8 * j));
}

static uint64_t get64(const uint8_t *b) {
  uint64_t v = 0;
  for (unsigned j = 0; j < 8; j++) v |= (uint64_t)b[j] << (8 * j);
  return v;
}

static uint64_t now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000000000u + (uint64_t)t.tv_nsec;
}

static uint64_t sooner(uint64_t a, uint64_t b) { return a < b ? a : b; }

static void nap(void) {
  struct timespec t = {0, 20000};
  nanosleep(&t, NULL);
}

static unsigned req_words(unsigned op) {
  switch (op) {
  case SS_OP_KEYGEN: return SSMLKEM_REQ_WORDS_KEYGEN;
  case SS_OP_ENCAPS: return SSMLKEM_REQ_WORDS_ENCAPS;
  case SS_OP_DECAPS: return SSMLKEM_REQ_WORDS_DECAPS;
  case SS_OP_CHECK_EK: return SSMLKEM_REQ_WORDS_EKCHECK;
  case SS_OP_CHECK_DK: return SSMLKEM_REQ_WORDS_DKCHECK;
  default: return 0;
  }
}

static unsigned rsp_words(unsigned op) {
  switch (op) {
  case SS_OP_KEYGEN: return SSMLKEM_RSP_WORDS_KEYGEN;
  case SS_OP_ENCAPS: return SSMLKEM_RSP_WORDS_ENCAPS;
  case SS_OP_DECAPS: return SSMLKEM_RSP_WORDS_DECAPS;
  default: return SSMLKEM_RSP_WORDS_CHECK;
  }
}

/* The caller's inputs, in the order the engine reads them. window() puts the header in front. This is the
   only place that reads o->a and o->b, once for each op. */
static void frame(const struct ss_mlkem768_op *o, uint8_t *req) {
  uint8_t *p = req + 8;
  switch (o->op) {
  case SS_OP_KEYGEN:
    memcpy(p, o->a, 32);
    memcpy(p + 32, o->b, 32);
    break;
  case SS_OP_ENCAPS:
    memcpy(p, o->a, SS_EK_BYTES);
    memcpy(p + SS_EK_BYTES, o->b, 32);
    break;
  case SS_OP_DECAPS:
    memcpy(p, o->a, SS_DK_BYTES);
    memcpy(p + SS_DK_BYTES, o->b, SS_CT_BYTES);
    break;
  case SS_OP_CHECK_EK:
    memcpy(p, o->a, SS_EK_BYTES);
    break;
  default: /* CHECK_DK: ss_mlkem768_batch has refused any other */
    memcpy(p, o->a, SS_DK_BYTES);
    break;
  }
}

/* Every field checked before any output is written */
static int decode(struct ss_mlkem768_op *o, uint32_t tag, const uint8_t *rsp, uint32_t len) {
  uint64_t w0 = get64(rsp);
  unsigned st;
  if (len < SSMLKEM_RSP_WORDS_CHECK * 8u) return -EPROTO;
  if ((w0 & 0xffffu) != SSMLKEM_RSP_MAGIC || ((w0 >> 16) & 0xffu) != SSMLKEM_VERSION ||
      ((w0 >> 24) & 0xffu) != o->op || (uint32_t)(w0 >> 32) != tag)
    return -EPROTO;
  st = (unsigned)(get64(rsp + 8) & 0xffu);
  if (st == SSMLKEM_ST_ENGINE_FAULT && len == SSMLKEM_RSP_WORDS_CHECK * 8u) return AGAIN;
  if (st != SSMLKEM_ST_OK && st != SSMLKEM_ST_EK_INVALID && st != SSMLKEM_ST_DK_INVALID) return -EPROTO;
  if (len != rsp_words(o->op) * 8u) return -EPROTO;
  switch (o->op) {
  case SS_OP_KEYGEN:
    memcpy(o->x, rsp + 16, SS_EK_BYTES);
    memcpy(o->y, rsp + 16 + SS_EK_BYTES, SS_DK_BYTES);
    break;
  case SS_OP_ENCAPS:
    memcpy(o->x, rsp + 16, SS_CT_BYTES);
    memcpy(o->y, rsp + 16 + SS_CT_BYTES, SS_KEY_BYTES);
    break;
  case SS_OP_DECAPS:
    memcpy(o->x, rsp + 16, SS_KEY_BYTES);
    break;
  default:
    break;
  }
  return (int)st;
}

/* Decode r completions of a window; -EPROTO if one names a job the window doesn't have */
static int take(struct ss_mlkem768_op *ops, unsigned k, const struct slot *s, const struct ss_cpl *cpl, int r) {
  for (int i = 0; i < r; i++) {
    unsigned x = (unsigned)cpl[i].user_tag;
    if (x >= k) return -EPROTO;
    if (cpl[i].err)
      ops[x].result = cpl[i].err == EMSGSIZE ? -EPROTO : -cpl[i].err;
    else
      ops[x].result = decode(&ops[x], s[x].tag, s[x].rsp, cpl[i].len);
  }
  return 0;
}

/* One window: up to WIN framed ops get a header with a new tag, and are submitted, collected and decoded.
   It ends by `last`, and may end earlier: a free slot is waited for slot_wait_ns, the answers answer_wait_ns.
   When SUBMIT takes nothing
   (the rings are full, or this file is at its cap of ring_slots jobs on the card or unreaped),
   the window reaps what has finished before retrying, so it never waits on itself. *out is how many
   of its jobs are still on the card or unreaped when it returns. */
static int window(ss_ctx *ctx, struct ss_mlkem768_op *ops, unsigned k, struct slot *s, uint64_t last, unsigned *out) {
  struct ss_job jobs[WIN];
  struct ss_cpl cpl[WIN];
  unsigned sent = 0, got = 0;
  uint64_t end, now;
  int r;
  *out = 0;
  for (unsigned i = 0; i < k; i++) {
    s[i].tag = ctx->next_tag++;
    put64(s[i].req, SSMLKEM_REQ_MAGIC | (uint64_t)SSMLKEM_VERSION << 16 | (uint64_t)ops[i].op << 24 | (uint64_t)s[i].tag << 32);
    jobs[i] = (struct ss_job){i, (uintptr_t)s[i].req, (uintptr_t)s[i].rsp, req_words(ops[i].op) * 8u, RSP_MAX};
  }
  end = sooner(now_ns() + ctx->slot_wait_ns, last);
  while (sent < k) {
    r = ss_submit(ctx, jobs + sent, k - sent);
    if (r < 0) return r;
    sent += (unsigned)r;
    *out = sent - got;
    if (r == 0) {
      if (now_ns() > end) return -EBUSY;
      if (sent > got) {
        r = ss_reap(ctx, cpl, sent - got, 0, 0);
        if (r < 0) return r;
        if (take(ops, k, s, cpl, r)) return -EPROTO;
        got += (unsigned)r;
        *out = sent - got;
      }
      if (r == 0) nap();
    }
  }
  end = sooner(now_ns() + ctx->answer_wait_ns, last);
  while (got < k) {
    now = now_ns();
    /* past the end this is a last look, without waiting */
    r = ss_reap(ctx, cpl, k - got, 1, now < end ? end - now : 0);
    if (r < 0) return r;
    if (r == 0 && now >= end) return -ETIMEDOUT;
    if (take(ops, k, s, cpl, r)) return -EPROTO;
    got += (unsigned)r;
    *out = sent - got;
  }
  return 0;
}

/* The jobs of a finished window whose engine failed (ENGINE_FAULT, design 1828, "Who retries a failed
   job"), once more. The card has reset or switched off that engine by now.
   They go out from the request bytes the first try kept, not from the caller's buffers: other ops' outputs are
   written by now, and an output may share memory with an input.
   `began` is when the first try did, and `last` is when both must have ended. A second try that would need as
   long as the first and doesn't have it is not made: ending in the middle of it would cost the context.
   Jobs that never got a slot again keep AGAIN and are no error of the transport: nothing of theirs is on the
   card. So this never returns -EBUSY, which says that the call's jobs never ran. */
static int again(ss_ctx *ctx, struct ss_mlkem768_op *ops, unsigned k, struct slot *s, uint64_t began, uint64_t last,
                 unsigned *out) {
  struct ss_mlkem768_op re[WIN];
  unsigned at[WIN], m = 0;
  uint64_t now = now_ns();
  int rc;
  for (unsigned i = 0; i < k; i++)
    if (ops[i].result == AGAIN) {
      if (m != i) memcpy(s[m].req, s[i].req, REQ_MAX);
      re[m] = ops[i];
      at[m++] = i;
    }
  if (!m || now + (now - began) > last) return 0;
  rc = window(ctx, re, m, s, last, out);
  for (unsigned i = 0; i < m; i++) ops[at[i]].result = re[i].result;
  if (rc == -EBUSY) rc = *out ? -ETIMEDOUT : 0;
  return rc;
}

int ss_mlkem768_batch(ss_ctx *ctx, struct ss_mlkem768_op *ops, size_t n) {
  size_t w = n < WIN ? n : WIN;
  struct slot *s;
  unsigned left = 0;
  int rc = 0;
  if (ctx->broken) return -EIO;
  for (size_t i = 0; i < n; i++) ops[i].result = -ECANCELED;
  for (size_t i = 0; i < n; i++)
    if (req_words(ops[i].op) == 0) {
      ops[i].result = -EINVAL;
      return -EINVAL;
    }
  if (n == 0) return 0;
  if (!(s = calloc(w, sizeof *s))) return -ENOMEM;
  for (size_t base = 0; base < n && !rc; base += WIN) {
    unsigned k = (unsigned)(n - base < WIN ? n - base : WIN);
    uint64_t began = now_ns(), last = began + ctx->slot_wait_ns + ctx->answer_wait_ns;
    for (unsigned i = 0; i < k; i++) frame(&ops[base + i], s[i].req);
    rc = window(ctx, ops + base, k, s, last, &left);
    if (!rc) rc = again(ctx, ops + base, k, s, began, last, &left);
    /* whatever ended the window: an op whose engine failed and that no second try has answered */
    for (unsigned i = 0; i < k; i++)
      if (ops[base + i].result == AGAIN) ops[base + i].result = -EIO;
    explicit_bzero(s, (size_t)k * sizeof *s);
  }
  free(s);
  /* full rings with nothing of ours on the card: no job can write into the freed buffers */
  if (rc && !(rc == -EBUSY && left == 0)) ctx->broken = 1;
  return rc;
}

static int one(ss_ctx *ctx, unsigned op, const uint8_t *a, const uint8_t *b, uint8_t *x, uint8_t *y) {
  struct ss_mlkem768_op o = {op, a, b, x, y, 0};
  int rc = ss_mlkem768_batch(ctx, &o, 1);
  return rc ? rc : o.result;
}

int ss_mlkem768_keygen(ss_ctx *c, const uint8_t d[32], const uint8_t z[32], uint8_t ek[1184], uint8_t dk[2400]) {
  return one(c, SS_OP_KEYGEN, d, z, ek, dk);
}

int ss_mlkem768_encaps(ss_ctx *c, const uint8_t ek[1184], const uint8_t m[32], uint8_t ct[1088], uint8_t k[32]) {
  return one(c, SS_OP_ENCAPS, ek, m, ct, k);
}

int ss_mlkem768_decaps(ss_ctx *c, const uint8_t dk[2400], const uint8_t ct[1088], uint8_t k[32]) {
  return one(c, SS_OP_DECAPS, dk, ct, k, NULL);
}

int ss_mlkem768_check_ek(ss_ctx *c, const uint8_t ek[1184]) { return one(c, SS_OP_CHECK_EK, ek, NULL, NULL, NULL); }

int ss_mlkem768_check_dk(ss_ctx *c, const uint8_t dk[2400]) { return one(c, SS_OP_CHECK_DK, dk, NULL, NULL, NULL); }
