/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* slotshield-provstat <stats file>: print the provider's counters, one name=value a line. */
#include <inttypes.h>
#include <stdio.h>

#include "ss_prov_stats.h"

int main(int argc, char **argv) {
  const struct ss_prov_stats *s;
  if (argc != 2) {
    fprintf(stderr, "usage: slotshield-provstat <stats file>\n");
    return 2;
  }
  if (!(s = ss_stats_read(argv[1]))) {
    fprintf(stderr, "slotshield-provstat: %s: missing, or not a stats file\n", argv[1]);
    return 1;
  }
  for (int i = 0; i < SS_N_COUNT; i++)
    printf("%s=%" PRIu64 "\n", ss_stats_names[i], atomic_load_explicit(&s->n[i], memory_order_relaxed));
  ss_stats_close(s);
  return 0;
}
