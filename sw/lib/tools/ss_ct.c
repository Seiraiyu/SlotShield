/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_ct.c: see ss_ct.h. */
#define _GNU_SOURCE /* sched_setaffinity */
#include "ss_ct.h"

#include <errno.h>
#include <math.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "ss_mlkem.h"
#include "ss_mlkem_prog_exec.h"
#include "ssmlkem_job.h"

#define EK SS_EK_BYTES
#define DK SS_DK_BYTES
#define CT SS_CT_BYTES
#define SEC 1000000000ull
#define INJECT_NS 100u
#define INJECT_N 200000u
#define RELABEL 200u
#define KEYS 256u /* KNOWN looks for its two public keys among this many */
#define WIN 64u

const char *const ss_ct_names[SS_CT_NID] = {"aa", "dec", "enc", "next", "known", "inject"};

static uint64_t now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC_RAW, &t);
  return (uint64_t)t.tv_sec * SEC + (uint64_t)t.tv_nsec;
}

static uint64_t get64(const uint8_t *b) {
  uint64_t v = 0;
  for (unsigned j = 0; j < 8; j++) v |= (uint64_t)b[j] << (8 * j);
  return v;
}

static void fill(uint8_t *p, size_t n, uint64_t *s) {
  for (size_t i = 0; i < n; i++) p[i] = (uint8_t)ss_ct_rand(s);
}

/* The request packet, as the library frames it; its length */
static size_t request(uint8_t *q, unsigned op, uint32_t tag, const uint8_t *a, size_t an, const uint8_t *b, size_t bn) {
  q[0] = SSMLKEM_REQ_MAGIC & 0xff;
  q[1] = SSMLKEM_REQ_MAGIC >> 8;
  q[2] = SSMLKEM_VERSION;
  q[3] = (uint8_t)op;
  for (unsigned i = 0; i < 4; i++) q[4 + i] = (uint8_t)(tag >> (8 * i));
  memcpy(q + 8, a, an);
  memcpy(q + 8 + an, b, bn);
  return 8 + an + bn;
}

/* The second word of a good answer: status OK, sample_cycles and job_cycles, from op and rho alone.
   Every expected cycle count in this file comes from here */
static uint64_t expected(unsigned op, const uint8_t *rho) {
  uint32_t smp = 0, job = 0;
  ss_mlkem_prog_cycles(op, rho, &smp, &job);
  return SSMLKEM_ST_OK | (uint64_t)smp << 8 | (uint64_t)job << 32;
}

/* A right answer whose cycles aren't those op and rho predict. That is what a leak in the engine looks
   like, so it gets its own line and never reads as a broken run. want and got are answer words */
static void finding(const char *where, unsigned op, int cls, unsigned long job, uint64_t seed, uint64_t want, uint64_t got) {
  static const char *const name[] = {"?", "keygen", "encaps", "decaps"};
  printf("SSLIB_FINDING kind=possible-timing-leak in=%s op=%s class=%d job=%lu seed=%llu expected_job=%u measured_job=%u "
         "expected_sample=%u measured_sample=%u\n",
         where, name[op <= 3 ? op : 0], cls, job, (unsigned long long)seed, (unsigned)(want >> 32), (unsigned)(got >> 32),
         (unsigned)(want >> 8 & 0xffffff), (unsigned)(got >> 8 & 0xffffff));
  printf("The answer is right but its cycle count is not the one its public inputs give. Report it with this line; "
         "don't just run again\n");
}
#define EK_RHO (EK - 32)       /* rho in ek */
#define DK_RHO (DK - 64 - 32)  /* and in dk = s, ek, H(ek), z */

/* ---- the probe: a backend in front of the real context ---- */
struct probe {
  ss_ctx *in;
  const uint8_t *out[WIN]; /* the answer buffers of the jobs in flight, by the library's tag */
  uint64_t word[WIN];
  unsigned timed;          /* the timed job's tag */
  uint64_t done;           /* when it came back */
  const uint8_t *honest;   /* its untampered K */
  uint64_t inject;
};

static int p_info(void *b, struct ss_info *i) { return ss_info(((struct probe *)b)->in, i); }
static int p_fd(void *b) { return ss_fd(((struct probe *)b)->in); }
static void p_close(void *b) { (void)b; }

static int p_submit(void *b, const struct ss_job *j, unsigned n) {
  struct probe *p = b;
  for (unsigned i = 0; i < n; i++)
    if (j[i].user_tag < WIN) p->out[j[i].user_tag] = (const uint8_t *)(uintptr_t)j[i].out;
  return ss_submit(p->in, j, n);
}

static int p_reap(void *b, struct ss_cpl *c, unsigned max, unsigned min, uint64_t ns) {
  struct probe *p = b;
  int r = ss_reap(p->in, c, max, min, ns);
  for (int i = 0; i < r; i++) {
    uint64_t x = c[i].user_tag;
    unsigned d = 0;
    if (x >= WIN || c[i].err) continue;
    p->word[x] = get64(p->out[x] + 8);
    if (x != p->timed) continue;
    for (unsigned k = 0; k < 32; k++) d |= p->out[x][16 + k] ^ p->honest[k]; /* every byte, every job */
    if (p->inject && d) { /* INJECT: the deliberate leak. This tool only, never the library */
      uint64_t end = now_ns() + p->inject;
      while (now_ns() < end) {
      }
    }
    p->done = now_ns();
  }
  return r;
}

static const struct ss_backend probe_ops = {p_info, p_submit, p_reap, p_fd, p_close};

/* ---- the comparisons ---- */
void ss_ct_defaults(struct ss_ct_cfg *g, int fake) {
  memset(g, 0, sizeof *g);
  g->pool = fake ? 16 : SS_CT_POOL;
  g->pilot = fake ? 1000 : 20000;
  g->nmin = fake ? 2000 : SS_CT_NMIN;
  g->nmax = fake ? 2000 : SS_CT_NMAX;
  g->load = 1;
  g->clk_mhz = 100;
  g->seed = 1;
  g->synth.on = fake;
  g->synth.sigma = 30;
}

/* Two public keys whose predicted job_cycles differ by 2, else 3, else 4. ek only: ENCAPS */
static int known_keys(struct ss_ct_set *t, uint64_t *s) {
  uint8_t (*ek)[EK] = malloc(KEYS * sizeof *ek), dk[DK], r[64];
  uint64_t w[KEYS];
  int rc = -1;
  if (!ek) return -1;
  for (unsigned i = 0; i < KEYS; i++) {
    fill(r, 64, s);
    ss_mlkem768_keygen_internal(ek[i], dk, r, r + 32);
    w[i] = expected(SS_OP_ENCAPS, ek[i] + EK_RHO);
  }
  for (uint32_t want = 2; want <= 4 && rc; want++)
    for (unsigned i = 0; i < KEYS && rc; i++)
      for (unsigned j = 0; j < KEYS && rc; j++)
        if ((uint32_t)(w[j] >> 32) == (uint32_t)(w[i] >> 32) + want) {
          memcpy(t->a[0], ek[i], EK);
          memcpy(t->a[1], ek[j], EK);
          t->known_cycles = want;
          rc = 0;
        }
  free(ek);
  return rc;
}

int ss_ct_build(struct ss_ct_set *t, enum ss_ct_id id, const struct ss_ct_cfg *g) {
  static uint8_t ek[EK], dk[DK];
  uint8_t r[64];
  uint64_t s = g->seed ^ 0x5353435400000000u; /* not the coin flips' stream */
  memset(t, 0, sizeof *t);
  t->id = id;
  t->pool = g->pool;
  t->op = id == SS_CT_ENC || id == SS_CT_KNOWN ? SS_OP_ENCAPS : SS_OP_DECAPS;
  t->a_len = t->op == SS_OP_ENCAPS ? EK : DK;
  t->b_len = t->op == SS_OP_ENCAPS ? 32 : CT;
  t->fixed = malloc(CT + 32);
  for (unsigned c = 0; c < 2; c++) {
    t->b[c] = malloc((size_t)t->pool * t->b_len);
    t->k[c] = malloc((size_t)t->pool * 32);
    t->honest[c] = malloc((size_t)t->pool * 32);
    if (!t->b[c] || !t->k[c] || !t->honest[c] || !t->fixed) return -1;
  }
  fill(r, 64, &s);
  ss_mlkem768_keygen_internal(ek, dk, r, r + 32);
  fill(r, 32, &s);
  ss_mlkem768_encaps_internal(t->fixed + CT, t->fixed, ek, r);
  if (id == SS_CT_KNOWN) {
    if (known_keys(t, &s)) return -1;
  } else {
    memcpy(t->a[0], t->op == SS_OP_ENCAPS ? ek : dk, t->a_len);
    memcpy(t->a[1], t->a[0], t->a_len);
  }
  for (unsigned c = 0; c < 2; c++) {
    int tamper = c == 1 && (id == SS_CT_DEC || id == SS_CT_NEXT || id == SS_CT_INJECT);
    for (uint32_t i = 0; i < t->pool; i++) {
      uint8_t *b = t->b[c] + (size_t)i * t->b_len, *k = t->k[c] + 32u * i, *h = t->honest[c] + 32u * i, ct[CT];
      fill(r, 32, &s);
      if (t->op == SS_OP_ENCAPS) {
        if (id == SS_CT_ENC && c == 0) memset(r, 0, 32); /* the fixed class: 1,024 copies of one m */
        memcpy(b, r, 32);
        ss_mlkem768_encaps_internal(k, ct, t->a[c], r);
        memcpy(h, k, 32);
      } else {
        ss_mlkem768_encaps_internal(h, b, ek, r);
        if (tamper) b[ss_ct_rand(&s) % CT] ^= (uint8_t)(1u << (ss_ct_rand(&s) % 8));
        ss_mlkem768_decaps_internal(k, dk, b);
      }
    }
    t->word[c] = expected(t->op, t->a[c] + (t->op == SS_OP_ENCAPS ? EK_RHO : DK_RHO));
  }
  return 0;
}

void ss_ct_free(struct ss_ct_set *t) {
  for (unsigned c = 0; c < 2; c++) {
    free(t->b[c]);
    free(t->k[c]);
    free(t->honest[c]);
  }
  free(t->fixed);
  memset(t, 0, sizeof *t);
}

/* Made-up nanoseconds for the fake card: see struct ss_ct_synth */
static uint64_t synth_ns(struct ss_ct_synth *y, uint64_t cycles, unsigned long job, uint64_t *s, double *base) {
  double u = 0, x;
  for (unsigned i = 0; i < 12; i++) u += (double)(ss_ct_rand(s) >> 11) * 0x1p-53;
  x = (double)cycles * 10 + 20000 + (u - 6) * y->sigma + (double)y->extra;
  y->extra = 0;
  if (job % 500 == 0) *base = y->burst * (double)(ss_ct_rand(s) >> 11) * 0x1p-53;
  x += *base + (job % 2 ? y->odd : 0);
  if (ss_ct_rand(s) % 100 == 0) x += (double)(ss_ct_rand(s) % 90000); /* the long tail */
  if (y->slow > 0 && (double)(ss_ct_rand(s) >> 11) * 0x1p-53 < y->slow) x += 89000;
  return (uint64_t)x;
}

static const char LEAKY[] = "cycles"; /* one()'s reason for stopping when it printed a finding */

struct bufs { /* the one place every job's input is read from, whatever its class */
  uint8_t a[DK], b[WIN][CT], ct[WIN][CT], k[WIN][32];
};

/* One job of class c (behind g->load others in NEXT). Its ns, or 0 with *why set */
static uint64_t one(ss_ctx *lib, struct probe *p, const struct ss_ct_set *t, struct ss_ct_cfg *g, struct bufs *u,
                    unsigned c, unsigned long job, uint64_t *s, double *base, const char **why) {
  struct ss_mlkem768_op op[WIN];
  uint32_t pick[WIN];
  unsigned load = t->id == SS_CT_NEXT ? g->load : 0;
  uint64_t t0, t1, cycles = 0;
  memcpy(u->a, t->a[c], t->a_len);
  for (unsigned i = 0; i <= load; i++) {
    pick[i] = (uint32_t)(ss_ct_rand(s) % t->pool);
    if (t->id == SS_CT_NEXT && i == load)
      memcpy(u->b[i], t->fixed, CT);
    else
      memcpy(u->b[i], t->b[c] + (size_t)pick[i] * t->b_len, t->b_len);
    op[i] = (struct ss_mlkem768_op){t->op, u->a, u->b[i], t->op == SS_OP_ENCAPS ? u->ct[i] : u->k[i],
                                    t->op == SS_OP_ENCAPS ? u->k[i] : NULL, 0};
    p->word[i] = 0;
  }
  p->timed = load;
  p->done = 0;
  p->honest = t->id == SS_CT_NEXT ? t->fixed + CT : t->honest[c] + 32u * pick[0];
  t0 = now_ns();
  if (ss_mlkem768_batch(lib, op, load + 1)) {
    *why = "transport";
    return 0;
  }
  t1 = load ? p->done : now_ns();
  for (unsigned i = 0; i <= load; i++) {
    const uint8_t *k = t->id == SS_CT_NEXT && i == load ? t->fixed + CT : t->k[c] + 32u * pick[i];
    if (op[i].result != SS_OK || memcmp(u->k[i], k, 32) != 0) {
      *why = "answer";
      return 0;
    }
    if (p->word[i] != t->word[c]) {
      if (p->word[i] == t->word[!c]) *why = "setup fault: the two keys are swapped"; /* KNOWN: a fault of the setup */
      else {
        finding(ss_ct_names[t->id], t->op, (int)c, job, g->seed, t->word[c], p->word[i]);
        *why = LEAKY;
      }
      return 0;
    }
    cycles += p->word[i] >> 32;
  }
  if (g->synth.on) {
    int hit = p->inject && memcmp(u->k[load], p->honest, 32) != 0;
    return synth_ns(&g->synth, cycles, job, s, base) + (hit ? p->inject : 0);
  }
  return t1 - t0;
}

struct raw_head { /* 48 bytes, little-endian as the hosts are */
  char magic[4];
  uint32_t version, id, p90, p99, n, seed_lo, seed_hi;
  double clk_mhz;
  uint32_t load, crop;
};

static int save(const struct ss_ct_set *t, const struct ss_ct_cfg *g, const struct ss_ct_result *r) {
  struct raw_head h = {{'S', 'S', 'C', 'T'}, 3, t->id, r->lim.p90, r->lim.p99, (uint32_t)r->n, (uint32_t)g->seed,
                       (uint32_t)(g->seed >> 32), g->clk_mhz, g->load, r->lim.crop};
  uint32_t lo = ~0u, bins, (*b)[2], over[2] = {0, 0};
  char path[512];
  FILE *f;
  int bad;
  snprintf(path, sizeof path, "%s/ct-%s.raw", g->out, ss_ct_names[t->id]);
  if (!(f = fopen(path, "wb"))) return -1;
  bad = fwrite(&h, sizeof h, 1, f) != 1 || fwrite(r->s, sizeof *r->s, r->n, f) != r->n;
  if (fclose(f) || bad) return -1;
  for (size_t i = 0; i < r->n; i++)
    if (SS_CT_NS(r->s[i]) < lo) lo = SS_CT_NS(r->s[i]);
  lo -= lo % 10;
  bins = r->lim.p99 >= lo ? (r->lim.p99 - lo) / 10 + 1 : 1;
  if (!(b = calloc(bins, sizeof *b))) return -1;
  for (size_t i = 0; i < r->n; i++) {
    uint32_t v = SS_CT_NS(r->s[i]);
    if (v <= r->lim.p99) b[(v - lo) / 10][r->s[i] >> 31]++;
    else over[r->s[i] >> 31]++;
  }
  snprintf(path, sizeof path, "%s/ct-%s.hist.csv", g->out, ss_ct_names[t->id]);
  if ((f = fopen(path, "w"))) {
    fprintf(f, "from_ns,class0,class1\n");
    for (uint32_t i = 0; i < bins; i++)
      if (b[i][0] || b[i][1]) fprintf(f, "%u,%u,%u\n", lo + 10 * i, b[i][0], b[i][1]);
    fprintf(f, "over_p99,%u,%u\n", over[0], over[1]);
    bad = fclose(f);
  }
  free(b);
  return f && !bad ? 0 : -1;
}

int ss_ct_load(const char *path, enum ss_ct_id *id, struct ss_ct_result *r) {
  struct raw_head h;
  FILE *f = fopen(path, "rb");
  int ok;
  memset(r, 0, sizeof *r);
  if (!f) return -1;
  ok = fread(&h, sizeof h, 1, f) == 1 && !memcmp(h.magic, "SSCT", 4) && h.version == 3 && h.id < SS_CT_NID &&
       h.n > 0 && (r->s = malloc((size_t)h.n * 4)) && fread(r->s, 4, h.n, f) == h.n && fgetc(f) == EOF;
  fclose(f);
  if (!ok) {
    free(r->s);
    r->s = NULL;
    return -1;
  }
  *id = (enum ss_ct_id)h.id;
  r->n = r->jobs = h.n;
  r->seed = (uint64_t)h.seed_hi << 32 | h.seed_lo;
  r->load = h.load;
  r->clk_mhz = h.clk_mhz;
  r->lim = (struct ss_ct_limits){h.p90, h.p99, h.crop, h.n / 2};
  ss_ct_compute(r->s, r->n, &r->lim, &r->st);
  r->verdict = ss_ct_judge(&r->st, NULL);
  return 0;
}

/* What a control must show; the comparisons that ask a question have no such duty */
static unsigned long control(const struct ss_ct_set *t, const struct ss_ct_cfg *g, struct ss_ct_result *r) {
  double known = t->known_cycles * 1000.0 / g->clk_mhz;
  switch (t->id) {
  case SS_CT_AA:
    r->st.sd = ss_ct_relabel(r->s, r->n, &r->lim, RELABEL, g->seed + 2);
    if (r->st.sd < 0.85 || r->st.sd > 1.15) printf("CHECK FAILED aa: relabelled t has standard deviation %.3f\n", r->st.sd);
    else if (r->verdict == SS_CT_PASS) return 0;
    else printf("CHECK FAILED aa: two classes of the same kind did not pass\n");
    return 1;
  case SS_CT_KNOWN:
    if (ss_ct_known_ok(&r->st, known)) return 0;
    printf("CHECK FAILED known: a delay of %.1f ns was not found, or not at its size\n", known);
    return 1;
  case SS_CT_INJECT:
    if (r->st.t[SS_CT_CROP] >= SS_CT_T) return 0;
    printf("CHECK FAILED inject: the injected delay was not found\n");
    return 1;
  default:
    return r->verdict == SS_CT_REPEAT; /* a detection stops the bench script: someone must look */
  }
}

int ss_ct_run(ss_ctx *c, const struct ss_ct_set *t, struct ss_ct_cfg *g, struct ss_ct_result *r) {
  static struct bufs u;
  struct probe p = {.in = c, .inject = t->id == SS_CT_INJECT ? INJECT_NS : 0};
  uint64_t coin = g->seed, s = g->seed + 1;
  const char *why = NULL;
  double base = 0;
  cpu_set_t was, cpu;
  ss_ctx *lib;
  int pinned = 0;
  memset(r, 0, sizeof *r);
  r->errors = 1;
  r->seed = g->seed;
  r->load = g->load;
  r->clk_mhz = g->clk_mhz;
  if (t->id != SS_CT_KNOWN && t->word[0] != t->word[1]) {
    printf("CHECK FAILED %s: setup fault: the classes' public parts differ, so their cycle counts would too\n", ss_ct_names[t->id]);
    return -1;
  }
  if (g->load < 1 || g->load >= WIN || !(g->clk_mhz > 0)) {
    printf("CHECK FAILED %s: setup fault: --load must be 1 to %u and --clk-mhz above 0\n", ss_ct_names[t->id], WIN - 1);
    return -1;
  }
  if (!(lib = ss_open_backend(&probe_ops, &p))) return -1;
  if (!g->synth.on && !sched_getaffinity(0, sizeof was, &was)) { /* one CPU, so the caches stay warm */
    CPU_ZERO(&cpu);
    CPU_SET(sched_getcpu(), &cpu);
    pinned = !sched_setaffinity(0, sizeof cpu, &cpu);
  }
  r->s = malloc(((size_t)g->pilot + 2u * (size_t)g->nmax) * sizeof *r->s);
  r->n = g->pilot;
  for (int pilot = 1; r->s && pilot >= 0 && !why; pilot--) {
    if (!pilot) {
      if (ss_ct_pilot(r->s, g->pilot, g->nmin, g->nmax, &r->lim)) why = "pilot";
      if (t->id == SS_CT_INJECT && r->lim.n > INJECT_N) r->lim.n = INJECT_N;
      r->n = 2 * (size_t)r->lim.n;
    }
    for (size_t i = 0; i < r->n && !why; i++, r->jobs++) {
      unsigned k = (unsigned)(ss_ct_rand(&coin) >> 63); /* the coin flip */
      uint64_t ns = one(lib, &p, t, g, &u, k, r->jobs, &s, &base, &why);
      r->s[i] = (uint32_t)(ns > 0x7fffffffu ? 0x7fffffffu : ns) | (k ? SS_CT_CLASS : 0);
    }
  }
  ss_close(lib);
  if (pinned) sched_setaffinity(0, sizeof was, &was);
  if (!r->s || why) {
    r->finding = why == LEAKY;
    if (!r->finding) printf("CHECK FAILED %s: %s, job %lu\n", ss_ct_names[t->id], why ? why : "memory", r->jobs);
    free(r->s);
    r->s = NULL;
    r->n = 0;
    return -1;
  }
  ss_ct_compute(r->s, r->n, &r->lim, &r->st);
  r->verdict = ss_ct_judge(&r->st, NULL);
  r->errors = control(t, g, r);
  r->detected = (t->id == SS_CT_KNOWN || t->id == SS_CT_INJECT) && r->errors == 0;
  if (g->out && save(t, g, r)) {
    printf("CHECK FAILED %s: setup fault: could not write the samples to %s\n", ss_ct_names[t->id], g->out);
    r->errors++;
  }
  return 0;
}

unsigned long ss_ct_print(const struct ss_ct_set *t, const struct ss_ct_result *r) {
  const double *v = r->st.t;
  const char *verdict = r->finding ? "possible-leak" : r->n == 0 ? "none" : t->id == SS_CT_KNOWN || t->id == SS_CT_INJECT
                          ? (r->detected ? "detected" : "missed") : ss_ct_verdict_name(r->verdict);
  printf("SSLIB_RESULT mode=ct cmp=%s seed=%llu load=%u clk_mhz=%g jobs=%lu n=%zu crop_us=%.2f p90_us=%.2f p99_us=%.2f t_all=%.2f t_p99=%.2f t_p90=%.2f "
         "t_var=%.2f t_tail=%.2f t_crop=%.2f t_share=%.2f diff_ns=%.2f ci99=%.2f resolve_ns=%.2f shrink=%.3f kept=%.3f resolve_all_ns=%.2f",
         ss_ct_names[t->id], (unsigned long long)r->seed, r->load, r->clk_mhz, r->jobs, r->n, r->lim.crop / 1e3, r->lim.p90 / 1e3, r->lim.p99 / 1e3, v[SS_CT_ALL], v[SS_CT_P99], v[SS_CT_P90],
         v[SS_CT_VAR], v[SS_CT_TAIL], v[SS_CT_CROP], v[SS_CT_SHARE], r->st.diff, r->st.ci99, r->st.resolve, r->st.shrink,
         r->st.kept, r->st.resolve_all);
  if (t->id == SS_CT_AA) printf(" relabel_sd=%.3f", r->st.sd);
  if (t->id == SS_CT_KNOWN) printf(" known_cycles=%u", t->known_cycles);
  if (t->id == SS_CT_INJECT) printf(" inject=%u", INJECT_NS);
  printf(" verdict=%s errors=%lu\n", verdict, r->errors);
  fflush(stdout);
  return r->errors;
}

/* ---- the counter sweep ---- */
static void put12(uint8_t *p, unsigned i, unsigned v) { /* coefficient i of a ByteEncode_12 string */
  uint8_t *q = p + i / 2 * 3;
  if (i % 2 == 0) {
    q[0] = (uint8_t)v;
    q[1] = (uint8_t)((q[1] & 0xf0) | v >> 8);
  } else {
    q[1] = (uint8_t)((q[1] & 0x0f) | (v & 0xf) << 4);
    q[2] = (uint8_t)(v >> 4);
  }
}

static unsigned long sweep_job(ss_ctx *c, unsigned long id, unsigned op, const uint8_t *a, size_t an, const uint8_t *b,
                               size_t bn, const char *what, uint64_t seed, unsigned long *findings) {
  static uint8_t q[SS_MAX_JOB_BYTES], p[SS_MAX_JOB_BYTES], want[SS_MAX_JOB_BYTES];
  size_t n = request(q, op, (uint32_t)id, a, an, b, bn), m = ss_mlkem_prog_job(q, n, want);
  struct ss_job j = {id, (uintptr_t)q, (uintptr_t)p, (uint32_t)n, sizeof p};
  struct ss_cpl k;
  int back;
  uint64_t w = expected(op, op == SS_OP_KEYGEN ? want + 16 + EK_RHO : op == SS_OP_ENCAPS ? a + EK_RHO : a + DK_RHO);
  for (unsigned i = 0; i < 8; i++) want[8 + i] = (uint8_t)(w >> (8 * i));
  memset(p, 0, sizeof p);
  back = ss_submit(c, &j, 1) == 1 && ss_reap(c, &k, 1, 1, 5 * SEC) == 1;
  if (back && k.err == 0 && k.user_tag == id && k.len == m && memcmp(p, want, m) == 0) return 0;
  if (back && k.err == 0 && k.user_tag == id && k.len == m) {
    uint64_t got = get64(p + 8);
    memcpy(want + 9, p + 9, 7); /* all but the counters */
    if (memcmp(p, want, m) == 0) {
      printf("sweep %s:\n", what);
      finding("sweep", op, -1, id, seed, w, got);
      ++*findings;
      return 1;
    }
  }
  printf("CHECK FAILED sweep %s (job %lu): %s\n", what, id, back ? "not the model's answer" : "no answer");
  return 1;
}

unsigned long ss_ct_sweep(ss_ctx *c, unsigned rounds, uint64_t seed, unsigned long *jobs, unsigned long *findings) {
  static uint8_t ek[EK], dk[DK], x[DK], ct[CT], y[CT];
  static const uint16_t flip[4] = {0, 959, 960, CT - 1}; /* u is bytes 0..959, v the rest */
  uint64_t s = seed;
  unsigned long bad = 0, id = 0;
  *findings = 0;
  for (unsigned r = 0; r < rounds; r++) {
    uint8_t d[32], z[32], m[32], k[32], v[32];
    fill(d, 32, &s);
    fill(z, 32, &s);
    fill(m, 32, &s);
    ss_mlkem768_keygen_internal(ek, dk, d, z);
    ss_mlkem768_encaps_internal(k, ct, ek, m);
    /* the secret vector: the hash check covers only ek, so dk stays acceptable */
    for (unsigned i = 0; i < 5; i++) {
      static const char *const what[5] = {"s all 0", "s all 3328", "s alternating", "s one coefficient", "s random"};
      memcpy(x, dk, DK);
      for (unsigned e = 0; e < 768; e++) {
        unsigned w[5] = {0, 3328, e % 2 ? 3328 : 0, e == 0, (unsigned)(ss_ct_rand(&s) % 3329)};
        put12(x, e, w[i]);
      }
      bad += sweep_job(c, id++, SS_OP_DECAPS, x, DK, ct, CT, what[i], seed, findings);
    }
    for (unsigned i = 0; i < 2; i++) { /* z only matters on a rejection, so the ciphertext is tampered */
      memcpy(x, dk, DK);
      memset(x + DK - 32, i ? 0xff : 0, 32);
      memcpy(y, ct, CT);
      y[0] ^= 1;
      bad += sweep_job(c, id++, SS_OP_DECAPS, x, DK, y, CT, i ? "z all ones" : "z all 0", seed, findings);
    }
    for (unsigned i = 0; i < 8; i++) { /* m, then d */
      static const char *const what[8] = {"m all 0", "m all ones", "m one bit", "m random",
                                          "d all 0", "d all ones", "d one bit", "d random"};
      unsigned bit = (unsigned)(ss_ct_rand(&s) % 256);
      memset(v, i % 4 == 1 ? 0xff : 0, 32);
      if (i % 4 == 2) v[bit / 8] = (uint8_t)(1u << (bit % 8));
      if (i % 4 == 3) fill(v, 32, &s);
      bad += i < 4 ? sweep_job(c, id++, SS_OP_ENCAPS, ek, EK, v, 32, what[i], seed, findings)
                   : sweep_job(c, id++, SS_OP_KEYGEN, v, 32, z, 32, what[i], seed, findings);
    }
    for (unsigned i = 0; i < 8; i++) {
      static const char *const what[8] = {"c valid",      "c of another m", "c all 0",        "c all ones",
                                          "c first byte", "c last of u",    "c first of v",   "c last byte"};
      memcpy(y, ct, CT);
      if (i == 1) {
        fill(v, 32, &s);
        ss_mlkem768_encaps_internal(k, y, ek, v);
      }
      if (i == 2 || i == 3) memset(y, i == 3 ? 0xff : 0, CT);
      if (i >= 4) y[flip[i - 4]] ^= 1;
      bad += sweep_job(c, id++, SS_OP_DECAPS, dk, DK, y, CT, what[i], seed, findings);
    }
  }
  *jobs = id;
  return bad;
}
