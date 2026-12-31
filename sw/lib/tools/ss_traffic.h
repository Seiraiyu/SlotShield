/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_traffic.h: traffic for the engine cluster (plan 7.E), used by slotshield-tool. Every answer is compared
   with one worked out beforehand, so a figure printed here counts only right answers. */
#ifndef SS_TRAFFIC_H
#define SS_TRAFFIC_H

#include <stdint.h>
#include <sys/types.h>

#include "slotshield.h"
#include "ssmlkem_job.h"

/* 7 each of keygen, encaps and decaps, in turn. 7 and 21 share no factor with the card's 8 engines, a process's 64
   jobs or the driver's 256 slots. So whatever goes round in one of those never gets the same golden job twice in a
   row, and an old answer left in an engine or a buffer is a wrong one (t_stale in ss_lib_test) */
#define SS_GOLD 21u
#define SS_REQ_MAX (SSMLKEM_REQ_WORDS_DECAPS * 8u)
#define SS_RSP_MAX (SSMLKEM_RSP_WORDS_KEYGEN * 8u)
#define SS_WORKERS 16u

/* A job with a known answer: the request; the response's second word (status and both cycle counters) from the
   engine's program run in C; and the response from byte 16, on which the golden model and that program agree */
struct ss_gold {
  unsigned op;
  uint32_t in_len, len;
  uint8_t req[SS_REQ_MAX], w1[8], pay[SS_RSP_MAX];
};
extern struct ss_gold ss_gold[SS_GOLD];
int ss_gold_init(uint64_t seed); /* 0, or -1: the golden model and the engine's program disagree */

struct ss_traffic {
  unsigned procs;       /* 1 to SS_WORKERS processes, each with its own context */
  int lib;              /* 0: raw jobs, 64 on the card at a time. 1: ss_mlkem768_batch, 64 a call */
  unsigned op;          /* SS_OP_KEYGEN, _ENCAPS or _DECAPS; 0: all three in equal parts */
  unsigned long n;      /* jobs for each process; 0: until during() returns */
  ss_ctx *(*open)(void);
  /* What the caller does to the card meanwhile. Calls ss_struck_before/after around each engine reset.
     Returns 0, or an error that ends the run. On the fake card everything is one process: it is called before
     each submission instead, with step counting from 0, until it returns 1 */
  int (*during)(ss_ctx *c, unsigned long step, void *arg);
  void *arg;
  ss_ctx *here;         /* set for the fake card: the only context there is */
};

struct ss_traffic_out {
  uint64_t good[4];     /* right answers, by op; [0] is all of them */
  uint64_t fault;       /* raw: ENGINE_FAULT answers. Each one's job was on the card during an engine reset */
  uint64_t most;        /* raw: the most ENGINE_FAULT answers on one reset's account, of those that can be told: the job
                           was on the card during one reset only. For resets further apart than a job is out */
  uint64_t unsure;      /* raw: the ENGINE_FAULT answers that can't be told */
  uint64_t twice;       /* lib: -EIO results. Each one's call saw two engine resets or more */
  uint64_t bad;         /* anything else */
  double secs;          /* from the first process's start to the last one's end */
};

/* 0, or -1: a process or its context could not be had, or during() failed. */
int ss_traffic_run(const struct ss_traffic *t, struct ss_traffic_out *o);
double ss_traffic_rate(const struct ss_traffic_out *o); /* right answers a second */
/* Call it first in a child. The child then dies when its parent does, and doesn't start if that is gone already:
   a client that nobody waits for would keep the card and the CPUs busy for ever. */
void ss_die_with(pid_t parent);
/* The time that permille of n sorted ones stay under: 500 is the median (the later one of an even n's two) */
uint64_t ss_quantile(const uint64_t *sorted, unsigned long n, unsigned permille);
void ss_struck_before(void);
void ss_struck_after(void);

/* Did n resets of single engines fail a plausible number of jobs? idle of them found the engine without a job,
   read just before the reset. At most two jobs each: an engine has two input banks. At the least:
   raw jobs are refilled before the card runs out, so nearly every reset must take one, whatever idle says.
   Library calls come in batches with pauses between them. So there only the resets of a busy engine count, and
   nine in ten of those must take a job; the rest is for an engine that finished in the few microseconds between
   the look and the reset, which is seldom, as a busy engine mostly has two jobs. And one reset in ten must have
   met a busy engine: that is 1,000 retries in a run of 10,000, and below it the run tests too little. */
int ss_struck_enough(int lib, uint64_t n, uint64_t idle, uint64_t failed);
/* Whether the failed jobs of a whole run are what its resets explain. IDLE: the engine that is reset has no job, so
   none may fail. RAW: enough, and the driver's count of them is the programs' count of ENGINE_FAULT answers. LIB:
   enough (its programs see no ENGINE_FAULT: the library retries) */
enum ss_struck { SS_STRUCK_RAW, SS_STRUCK_LIB, SS_STRUCK_IDLE };
int ss_struck_ok(enum ss_struck mode, uint64_t n, uint64_t idle, uint64_t failed, uint64_t faults);
/* engine-resets-apart: no reset failed more than the two jobs an engine holds, as far as can be told, and that can be
   told for at least half of the failed jobs. It can't see a reset that fails one job of its own engine and one of
   another: that is two as well */
int ss_blame_ok(uint64_t most, uint64_t unsure, uint64_t failed);

/* n single library calls of one op, one after another, each timed from the call to its return and compared
   after it. ns[n] in the order they ran. Returns the number of wrong ones. */
unsigned long ss_alone(ss_ctx *c, unsigned op, unsigned long n, uint64_t *ns);

#endif
