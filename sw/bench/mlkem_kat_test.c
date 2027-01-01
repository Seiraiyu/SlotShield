/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* mlkem_kat_test.c: unit tests of mlkem_kat.c on ssdma_fake's card with ss 5's engine program
   behind it (plan 5.C). Every check of the tool must also be seen failing: each T(red...) below
   breaks one thing and requires errors.
     mlkem-kat-test <verif/kat/vectors>    the last line is MLKEM_KAT_TEST tests=<n> failed=<n> */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "mlkem_kat.h"
#include "ss_mlkem_prog_exec.h"
#include "ssdma_fake.h"

static unsigned tests, failed;

static void T(int ok, const char *what) {
  tests++;
  if (!ok) failed++;
  printf("%s %s\n", ok ? "ok  " : "FAIL", what);
}

/* A card whose decaps takes one cycle more when K's first bit is set: a timing leak. */
static size_t leaky(const uint8_t *req, size_t n, uint8_t *rsp) {
  size_t m = ss_mlkem_prog_job(req, n, rsp);
  if (req[3] == SSMLKEM_OP_DECAPS && (rsp[16] & 1u)) rsp[12]++;
  return m;
}

/* A card whose keygen answers with its header only, so no answer ever gets stuck. */
static size_t no_stuck(const uint8_t *req, size_t n, uint8_t *rsp) {
  size_t m = ss_mlkem_prog_job(req, n, rsp);
  return req[3] == SSMLKEM_OP_KEYGEN ? 16 : m;
}

/* A card that accepts any dk. */
static size_t no_hash_check(const uint8_t *req, size_t n, uint8_t *rsp) {
  size_t m = ss_mlkem_prog_job(req, n, rsp);
  if (rsp[8] == SSMLKEM_ST_DK_INVALID) rsp[8] = SSMLKEM_ST_OK;
  return m;
}

/* A card that gives every second answer the tag of the one before it. */
static size_t twice(const uint8_t *req, size_t n, uint8_t *rsp) {
  static uint8_t last[4];
  static int odd;
  size_t m = ss_mlkem_prog_job(req, n, rsp);
  if (odd) memcpy(rsp + 4, last, 4);
  memcpy(last, rsp + 4, 4);
  odd = !odd;
  return m;
}

static int open_fake(struct kat_run *r, struct ssdma_fake *f, size_t (*engine)(const uint8_t *, size_t, uint8_t *)) {
  memset(r, 0, sizeof *r);
  if (ssdma_fake_init(f, &r->d, KAT_ARENA_MIN, 0x10000000u)) return -1;
  f->engine = engine;
  r->timeout_ms = 50;
  return 0;
}

int main(int argc, char **argv) {
  static struct kat_run r;
  struct ssdma_fake f;
  if (argc != 2) {
    fprintf(stderr, "usage: mlkem-kat-test <vectors directory>\n");
    return 2;
  }
  if (open_fake(&r, &f, ss_mlkem_prog_job)) return 2;
  T(kat_setup(&r) == 0 && r.id == 0x5353504300000004ull, "setup reads SSPC v4");
  T(kat_nist(&r, argv[1]) == 0 && r.errors == 0 && r.cases == KAT_NIST_CASES, "every NIST case passes");
  T(kat_chains(&r, 20, 1) == 0 && r.errors == 0 && r.cases == KAT_NIST_CASES + 80, "20 chains pass");
  T(kat_red(&r, 1) == 0 && r.errors == 0, "the red run passes on a good card");
  T(r.lo[1] && r.lo[2] && r.lo[3] && r.lo[4] && r.lo[5], "every op's cycles were seen");
  T(r.lo[4] == r.hi[4] && r.lo[5] == r.hi[5], "the two key checks take one time");
  f.corrupt = 1;
  T(kat_red(&r, 2) == 0 && r.errors > 0, "red: one flipped bit in an answer is caught");
  r.errors = 0;
  f.tagflip = 1;
  T(kat_red(&r, 3) == 0 && r.errors > 0, "red: a wrong tag is caught");
  r.errors = 0;
  f.halt = 1;
  T(kat_red(&r, 4) == -1 && r.errors > 0, "red: a halted channel is reported");
  T(kat_setup(&r) == 0, "setup recovers from the halt");
  r.errors = 0;
  T(kat_red(&r, 5) == 0 && r.errors == 0, "and the next jobs pass");
  f.stall = 1;
  T(kat_red(&r, 6) == -1 && r.errors > 0, "red: a silent card times out");
  T(kat_nist(&r, "/nonexistent") == -1, "red: missing vectors fail");
  ssdma_fake_free(&f);

  if (open_fake(&r, &f, ss_mlkem_prog_job)) return 2;
  T(kat_setup(&r) == 0 && kat_resets(&r, 3, 1) == 0 && r.errors == 0 && r.resets == 24 && r.hits >= 22 && r.cases == 96,
    "3 rounds of mid-job resets pass on a good card");
  f.stale = 1;
  T(kat_resets(&r, 1, 2) == 0 && r.errors > 0, "red: an answer left over from before the reset is caught");
  ssdma_fake_free(&f);
  if (open_fake(&r, &f, ss_mlkem_prog_job)) return 2;
  T(kat_setup(&r) == 0, "a fresh card");
  f.hang = 1;
  T(kat_resets(&r, 1, 3) == -1 && r.errors > 0 && r.resets == 1, "red: a reset that never finishes stops the run at once");
  ssdma_fake_free(&f);

  if (open_fake(&r, &f, no_stuck)) return 2;
  T(kat_setup(&r) == 0 && kat_resets(&r, 1, 4) == 0 && r.hits < 5 && r.errors > 0, "red: resets that miss the stuck answer are caught");
  ssdma_fake_free(&f);

  if (open_fake(&r, &f, NULL)) return 2;
  T(kat_setup(&r) == 0 && kat_red(&r, 7) == 0 && r.errors > 0, "red: a loopback card fails");
  ssdma_fake_free(&f);
  if (open_fake(&r, &f, leaky)) return 2;
  T(kat_setup(&r) == 0 && kat_chains(&r, 16, 1) == 0 && r.errors > 0, "red: a one-cycle timing leak is caught");
  ssdma_fake_free(&f);
  if (open_fake(&r, &f, no_hash_check)) return 2;
  T(kat_setup(&r) == 0 && kat_red(&r, 8) == 0 && r.errors > 0, "red: a card that skips the dk check is caught");
  ssdma_fake_free(&f);
  if (open_fake(&r, &f, ss_mlkem_prog_job)) return 2;
  f.swap = 1;
  T(kat_setup(&r) == 0 && kat_chains(&r, 20, 1) == 0 && r.errors == 0 && r.cases == 80, "answers out of order pass");
  ssdma_fake_free(&f);
  if (open_fake(&r, &f, twice)) return 2;
  T(kat_setup(&r) == 0 && kat_chains(&r, 1, 1) == 0 && r.errors >= 2, "red: two answers with one tag are caught");
  ssdma_fake_free(&f);
  if (open_fake(&r, &f, ss_mlkem_prog_job)) return 2;
  f.version = 2;
  T(kat_setup(&r) == -1, "red: an SSPC v2 card is refused");
  ssdma_fake_free(&f);
  printf("MLKEM_KAT_TEST tests=%u failed=%u\n", tests, failed);
  return failed ? 1 : 0;
}
