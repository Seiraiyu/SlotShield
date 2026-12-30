// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
/* ss_mlkem_prog_exec.c: the engine's program, run in C (design 1738, "Program-level KAT"; plan
 * ss 5.A). VERIFICATION ONLY. It runs the generated micro-op table (ss_mlkem_prog.h) in the order the
 * engine starts it, on IBUF, OBUF, the seed file and the polynomial slots, with the golden model's
 * building blocks (verif/golden) doing each step. Framing follows the job format in ssMlkemPkg.
 * The engine overlaps micro-ops (design 1828); here each one finishes before the next begins. Both give
 * the same bytes if the wait masks cover every hazard, which mlkem_sched.py proves and
 * ss_mlkem_prog_hazards() checks again from this table. The cycle model is the sequencer's rule (step()):
 * start when every unit in the wait mask is idle, with each unit's fixed cycles from the table and
 * SampleNTT's rho-dependent ones from sample_unit_cycles. Anything the engine could not do (an operand
 * outside its memory, a read of a slot holding nothing) is a fault: counted and printed. */
#include "ss_mlkem_prog_exec.h"

#include <stdio.h>
#include <string.h>

#include "../../golden/ss_fips202.h"
#include "../../golden/ss_mlkem.h"
#include "ss_mlkem_prog.h"

#define WB 8u          /* bytes per word */
#define POISON 0xFFFFu /* a coefficient no polynomial holds (>= q): an empty or clobbered slot */

int ss_prog_corrupt = -1;
unsigned long ss_prog_faults;

static uint8_t ibuf[SSMLKEM_BUF_WORDS * WB];
static uint8_t obuf[SSMLKEM_BUF_WORDS * WB];
static uint8_t seedf[SSMLKEM_SEED_WORDS * WB];
static ss_poly slots[SSMLKEM_N_SLOTS];
static unsigned flags[4];

static void fault(unsigned pc, const char *what) {
  ss_prog_faults++;
  printf("PROG_FAULT micro-op %u: %s\n", pc, what);
}

static uint64_t get64(const uint8_t *b) {
  uint64_t v = 0;
  for (unsigned j = 0; j < 8; j++) v |= (uint64_t)b[j] << (8 * j);
  return v;
}

static void put64(uint8_t *b, uint64_t v) {
  for (unsigned j = 0; j < 8; j++) b[j] = (uint8_t)(v >> (8 * j));
}

/* n words at addr of a buffer space; a fault, and a scratch area, if they don't fit. */
static uint8_t *mem(unsigned sp, unsigned addr, unsigned n, unsigned pc) {
  static uint8_t scratch[SSMLKEM_BUF_WORDS * WB];
  uint8_t *base = NULL;
  unsigned size = SSMLKEM_BUF_WORDS;
  if (sp == SSMLKEM_SP_IBUF) {
    base = ibuf;
  } else if (sp == SSMLKEM_SP_OBUF) {
    base = obuf;
  } else if (sp == SSMLKEM_SP_SEED) {
    base = seedf;
    size = SSMLKEM_SEED_WORDS;
  }
  if (base == NULL || n == 0 || addr + n > size) {
    fault(pc, "a buffer operand outside its memory");
    return scratch;
  }
  return base + (size_t)addr * WB;
}

static ss_poly *slot(unsigned sp, unsigned i, unsigned pc) {
  static ss_poly scratch;
  if (sp != SSMLKEM_SP_SLOT || i >= SSMLKEM_N_SLOTS) {
    fault(pc, "a slot operand that is not a slot");
    return &scratch;
  }
  return &slots[i];
}

/* A slot about to be read must hold a polynomial, not POISON. */
static const ss_poly *slot_in(unsigned sp, unsigned i, unsigned pc) {
  const ss_poly *f = slot(sp, i, pc);
  for (unsigned x = 0; x < SS_MLKEM_N; x++)
    if (f->c[x] >= SS_MLKEM_Q) {
      fault(pc, "reads a slot that holds no polynomial (unwritten, or a transform's clobbered source)");
      break;
    }
  return f;
}

static void poison(ss_poly *f) {
  for (unsigned x = 0; x < SS_MLKEM_N; x++) f->c[x] = POISON;
}

/* WIPE, and the state before every job: buffers and seed file zero, flags clear. The model poisons
 * the slots instead of zeroing them, so that a read before a write is caught (plan 5.A dec. 7). */
static void wipe(void) {
  memset(ibuf, 0, sizeof ibuf);
  memset(obuf, 0, sizeof obuf);
  memset(seedf, 0, sizeof seedf);
  for (unsigned i = 0; i < SSMLKEM_N_SLOTS; i++) poison(&slots[i]);
  memset(flags, 0, sizeof flags);
}

static void set_flag(unsigned flag) {
  if (flag != SSMLKEM_FL_NONE && flag < 4) flags[flag] = 1;
}

static int codec_d(unsigned d) { return d == 1 || d == 4 || d == 10 || d == 12; }

static int elem_d(unsigned d) { return d == 1 || d == 4 || d == 10; }

static void poly_op(unsigned pc, const ss_uop *u) {
  ss_poly *d = slot(u->d_sp, u->d_addr, pc);
  ss_poly t;
  switch (u->op) {
  case SSMLKEM_P_NTT:
  case SSMLKEM_P_INTT: {
    ss_poly *s = slot(u->a_sp, u->a_addr, pc);
    (void)slot_in(u->a_sp, u->a_addr, pc);
    if (s == d) {
      fault(pc, "a transform's source and result are the same slot");
      return;
    }
    *d = *s;
    if (u->op == SSMLKEM_P_NTT)
      ss_mlkem_ntt(d);
    else
      ss_mlkem_ntt_inv(d);
    poison(s); /* the transform uses its source bank as scratch (design 1629, "Ping-pong banks") */
    return;
  }
  case SSMLKEM_P_BM:
    ss_mlkem_multiply_ntts(&t, slot_in(u->a_sp, u->a_addr, pc), slot_in(u->b_sp, u->b_addr, pc));
    *d = t;
    return;
  case SSMLKEM_P_BMACC: {
    const ss_poly *acc = slot_in(u->d_sp, u->d_addr, pc);
    ss_mlkem_multiply_ntts(&t, slot_in(u->a_sp, u->a_addr, pc), slot_in(u->b_sp, u->b_addr, pc));
    for (unsigned x = 0; x < SS_MLKEM_N; x++) t.c[x] = (uint16_t)((acc->c[x] + t.c[x]) % SS_MLKEM_Q);
    *d = t;
    return;
  }
  case SSMLKEM_P_ADD:
  case SSMLKEM_P_SUB: {
    const ss_poly *f = slot_in(u->a_sp, u->a_addr, pc), *g = slot_in(u->b_sp, u->b_addr, pc);
    for (unsigned x = 0; x < SS_MLKEM_N; x++)
      t.c[x] = (uint16_t)(u->op == SSMLKEM_P_ADD ? (f->c[x] + g->c[x]) % SS_MLKEM_Q
                                                 : (f->c[x] + SS_MLKEM_Q - g->c[x]) % SS_MLKEM_Q);
    *d = t;
    return;
  }
  case SSMLKEM_P_COMP:
  case SSMLKEM_P_DECOMP: {
    const ss_poly *f = slot_in(u->a_sp, u->a_addr, pc);
    if (!elem_d(u->tail0)) {
      fault(pc, "Compress/Decompress d is not 1, 4 or 10");
      return;
    }
    for (unsigned x = 0; x < SS_MLKEM_N; x++)
      t.c[x] = u->op == SSMLKEM_P_COMP ? ss_mlkem_compress(f->c[x], u->tail0) : ss_mlkem_decompress(f->c[x], u->tail0);
    *d = t;
    return;
  }
  default:
    fault(pc, "an unknown polynomial op");
  }
}

/* SAMPLE's unit cycles, start to done, for a stream of which SampleNTT consumed `groups` 3-byte
 * groups: a cycle-by-cycle model of SsMlkemHashIo's SAMPLE path (plan 5.B Task 2). The core offers
 * its first squeeze beat at SS_SAMPLE_FIRST_BEAT; then one 8-byte lane a cycle while SsPolySampleNtt
 * has room (nb_mid <= 8 bytes after this cycle's group), 25 cycles from the 21st lane of a block to
 * the next block's first (24 rounds, one turnaround). SsPolySampleNtt takes one group a cycle from
 * cycle 2 while it holds 3 bytes, and is done 3 cycles after the cycle that takes the last group.
 * Every input is rho's (the stream is SHAKE128(rho || j || i)), so this is public time. */
static uint32_t sample_unit_cycles(unsigned groups) {
  unsigned nb = 0, lane = 0, used = 0;
  uint32_t offer = SS_SAMPLE_FIRST_BEAT;
  for (uint32_t c = 2; c < 100000u; c++) {
    unsigned can = nb >= 3u, mid = nb - 3u * can;
    unsigned load = (mid <= 8u) && c >= offer;
    if (can && ++used == groups) return c + 3u;
    nb = mid + 8u * load;
    if (load) offer = (++lane % 21u == 0) ? c + 25u : c + 1u;
  }
  return 0;
}

/* Runs one micro-op (not RESPOND or END). Returns its cycles beyond the table's fixed latency. */
static uint32_t run_uop(unsigned pc, const ss_uop *u) {
  switch (u->kind) {
  case SSMLKEM_U_POLY:
    poly_op(pc, u);
    return 0;
  case SSMLKEM_U_CBD: {
    uint8_t in[33], prf[128];
    memcpy(in, mem(u->a_sp, u->a_addr, 4, pc), 32);
    in[32] = u->tail0; /* PRF_2(s, N) = SHAKE256(s || N), 128 bytes (FIPS 203 4.1) */
    ss_shake256(prf, sizeof prf, in, sizeof in);
    ss_mlkem_sample_cbd2(slot(u->d_sp, u->d_addr, pc), prf);
    return 0;
  }
  case SSMLKEM_U_SAMPLE: {
    static uint8_t xof[SS_SAMPLE_NTT_MAX];
    uint8_t in[34];
    size_t used;
    memcpy(in, mem(u->a_sp, u->a_addr, 4, pc), 32);
    in[32] = u->tail0; /* XOF(rho || b32 || b33) */
    in[33] = u->tail1;
    ss_shake128(xof, sizeof xof, in, sizeof in);
    used = ss_mlkem_sample_ntt_stream(slot(u->d_sp, u->d_addr, pc), xof, sizeof xof);
    if (used == 0) {
      fault(pc, "SampleNTT ran out of XOF stream");
      return 0;
    }
    return sample_unit_cycles((unsigned)(used / 3));
  }
  case SSMLKEM_U_HASH: {
    static uint8_t in[SSMLKEM_BUF_WORDS * WB + 2];
    size_t nin = (size_t)u->n * WB, nout = (size_t)u->b_addr * WB;
    uint8_t *out;
    memcpy(in, mem(u->a_sp, u->a_addr, u->n, pc), nin);
    if (u->tail_len > 0) in[nin++] = u->tail0;
    if (u->tail_len > 1) in[nin++] = u->tail1;
    out = mem(u->d_sp, u->d_addr, u->b_addr, pc);
    if (u->op == SS_MODE_SHA3_256 && nout == 32)
      ss_sha3_256(out, in, nin);
    else if (u->op == SS_MODE_SHA3_512 && nout == 64)
      ss_sha3_512(out, in, nin);
    else if (u->op == SS_MODE_SHAKE128)
      ss_shake128(out, nout, in, nin);
    else if (u->op == SS_MODE_SHAKE256)
      ss_shake256(out, nout, in, nin);
    else
      fault(pc, "a Keccak mode with the wrong output length");
    return 0;
  }
  case SSMLKEM_U_ENCODE:
    if (!codec_d(u->op)) {
      fault(pc, "ByteEncode d is not 1, 4, 10 or 12");
      return 0;
    }
    ss_mlkem_byte_encode(mem(u->d_sp, u->d_addr, 4u * u->op, pc), slot_in(u->a_sp, u->a_addr, pc), u->op);
    return 0;
  case SSMLKEM_U_DECODE: {
    const uint8_t *b;
    ss_poly *f;
    if (!codec_d(u->op)) {
      fault(pc, "ByteDecode d is not 1, 4, 10 or 12");
      return 0;
    }
    b = mem(u->a_sp, u->a_addr, 4u * u->op, pc);
    f = slot(u->d_sp, u->d_addr, pc);
    ss_mlkem_byte_decode(f, b, u->op);
    if (u->op == 12) { /* FIPS 203 7.2: ByteEncode_12(ByteDecode_12(b)) == b */
      uint8_t back[384];
      ss_mlkem_byte_encode(back, f, 12);
      if (memcmp(back, b, sizeof back) != 0) set_flag(u->flag);
    }
    return 0;
  }
  case SSMLKEM_U_CMP: {
    const uint8_t *a = mem(u->a_sp, u->a_addr, u->n, pc), *b = mem(u->b_sp, u->b_addr, u->n, pc);
    if (memcmp(a, b, (size_t)u->n * WB) != 0) set_flag(u->flag); /* the RTL ORs every word: no early exit */
    return 0;
  }
  case SSMLKEM_U_SELECT: {
    static uint8_t a[SSMLKEM_BUF_WORDS * WB], b[SSMLKEM_BUF_WORDS * WB];
    size_t nb = (size_t)u->n * WB;
    uint8_t m = (u->flag < 4 && flags[u->flag]) ? 0xFFu : 0x00u, *d;
    memcpy(a, mem(u->a_sp, u->a_addr, u->n, pc), nb);
    memcpy(b, mem(u->b_sp, u->b_addr, u->n, pc), nb);
    d = mem(u->d_sp, u->d_addr, u->n, pc);
    for (size_t i = 0; i < nb; i++) d[i] = (uint8_t)(a[i] ^ ((a[i] ^ b[i]) & m)); /* mask arithmetic */
    return 0;
  }
  case SSMLKEM_U_MASK: {
    size_t nb = (size_t)u->n * WB;
    uint8_t m = (u->flag < 4 && flags[u->flag]) ? 0xFFu : 0x00u, *d = mem(u->d_sp, u->d_addr, u->n, pc);
    for (size_t i = 0; i < nb; i++) d[i] = (uint8_t)(d[i] & (uint8_t)~m);
    return 0;
  }
  case SSMLKEM_U_COPY: {
    uint8_t *dst = mem(u->d_sp, u->d_addr, u->n, pc);
    memmove(dst, mem(u->a_sp, u->a_addr, u->n, pc), (size_t)u->n * WB);
    return 0;
  }
  case SSMLKEM_U_WIPE:
    wipe();
    return 0;
  default:
    fault(pc, "a micro-op kind the interpreter does not run here");
    return 0;
  }
}

static int start_of(unsigned op) {
  switch (op) {
  case SSMLKEM_OP_KEYGEN: return SS_PROG_START_KEYGEN;
  case SSMLKEM_OP_ENCAPS: return SS_PROG_START_ENCAPS;
  case SSMLKEM_OP_DECAPS: return SS_PROG_START_DECAPS;
  case SSMLKEM_OP_EKCHECK: return SS_PROG_START_EKCHECK;
  case SSMLKEM_OP_DKCHECK: return SS_PROG_START_DKCHECK;
  default: return -1;
  }
}

int ss_mlkem_prog_first(unsigned op) { return start_of(op); }

int ss_mlkem_prog_wait(int pc) {
  return pc < 0 || pc >= SS_PROG_LEN || ss_prog[pc].unit >= SSMLKEM_N_UNITS ? -1 : (int)ss_prog[pc].wait_on;
}

static unsigned req_words(unsigned op) {
  switch (op) {
  case SSMLKEM_OP_KEYGEN: return SSMLKEM_REQ_WORDS_KEYGEN;
  case SSMLKEM_OP_ENCAPS: return SSMLKEM_REQ_WORDS_ENCAPS;
  case SSMLKEM_OP_DECAPS: return SSMLKEM_REQ_WORDS_DECAPS;
  case SSMLKEM_OP_EKCHECK: return SSMLKEM_REQ_WORDS_EKCHECK;
  default: return SSMLKEM_REQ_WORDS_DKCHECK;
  }
}

static unsigned rsp_words(unsigned op) {
  switch (op) {
  case SSMLKEM_OP_KEYGEN: return SSMLKEM_RSP_WORDS_KEYGEN;
  case SSMLKEM_OP_ENCAPS: return SSMLKEM_RSP_WORDS_ENCAPS;
  case SSMLKEM_OP_DECAPS: return SSMLKEM_RSP_WORDS_DECAPS;
  default: return SSMLKEM_RSP_WORDS_CHECK;
  }
}

int ss_mlkem_prog_find(unsigned kind, unsigned op) {
  int pc = start_of(op);
  if (pc < 0) return -1;
  for (; pc < SS_PROG_LEN && ss_prog[pc].kind != SSMLKEM_U_END; pc++)
    if (ss_prog[pc].kind == kind) return pc;
  return -1;
}

/* The sequencer's clock (SsMlkemSeq; mlkem_sched.py's replay() is the same rule). Cycle 0 is the job's
 * first FETCH. A micro-op starts SSMLKEM_LAT_SEQ cycles after the one before it, or when every unit in its
 * wait mask has been done for that long, whichever is later. lat already includes LAT_SEQ. */
typedef struct {
  uint32_t t;                     /* the last start */
  uint32_t idle[SSMLKEM_N_UNITS]; /* the first cycle a waiting micro-op may start in, by unit */
} seq_clock;

static uint32_t step(seq_clock *k, const ss_uop *u, uint32_t lat) {
  k->t += SSMLKEM_LAT_SEQ;
  for (unsigned b = 0; b < SSMLKEM_N_UNITS; b++)
    if ((u->wait_on >> b & 1u) != 0 && k->idle[b] > k->t) k->t = k->idle[b];
  if (u->unit < SSMLKEM_N_UNITS) k->idle[u->unit] = k->t + lat;
  return k->t;
}

uint32_t ss_mlkem_prog_unit(int pc, const uint8_t rho[32]) {
  static uint8_t xof[SS_SAMPLE_NTT_MAX];
  const ss_uop *u;
  uint8_t in[34];
  ss_poly a;
  if (pc < 0 || pc >= SS_PROG_LEN) return 0;
  u = &ss_prog[pc];
  if (u->kind != SSMLKEM_U_SAMPLE) return u->lat - SSMLKEM_LAT_SEQ;
  memcpy(in, rho, 32);
  in[32] = u->tail0;
  in[33] = u->tail1;
  ss_shake128(xof, sizeof xof, in, sizeof in);
  return sample_unit_cycles((unsigned)(ss_mlkem_sample_ntt_stream(&a, xof, sizeof xof) / 3));
}

int ss_mlkem_prog_cycles(unsigned op, const uint8_t rho[32], uint32_t *sample_cycles, uint32_t *job_cycles) {
  int pc = start_of(op);
  uint32_t smp = 0;
  seq_clock k = {0};
  if (pc < 0) return -1;
  for (; ss_prog[pc].kind != SSMLKEM_U_RESPOND; pc++) {
    uint32_t lat;
    if (ss_prog[pc].unit >= SSMLKEM_N_UNITS) return -1; /* a program without RESPOND */
    lat = ss_mlkem_prog_unit(pc, rho) + SSMLKEM_LAT_SEQ;
    if (ss_prog[pc].kind == SSMLKEM_U_SAMPLE) smp += lat;
    (void)step(&k, &ss_prog[pc], lat);
  }
  *sample_cycles = smp;
  *job_cycles = step(&k, &ss_prog[pc], 0); /* RESPOND's start */
  return 0;
}

/* What one micro-op touches, by name: up to three polynomial slots, and up to three word regions. Written from
 * ssMlkemPkg's field table, not from the generator's effects(), so the two check each other. */
typedef struct {
  unsigned slots;                          /* a bit per slot */
  struct {
    unsigned sp, lo, hi, wr;               /* words lo..hi-1 of a space; wr: written */
  } reg[3];
  unsigned nreg;
  unsigned ports;                          /* shared ports: bit 0 IBUF read, 1 OBUF read, 2 seed port a, 3 OBUF
                                              write, 4 seed write */
  unsigned flag_rd, flag_wr;               /* a bit per check flag */
} footprint;

static void word_region(footprint *f, unsigned sp, unsigned addr, unsigned n, unsigned wr, int hash) {
  if (sp == SSMLKEM_SP_SLOT || n == 0) return;
  f->reg[f->nreg].sp = sp;
  f->reg[f->nreg].lo = addr;
  f->reg[f->nreg].hi = addr + n;
  f->reg[f->nreg++].wr = wr;
  if (wr)
    f->ports |= sp == SSMLKEM_SP_SEED ? 16u : 8u;
  else if (sp == SSMLKEM_SP_SEED)
    f->ports |= hash ? 0u : 4u; /* SsMlkemHashIo has a seed copy of its own */
  else
    f->ports |= sp == SSMLKEM_SP_IBUF ? 1u : 2u;
}

static footprint touches(const ss_uop *u) {
  footprint f = {0};
  unsigned a = 1u << (u->a_addr & 15u), b = 1u << (u->b_addr & 15u), d = 1u << (u->d_addr & 15u);
  unsigned flag = u->flag == SSMLKEM_FL_NONE ? 0u : 1u << u->flag;
  switch (u->kind) {
  case SSMLKEM_U_POLY:
    f.slots = a | d;
    if (u->op == SSMLKEM_P_BM || u->op == SSMLKEM_P_BMACC || u->op == SSMLKEM_P_ADD || u->op == SSMLKEM_P_SUB)
      f.slots |= b;
    break;
  case SSMLKEM_U_CBD:
  case SSMLKEM_U_SAMPLE:
    f.slots = d;
    word_region(&f, u->a_sp, u->a_addr, 4, 0, 1);
    break;
  case SSMLKEM_U_HASH:
    word_region(&f, u->a_sp, u->a_addr, u->n, 0, 1);
    word_region(&f, u->d_sp, u->d_addr, u->b_addr, 1, 1);
    break;
  case SSMLKEM_U_ENCODE:
    f.slots = a;
    word_region(&f, u->d_sp, u->d_addr, 4u * u->op, 1, 0);
    break;
  case SSMLKEM_U_DECODE:
    f.slots = d;
    word_region(&f, u->a_sp, u->a_addr, 4u * u->op, 0, 0);
    f.flag_wr = flag;
    break;
  case SSMLKEM_U_CMP:
    word_region(&f, u->a_sp, u->a_addr, u->n, 0, 0);
    word_region(&f, u->b_sp, u->b_addr, u->n, 0, 0);
    f.flag_wr = flag;
    break;
  case SSMLKEM_U_SELECT:
    word_region(&f, u->a_sp, u->a_addr, u->n, 0, 0);
    word_region(&f, u->b_sp, u->b_addr, u->n, 0, 0);
    word_region(&f, u->d_sp, u->d_addr, u->n, 1, 0);
    f.flag_rd = flag;
    break;
  case SSMLKEM_U_MASK:
    word_region(&f, u->d_sp, u->d_addr, u->n, 0, 0);
    word_region(&f, u->d_sp, u->d_addr, u->n, 1, 0);
    f.flag_rd = flag;
    break;
  case SSMLKEM_U_COPY:
    word_region(&f, u->a_sp, u->a_addr, u->n, 0, 0);
    word_region(&f, u->d_sp, u->d_addr, u->n, 1, 0);
    break;
  default:
    break;
  }
  return f;
}

/* Why two micro-ops must not run at once, or NULL. */
static const char *clash(const ss_uop *u, const ss_uop *v) {
  footprint a = touches(u), b = touches(v);
  if (u->unit == v->unit) return "one unit";
  if ((a.slots & b.slots) != 0) return "one slot";
  if ((a.ports & b.ports) != 0) return "one memory port";
  if ((a.flag_wr & (b.flag_rd | b.flag_wr)) != 0 || (b.flag_wr & a.flag_rd) != 0) return "one check flag";
  for (unsigned i = 0; i < a.nreg; i++)
    for (unsigned j = 0; j < b.nreg; j++)
      if (a.reg[i].sp == b.reg[j].sp && (a.reg[i].wr | b.reg[j].wr) != 0 && a.reg[i].lo < b.reg[j].hi &&
          b.reg[j].lo < a.reg[i].hi)
        return "a word one of them writes";
  return NULL;
}

unsigned ss_mlkem_prog_hazards(unsigned op, const uint32_t *unit_cycles, unsigned drop_pc, unsigned drop_mask) {
  static uint32_t s[SS_PROG_LEN], e[SS_PROG_LEN];
  int first = start_of(op), pc;
  unsigned bad = 0;
  seq_clock k = {0};
  if (first < 0) return 1;
  for (pc = first; ss_prog[pc].unit < SSMLKEM_N_UNITS; pc++) {
    ss_uop u = ss_prog[pc];
    if ((unsigned)pc == drop_pc) u.wait_on &= (uint8_t)~drop_mask;
    s[pc] = step(&k, &u, unit_cycles[pc - first] + SSMLKEM_LAT_SEQ);
    e[pc] = s[pc] + unit_cycles[pc - first]; /* its done */
    for (int q = first; q < pc; q++) {
      const char *why = e[q] < s[pc] ? NULL : clash(&ss_prog[q], &ss_prog[pc]);
      if (why != NULL && ++bad <= 4 && drop_mask == 0)
        printf("PROG_HAZARD op %u: micro-ops %d and %d overlap and share %s\n", op, q, pc, why);
    }
  }
  return bad;
}

static uint64_t sat(uint64_t v, uint64_t max) { return v > max ? max : v; }

size_t ss_mlkem_prog_job(const uint8_t *req, size_t req_len, uint8_t *rsp) {
  uint64_t h = req_len >= WB ? get64(req) : 0, job = 0, smp = 0;
  seq_clock k = {0};
  unsigned op = (unsigned)(h >> 24) & 0xFFu, status = SSMLKEM_ST_OK, words = SSMLKEM_RSP_WORDS_CHECK;
  if (req_len < WB || (h & 0xFFFFu) != SSMLKEM_REQ_MAGIC || ((h >> 16) & 0xFFu) != SSMLKEM_VERSION)
    status = SSMLKEM_ST_BAD_HEADER;
  else if (start_of(op) < 0)
    status = SSMLKEM_ST_BAD_OP;
  else if (req_len != (size_t)req_words(op) * WB)
    status = SSMLKEM_ST_BAD_LENGTH;
  memset(rsp, 0, (size_t)SSMLKEM_RSP_WORDS_KEYGEN * WB);
  if (status == SSMLKEM_ST_OK) {
    int responded = 0;
    unsigned pc;
    wipe();
    memcpy(ibuf, req, req_len);
    words = rsp_words(op);
    for (pc = (unsigned)start_of(op); pc < SS_PROG_LEN; pc++) {
      ss_uop u = ss_prog[pc];
      uint32_t extra;
      if ((int)pc == ss_prog_corrupt) u.tail0 ^= 1u;
      if (u.kind == SSMLKEM_U_END) break;
      if (u.kind == SSMLKEM_U_RESPOND) {
        status = flags[SSMLKEM_FL_EK] ? SSMLKEM_ST_EK_INVALID
                 : flags[SSMLKEM_FL_DK] ? SSMLKEM_ST_DK_INVALID
                                        : SSMLKEM_ST_OK;
        memcpy(rsp + 2 * WB, obuf + 2 * WB, (size_t)(words - 2) * WB);
        job = step(&k, &u, 0);
        responded = 1;
        continue;
      }
      extra = run_uop(pc, &u);
      if (!responded) (void)step(&k, &u, u.lat + extra);
      if (u.kind == SSMLKEM_U_SAMPLE) smp += u.lat + extra;
    }
    if (!responded) fault(pc, "the program ended without RESPOND");
  }
  put64(rsp, SSMLKEM_RSP_MAGIC | (uint64_t)SSMLKEM_VERSION << 16 | (uint64_t)op << 24 | (h >> 32) << 32);
  put64(rsp + WB, status | sat(smp, SSMLKEM_SAMPLE_CYCLES_MAX) << 8 | sat(job, SSMLKEM_JOB_CYCLES_MAX) << 32);
  return (size_t)words * WB;
}
