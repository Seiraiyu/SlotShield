/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_checks.h: the ML-KEM-768 checks run through libslotshield, shared by ss-lib-test (Subaya, on
   the fake engine) and slotshield-tool (bc2, on the card; plans 6.C, 6.D), so the on-kit run is
   the test that passed on Subaya. Failures print "CHECK FAILED <what> (case <id>)", the first 20. */
#ifndef SS_CHECKS_H
#define SS_CHECKS_H

#include <stdint.h>

#include "slotshield.h"

struct ss_tally {
  unsigned long checks, errors, cases;
};

void ss_tally_check(struct ss_tally *t, int ok, const char *what, unsigned long id);
/* Every NIST case in dir, byte for byte. 0, or -1 if a vector file is missing or malformed. */
int ss_check_nist(ss_ctx *c, const char *dir, struct ss_tally *t);
/* n keygen -> encaps -> decaps -> tampered-decaps chains against the golden model; every 8th also
   a bad ek (a coefficient >= q) and a bad dk (its H(ek) flipped). */
void ss_check_chains(ss_ctx *c, unsigned long n, uint64_t seed, struct ss_tally *t);
/* n keygens in one ss_mlkem768_batch call, against the golden model */
void ss_check_batch(ss_ctx *c, unsigned n, uint64_t seed, struct ss_tally *t);

#endif
