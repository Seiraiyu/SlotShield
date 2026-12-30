/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ssmlkem-kat: the ML-KEM-768 engine on the kit (design 1738, "On the kit"; plan 5.C): jobs through
   ss 4's rings, over VFIO as ssdma-loop, or on the in-memory fake with ss 5's program behind it.
     ssmlkem-kat (--bdf 0000:85:00.0 --group /dev/vfio/7 | --fake engine|loopback|v2)
                 [--mode id|nist|chains|red|resets|all] [--chains N] [--seed S] [--vectors DIR]
     id      setup only: BAR0 ID must be SSPC v3 or v4
     nist    every NIST ML-KEM-768 case and both check sets (167)
     chains  N random keygen, encaps, decaps, tampered decaps chains against the golden model
     red     a damaged dk gives DK_INVALID, a bad magic BAD_HEADER, and the next job passes
     resets  N rounds of eight soft resets with a job in the card, four good jobs after each. Not in
             all: a card this breaks needs programming again, so it is asked for by name
     all     nist, chains, red
   The last line is SSMLKEM_RESULT mode=<m> id=<BAR0 ID> cases=<n> checks=<n> errors=<n> and the
   lowest and highest job_cycles of each op seen; exit 0 only for errors=0. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "mlkem_kat.h"
#include "ss_mlkem_prog_exec.h"
#include "ssdma_fake.h"
#include "ssdma_vfio.h"

#define ARENA_IOVA 0x10000000ull /* below 4 GiB, as ssdma-loop */

static void usage(void) {
  fprintf(stderr, "usage: ssmlkem-kat (--bdf <dddd:bb:dd.f> --group /dev/vfio/<n> | --fake engine|loopback|v2)\n"
                  "                   [--mode id|nist|chains|red|resets|all] [--chains N] [--seed S] [--vectors DIR]\n");
  exit(2);
}

int main(int argc, char **argv) {
  static const char *const op[] = { "", "keygen", "encaps", "decaps", "ekcheck", "dkcheck" };
  static struct kat_run r;
  static struct ssdma_fake fk;
  static struct ssdma_vfio vf;
  const char *bdf = NULL, *group = NULL, *fake = NULL, *mode = "all", *dir = "verif/kat/vectors";
  unsigned long chains = 1000;
  uint64_t seed = 1;
  int all, rc;
  for (int i = 1; i < argc; i += 2) {
    const char *a = argv[i], *v = i + 1 < argc ? argv[i + 1] : NULL;
    if (!v) usage();
    if (!strcmp(a, "--bdf")) bdf = v;
    else if (!strcmp(a, "--group")) group = v;
    else if (!strcmp(a, "--fake")) fake = v;
    else if (!strcmp(a, "--mode")) mode = v;
    else if (!strcmp(a, "--chains")) chains = strtoul(v, NULL, 0);
    else if (!strcmp(a, "--seed")) seed = strtoull(v, NULL, 0);
    else if (!strcmp(a, "--vectors")) dir = v;
    else usage();
  }
  all = !strcmp(mode, "all");
  if (!(all || !strcmp(mode, "id") || !strcmp(mode, "nist") || !strcmp(mode, "chains") || !strcmp(mode, "red") || !strcmp(mode, "resets")) ||
      chains == 0 || (fake ? strcmp(fake, "engine") && strcmp(fake, "loopback") && strcmp(fake, "v2") : !bdf || !group))
    usage();
  if (fake ? ssdma_fake_init(&fk, &r.d, KAT_ARENA_MIN, ARENA_IOVA)
           : ssdma_vfio_open(&vf, &r.d, group, bdf, KAT_ARENA_MIN, ARENA_IOVA)) {
    printf("SSMLKEM_RESULT mode=%s id=0x0 cases=0 checks=0 errors=1 open=failed\n", mode);
    return 1;
  }
  if (fake && strcmp(fake, "loopback")) fk.engine = ss_mlkem_prog_job;
  if (fake && !strcmp(fake, "v2")) fk.version = 2;
  r.timeout_ms = 2000; /* 64 decaps at 100 MHz take 11 ms */
  rc = kat_setup(&r);
  if (!rc && (all || !strcmp(mode, "nist"))) rc = kat_nist(&r, dir);
  if (!rc && (all || !strcmp(mode, "chains"))) rc = kat_chains(&r, chains, seed);
  if (!rc && (all || !strcmp(mode, "red"))) rc = kat_red(&r, seed);
  if (!rc && !strcmp(mode, "resets")) rc = kat_resets(&r, chains, seed);
  if (ssdma_reset(&r.d, 100)) kat_note(&r, "the last soft reset did not finish");
  if (fake) ssdma_fake_free(&fk);
  else ssdma_vfio_close(&vf);
  if (rc && r.errors == 0) kat_note(&r, "the run stopped early");
  if (r.errors) printf("first error: %s\n", r.first);
  printf("SSMLKEM_RESULT mode=%s id=0x%016llx cases=%llu checks=%llu errors=%llu", mode, (unsigned long long)r.id,
         (unsigned long long)r.cases, (unsigned long long)r.checks, (unsigned long long)r.errors);
  for (unsigned i = 1; i <= 5; i++)
    if (r.lo[i]) printf(" %s_cycles=%u..%u", op[i], r.lo[i], r.hi[i]);
  if (r.resets) printf(" resets=%llu hits=%llu", (unsigned long long)r.resets, (unsigned long long)r.hits);
  printf("\n");
  return r.errors ? 1 : 0;
}
