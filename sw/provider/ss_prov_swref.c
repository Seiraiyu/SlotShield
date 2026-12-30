/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_prov_swref.c: slotshield_swref.so, the software twin: the same provider with liboqs in the card's
   place. It is ss 9's CPU baseline (design 1829, "The CPU baseline for ss 9") and is never installed
   beside the card's module as a fallback. */
#include <string.h>

#include <openssl/crypto.h>
#include <oqs/oqs.h>

#include "ss_prov.h"

int ss_be_init(struct ss_prov *p) {
  OQS_init();
  if (p->require_avx2 && !(OQS_CPU_has_extension(OQS_CPU_EXT_AVX2) && OQS_CPU_has_extension(OQS_CPU_EXT_BMI2))) {
    ss_prov_log("require_avx2 = 1 and this CPU has no AVX2");
    return 0;
  }
  ss_prov_log("ML-KEM-768 on the CPU with liboqs %s: this is the baseline, not the card", OQS_version());
  return 1;
}

int ss_be_ready(struct ss_prov *p) {
  (void)p;
  return 1;
}

void ss_be_teardown(struct ss_prov *p) { (void)p; }

int ss_be_run(struct ss_prov *p, const struct ss_be_op *o) {
  static const uint8_t zero[SS_CT_BYTES];
  uint8_t c[SS_CT_BYTES], k[SS_KEY_BYTES], seed[64];
  OQS_STATUS r = OQS_ERROR;
  switch (o->op) {
  case SS_OP_KEYGEN:
    memcpy(seed, o->a, 32);
    memcpy(seed + 32, o->b, 32);
    r = OQS_KEM_ml_kem_768_keypair_derand(o->x, o->y, seed);
    OPENSSL_cleanse(seed, sizeof seed);
    if (r != OQS_SUCCESS) {
      SS_COUNT(p, FAILED);
      return SS_BE_FAIL;
    }
    SS_COUNT(p, KEYGEN);
    return SS_BE_OK;
  case SS_OP_ENCAPS: r = OQS_KEM_ml_kem_768_encaps_derand(o->x, o->y, o->a, o->b); break;
  case SS_OP_DECAPS: r = OQS_KEM_ml_kem_768_decaps(o->x, o->b, o->a); break;
  /* liboqs has no separate checks: an encaps or a decaps makes them, and we drop its answer */
  case SS_OP_CHECK_EK: r = OQS_KEM_ml_kem_768_encaps_derand(c, k, o->a, zero); break;
  case SS_OP_CHECK_DK: r = OQS_KEM_ml_kem_768_decaps(k, zero, o->a); break;
  default: break;
  }
  OPENSSL_cleanse(k, sizeof k);
  if (r != OQS_SUCCESS) { /* with inputs of the right length it fails only on a bad key */
    SS_COUNT(p, REFUSED);
    return SS_BE_REFUSED;
  }
  if (o->op == SS_OP_ENCAPS) SS_COUNT(p, ENCAPS);
  else if (o->op == SS_OP_DECAPS) SS_COUNT(p, DECAPS);
  else SS_COUNT(p, CHECKS);
  return SS_BE_OK;
}
