/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss-ct-test <part> <dir> <seed>: ss CT's timing harness (design 1827, "Verifying the harness on
   Subaya"). The parts don't depend on each other. sw-build runs stats on every push; ct-harness runs the
   other two, side by side, nightly:
     stats    the predicted cycles, and the statistics on made-up samples
     clean    whole comparisons on the fake card with its made-up clock: they must pass, and the
              controls must find their delays
     spoiled  leaks, noise, wrong keys and wrong answers: each must be named for what it is
   <dir> takes the captures. Prints CHECK FAILED lines and CT_RESULT part=<p> checks=<n> errors=<e>;
   exits 1 on any error. Lines the harness itself prints in part spoiled are expected. */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ss_checks.h"
#include "ss_mlkem.h"
#include "ss_mlkem_prog_exec.h"
#include "ss_vectors.h"
#include "ssmlkem_job.h"

static struct ss_tally t;
#define T(ok, what) ss_tally_check(&t, (ok), (what), 0)

/* ---- the predicted cycles ---- */
static uint64_t xs(uint64_t *s) { /* slotshield-tool's generator, to rebuild run 557's jobs */
  *s ^= *s << 13;
  *s ^= *s >> 7;
  *s ^= *s << 17;
  return *s;
}

static void t_cycles(void) {
  /* Measured on the kit, build 1050: job_cycles - sample_cycles of every op (run 520), and the lowest
     and highest job_cycles of `slotshield-tool cycles 200`, seed 1, whose 24 jobs are rebuilt here
     (run 557). docs/hw/runs/hw-505-528.md, hw-532-563.md */
  static const uint32_t fixed[6] = {0, 6903, 9693, 14545, 405, 386};
  static const uint32_t lo[4] = {0, 9009, 11809, 16657}, hi[4] = {0, 9055, 11842, 16695};
  static uint8_t ek[SS_EK_BYTES], dk[SS_DK_BYTES], ct[SS_CT_BYTES], q[SS_MAX_JOB_BYTES], p[SS_MAX_JOB_BYTES];
  uint32_t a[4] = {~0u, ~0u, ~0u, ~0u}, b[4] = {0}, smp, job;
  uint64_t s = 1;
  int same = 1, plain = 1;
  for (unsigned i = 0; i < 24; i++) {
    uint8_t r[96], k[32], *rho = ek + SS_EK_BYTES - 32;
    unsigned op = 1 + i % 3;
    size_t n = 8;
    for (unsigned j = 0; j < 96; j += 8) {
      uint64_t v = xs(&s);
      memcpy(r + j, &v, 8);
    }
    ss_mlkem768_keygen_internal(ek, dk, r, r + 32);
    ss_mlkem768_encaps_internal(k, ct, ek, r + 64);
    for (unsigned o = 1; o <= 5; o++) { /* the difference is one value per op, whatever rho is */
      if (ss_mlkem_prog_cycles(o, rho, &smp, &job)) plain = 0;
      if (job - smp != fixed[o]) plain = 0;
    }
    if (ss_mlkem_prog_cycles(op, rho, &smp, &job)) same = 0;
    if (job < a[op]) a[op] = job;
    if (job > b[op]) b[op] = job;
    memset(q, 0, sizeof q);
    q[0] = SSMLKEM_REQ_MAGIC & 0xff;
    q[1] = SSMLKEM_REQ_MAGIC >> 8;
    q[2] = SSMLKEM_VERSION;
    q[3] = (uint8_t)op;
    if (op == 1) memcpy(q + n, r, 64), n += 64;
    if (op == 2) memcpy(q + n, ek, sizeof ek), memcpy(q + n + sizeof ek, r + 64, 32), n += sizeof ek + 32;
    if (op == 3) memcpy(q + n, dk, sizeof dk), memcpy(q + n + sizeof dk, ct, sizeof ct), n += sizeof dk + sizeof ct;
    ss_mlkem_prog_job(q, n, p);
    if (ss_le32(p + 8) != smp << 8 || ss_le32(p + 12) != job) same = 0;
  }
  printf("predicted job_cycles: keygen %u..%u encaps %u..%u decaps %u..%u\n", a[1], b[1], a[2], b[2], a[3], b[3]);
  T(memcmp(a + 1, lo + 1, 12) == 0 && memcmp(b + 1, hi + 1, 12) == 0, "the predicted cycles are those measured in run 557");
  T(plain, "job_cycles - sample_cycles is the value measured in run 520, for every op and rho");
  T(same, "the prediction from op and rho equals the program run's counters");
  T(ss_mlkem_prog_cycles(9, ek, &smp, &job) == -1, "an unknown op has no prediction");
}

int main(int argc, char **argv) {
  const char *part = argc == 4 ? argv[1] : "";
  if (!strcmp(part, "stats")) {
    t_cycles();
  } else {
    fprintf(stderr, "usage: ss-ct-test stats|clean|spoiled <dir> <seed>\n");
    return 2;
  }
  printf("CT_RESULT part=%s checks=%lu errors=%lu\n", part, t.checks, t.errors);
  return t.errors || t.checks == 0;
}
