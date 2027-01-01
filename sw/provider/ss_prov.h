/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_prov.h: what the provider's files share (design 1829). One provider instance, its settings, the
   counters, and the seam to whatever computes ML-KEM-768 (ss_prov_card.c or ss_prov_swref.c). */
#ifndef SS_PROV_H
#define SS_PROV_H

#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>

#include <openssl/core.h>
#include <openssl/core_dispatch.h>
#include <openssl/types.h>

#include "slotshield.h"
#include "ss_prov_stats.h"

#ifndef SS_PROV_NAME
#define SS_PROV_NAME "slotshield" /* build.sh sets slotshield_swref for the software twin */
#endif

struct ss_prov {
  const OSSL_CORE_HANDLE *core;
  struct ss_prov_stats *st;     /* shared by every process forked after init */
  int closed;                   /* set up wrongly: refuse every operation (see OSSL_provider_init) */
  int software;                 /* on_card_failure: 0 fail, 1 software */
  char device[256], stats[256]; /* "" is the default device, or no file */
  uint64_t slot_wait_ns, answer_wait_ns;
  int require_avx2;             /* the software twin only */
  OSSL_LIB_CTX *child;          /* software fallback only: OpenSSL's own ML-KEM */
  pthread_key_t key;            /* card backend: this thread's context */
  int have_key;
  _Atomic uint64_t down_until;  /* card backend: 0, or don't try the card before this time (ns) */
  _Atomic unsigned outage;      /* card backend: raised by each outage; an older context is stale */
  _Atomic uint64_t last_log;    /* repeats at most once a minute */
  _Atomic uint64_t last_away;   /* the same for "the card was away", which other lines mustn't hide */
};

/* What computes. Seeds come in and nothing is drawn here. Each returns SS_BE_OK, SS_BE_REFUSED (the
   caller's key is bad, never the backend's fault) or SS_BE_FAIL (it couldn't be done). */
enum { SS_BE_OK = 0, SS_BE_REFUSED = 1, SS_BE_FAIL = -1 };
struct ss_be_op {
  unsigned op; /* SS_OP_* with slotshield.h's inputs and outputs */
  const uint8_t *a, *b;
  uint8_t *x, *y;
};
int ss_be_init(struct ss_prov *p);  /* 1, or 0: it can never work with these settings */
int ss_be_ready(struct ss_prov *p); /* would an operation be tried now? */
void ss_be_teardown(struct ss_prov *p);
int ss_be_run(struct ss_prov *p, const struct ss_be_op *o);
int ss_prov_run(struct ss_prov *p, const struct ss_be_op *o); /* ss_be_run, unless closed */

/* OpenSSL's ML-KEM-768 with the same seeds (ss_prov_soft.c): on_card_failure = software */
int ss_soft_init(struct ss_prov *p, const OSSL_DISPATCH *in);
void ss_soft_teardown(struct ss_prov *p);
int ss_soft_run(struct ss_prov *p, const struct ss_be_op *o);

/* How the card backend reaches a card: the driver (ss_prov_open.c), or the fake (tests) */
ss_ctx *ss_prov_open(const char *device);

/* One line on stderr. No keys, seeds, ciphertexts or addresses: error codes and counts only. */
void ss_prov_log(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
int ss_prov_random(uint8_t *b, size_t n); /* getrandom(): 1, or 0 */

/* One ML-KEM-768 key. ek is always there when pub is set; dk is on OpenSSL's secure heap. */
struct ss_key {
  struct ss_prov *p;
  int pub;
  uint8_t ek[SS_EK_BYTES];
  uint8_t *dk; /* NULL: public only */
};

extern const OSSL_DISPATCH ss_keymgmt_functions[];
extern const OSSL_DISPATCH ss_kem_functions[];

#endif
