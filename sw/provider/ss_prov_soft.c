/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_prov_soft.c: on_card_failure = software: OpenSSL's own ML-KEM-768, with the seeds the card would
   have had, so there is only ever one secret for one m. It fetches with provider=default in a child
   library context, so it can't come back to us. This file holds no ML-KEM code. */
#include <string.h>

#include <openssl/core_names.h>
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/params.h>
#include <openssl/provider.h>

#include "ss_prov.h"

#define ALG "ML-KEM-768"
#define PROPQ "provider=default"

int ss_soft_init(struct ss_prov *p, const OSSL_DISPATCH *in) {
  return (p->child = OSSL_LIB_CTX_new_child(p->core, in)) != NULL;
}

void ss_soft_teardown(struct ss_prov *p) {
  OSSL_LIB_CTX_free(p->child);
  p->child = NULL;
}

static EVP_PKEY *load(struct ss_prov *p, const char *name, const uint8_t *key, size_t n, int sel) {
  OSSL_PARAM q[2] = {OSSL_PARAM_construct_octet_string(name, (void *)(uintptr_t)key, n), OSSL_PARAM_construct_end()};
  EVP_PKEY_CTX *c = EVP_PKEY_CTX_new_from_name(p->child, ALG, PROPQ);
  EVP_PKEY *k = NULL;
  if (c && EVP_PKEY_fromdata_init(c) > 0 && EVP_PKEY_fromdata(c, &k, sel, q) <= 0) k = NULL;
  EVP_PKEY_CTX_free(c);
  return k;
}

static int keygen(struct ss_prov *p, const struct ss_be_op *o) {
  uint8_t seed[64];
  OSSL_PARAM q[2] = {OSSL_PARAM_construct_octet_string(OSSL_PKEY_PARAM_ML_KEM_SEED, seed, sizeof seed),
                     OSSL_PARAM_construct_end()};
  EVP_PKEY_CTX *c = EVP_PKEY_CTX_new_from_name(p->child, ALG, PROPQ);
  EVP_PKEY *k = NULL;
  size_t n;
  int ok;
  memcpy(seed, o->a, 32);
  memcpy(seed + 32, o->b, 32);
  ok = c && EVP_PKEY_keygen_init(c) > 0 && EVP_PKEY_CTX_set_params(c, q) > 0 && EVP_PKEY_generate(c, &k) > 0 &&
       EVP_PKEY_get_octet_string_param(k, OSSL_PKEY_PARAM_PUB_KEY, o->x, SS_EK_BYTES, &n) && n == SS_EK_BYTES &&
       EVP_PKEY_get_octet_string_param(k, OSSL_PKEY_PARAM_PRIV_KEY, o->y, SS_DK_BYTES, &n) && n == SS_DK_BYTES;
  OPENSSL_cleanse(seed, sizeof seed);
  EVP_PKEY_free(k);
  EVP_PKEY_CTX_free(c);
  return ok ? SS_BE_OK : SS_BE_FAIL;
}

int ss_soft_run(struct ss_prov *p, const struct ss_be_op *o) {
  const int priv = o->op == SS_OP_DECAPS || o->op == SS_OP_CHECK_DK;
  EVP_PKEY *k;
  EVP_PKEY_CTX *c;
  size_t cl = SS_CT_BYTES, kl = SS_KEY_BYTES;
  int r = SS_BE_FAIL;
  if (o->op == SS_OP_KEYGEN) return keygen(p, o);
  /* OpenSSL makes FIPS 203's key checks here, so a key it won't load is a bad key */
  k = priv ? load(p, OSSL_PKEY_PARAM_PRIV_KEY, o->a, SS_DK_BYTES, EVP_PKEY_KEYPAIR)
           : load(p, OSSL_PKEY_PARAM_PUB_KEY, o->a, SS_EK_BYTES, EVP_PKEY_PUBLIC_KEY);
  if (!k) return SS_BE_REFUSED; /* or there was no memory: OpenSSL doesn't say, and both fail the handshake */
  if (o->op == SS_OP_CHECK_EK || o->op == SS_OP_CHECK_DK) {
    EVP_PKEY_free(k);
    return SS_BE_OK;
  }
  c = EVP_PKEY_CTX_new_from_pkey(p->child, k, PROPQ);
  if (c && o->op == SS_OP_ENCAPS) {
    OSSL_PARAM q[2] = {OSSL_PARAM_construct_octet_string(OSSL_KEM_PARAM_IKME, (void *)(uintptr_t)o->b, 32),
                       OSSL_PARAM_construct_end()};
    if (EVP_PKEY_encapsulate_init(c, q) > 0 && EVP_PKEY_encapsulate(c, o->x, &cl, o->y, &kl) > 0) r = SS_BE_OK;
  } else if (c && EVP_PKEY_decapsulate_init(c, NULL) > 0 && EVP_PKEY_decapsulate(c, o->x, &kl, o->b, cl) > 0) {
    r = SS_BE_OK;
  }
  EVP_PKEY_CTX_free(c);
  EVP_PKEY_free(k);
  return r;
}
