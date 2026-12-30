/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_prov_stats.h: the provider's counters, in one mapping shared by every process that forks after
   the provider loads, and by slotshield-provstat through the file (design 1829, "Proof that the
   card did the work"). Numbers only. */
#ifndef SS_PROV_STATS_H
#define SS_PROV_STATS_H

#include <stdatomic.h>
#include <stdint.h>

#define SS_STATS_MAGIC 0x3154535653535353ull
#define SS_STATS_LIST(X)                                                                       \
  X(KEYGEN, "keygens")     /* done by this module's backend: the card, or liboqs in the twin */ \
  X(ENCAPS, "encaps")                                                                          \
  X(DECAPS, "decaps")                                                                          \
  X(CHECKS, "checks")      /* key checks */                                                    \
  X(SELFTEST, "selftests") /* the known-answer encaps when a context opens */                  \
  X(FALLBACK, "fallbacks") /* done by OpenSSL's ML-KEM because the card couldn't */            \
  X(RETRY, "retries")                                                                          \
  X(BUSY, "busy")          /* no free slot in time */                                          \
  X(SLOW, "slow")          /* no answer in time, from a card that was working */               \
  X(REFUSED, "refused")    /* the peer's or caller's key was bad */                            \
  X(FAILED, "failures")    /* operations that failed for good */                               \
  X(DOWN, "downs")         /* times a process marked the card down */
enum ss_stat {
#define X(id, name) SS_N_##id,
  SS_STATS_LIST(X)
#undef X
      SS_N_COUNT
};
struct ss_prov_stats {
  uint64_t magic;
  _Atomic uint64_t n[SS_N_COUNT];
};

/* Map path (made if missing, its counts kept), or anonymous shared memory if path is "". NULL on
   failure, or if path is a file that isn't a stats file: that is never overwritten. */
struct ss_prov_stats *ss_stats_open(const char *path);
const struct ss_prov_stats *ss_stats_read(const char *path); /* read-only, for the tool and tests */
void ss_stats_close(const struct ss_prov_stats *s);
extern const char *const ss_stats_names[SS_N_COUNT];

#define SS_COUNT(p, id) atomic_fetch_add_explicit(&(p)->st->n[SS_N_##id], 1, memory_order_relaxed)

#endif
