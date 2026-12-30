/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_prov_open_fake.h: how a test turns the fake card's knobs. The struct sits in a file named by
   SS_FAKE_CTL, mapped by the test, by the module and by whatever they fork. */
#ifndef SS_PROV_OPEN_FAKE_H
#define SS_PROV_OPEN_FAKE_H

#include <stdatomic.h>
#include <stdint.h>

enum ss_fake_mode {
  SS_FAKE_OK,
  SS_FAKE_BUSY,  /* the ring stays full */
  SS_FAKE_SLOW,  /* no answer, but the driver's completed count moves */
  SS_FAKE_STUCK, /* no answer, and nothing moves */
  SS_FAKE_GONE   /* the card is lost */
};
struct ss_fake_ctl {
  _Atomic int open_err;           /* opening fails with this errno */
  _Atomic int loopback;           /* new contexts get a loopback image */
  _Atomic int mode;               /* enum ss_fake_mode */
  _Atomic int losses;             /* raise it to lose the card: contexts open now are dead for good */
  _Atomic int lose_in;            /* the n-th job from now takes the card with it, as if losses rose */
  _Atomic int op_err, op_err_n;   /* the next n jobs complete with this errno */
  _Atomic int lag_ms;             /* every answer takes this long, and other processes' jobs finish meanwhile */
  _Atomic int full_ms;            /* the ring is full for this long before it takes a job */
  _Atomic int open_ms;            /* opening takes this long */
  _Atomic uint64_t latest;        /* the latest time (ns, CLOCK_MONOTONIC) any wait was allowed to last until */
  _Atomic int garble_n;           /* the next n answers have a broken header */
  _Atomic int corrupt_n;          /* the next n answers have one wrong bit in their data */
  _Atomic int opens, closes, jobs, done; /* counts; jobs and done are the driver's submitted and completed */
  _Atomic int lost, timeouts, resets;    /* jobs that a reset failed: like the driver, not in done */
  _Atomic int inside;             /* threads inside the fake: its freed memory isn't the provider's */
};

#endif
