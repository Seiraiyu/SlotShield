/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_prov_kem.c: ML-KEM-768 encapsulate and decapsulate. The server's half of every hybrid handshake
   ends here, in one encaps with m from getrandom() (design 1829). */
#include <string.h>

#include <openssl/core_names.h>
#include <openssl/crypto.h>
#include <openssl/err.h>
#include <openssl/params.h>
#include <openssl/proverr.h>

#include "ss_prov.h"

struct kem {
  struct ss_prov *p;
  struct ss_key *k;
  int have_m;
  uint8_t m[SS_SEED_BYTES]; /* a test's fixed m ("ikme"), good for one encaps */
};

static void *c_new(void *vp) {
  struct kem *c = OPENSSL_zalloc(sizeof *c);
  if (c) c->p = vp;
  return c;
}

static void c_free(void *vc) { OPENSSL_clear_free(vc, sizeof(struct kem)); }

static int c_set_params(void *vc, const OSSL_PARAM params[]) {
  struct kem *c = vc;
  const OSSL_PARAM *q = params ? OSSL_PARAM_locate_const(params, OSSL_KEM_PARAM_IKME) : NULL;
  void *b = c->m;
  size_t n = 0;
  if (!q) return 1;
  c->have_m = OSSL_PARAM_get_octet_string(q, &b, sizeof c->m, &n) && n == sizeof c->m;
  if (!c->have_m) ERR_raise(ERR_LIB_PROV, PROV_R_INVALID_SEED_LENGTH);
  return c->have_m;
}

static const OSSL_PARAM *c_settable(void *vc, void *vp) {
  static const OSSL_PARAM t[] = {OSSL_PARAM_octet_string(OSSL_KEM_PARAM_IKME, NULL, 0), OSSL_PARAM_END};
  (void)vc;
  (void)vp;
  return t;
}

static int c_init(struct kem *c, struct ss_key *k, int need_dk) {
  if (!k || !k->pub || (need_dk && !k->dk)) {
    ERR_raise(ERR_LIB_PROV, PROV_R_MISSING_KEY);
    return 0;
  }
  c->k = k;
  c->have_m = 0;
  return 1;
}

static int enc_init(void *vc, void *vk, const OSSL_PARAM params[]) {
  return c_init(vc, vk, 0) && c_set_params(vc, params);
}

static int dec_init(void *vc, void *vk, const OSSL_PARAM params[]) {
  (void)params;
  return c_init(vc, vk, 1);
}

/* OpenSSL's error queue. libssl answers any failure here with illegal_parameter; our counters and log
   tell a bad key from a card that couldn't. */
static int result(int r, const char *what) {
  if (r == SS_BE_OK) return 1;
  if (r == SS_BE_REFUSED) ERR_raise_data(ERR_LIB_PROV, PROV_R_INVALID_KEY, "slotshield: %s: the key was refused", what);
  else ERR_raise_data(ERR_LIB_PROV, ERR_R_OPERATION_FAIL, "slotshield: %s: the card couldn't do it", what);
  return 0;
}

static int encaps(void *vc, unsigned char *ct, size_t *ctlen, unsigned char *ss, size_t *sslen) {
  struct kem *c = vc;
  struct ss_be_op o = {SS_OP_ENCAPS, NULL, c->m, ct, ss};
  int r;
  if (!c->k) return 0;
  if (!ct) { /* a size query */
    if (!ctlen && !sslen) return 0;
    if (ctlen) *ctlen = SS_CT_BYTES;
    if (sslen) *sslen = SS_KEY_BYTES;
    return 1;
  }
  if (!ss || (ctlen && *ctlen < SS_CT_BYTES) || (sslen && *sslen < SS_KEY_BYTES)) {
    ERR_raise(ERR_LIB_PROV, PROV_R_OUTPUT_BUFFER_TOO_SMALL);
    return 0;
  }
  if (!c->have_m && !ss_prov_random(c->m, sizeof c->m)) {
    ERR_raise_data(ERR_LIB_PROV, ERR_R_OPERATION_FAIL, "slotshield: getrandom");
    return 0;
  }
  o.a = c->k->ek;
  r = ss_prov_run(c->p, &o);
  OPENSSL_cleanse(c->m, sizeof c->m);
  c->have_m = 0;
  if (r != SS_BE_OK) OPENSSL_cleanse(ss, SS_KEY_BYTES);
  if (ctlen) *ctlen = SS_CT_BYTES;
  if (sslen) *sslen = SS_KEY_BYTES;
  return result(r, "encaps");
}

static int decaps(void *vc, unsigned char *ss, size_t *sslen, const unsigned char *ct, size_t ctlen) {
  struct kem *c = vc;
  struct ss_be_op o = {SS_OP_DECAPS, NULL, ct, ss, NULL};
  int r;
  if (!c->k) return 0;
  if (!ss) {
    if (!sslen) return 0;
    *sslen = SS_KEY_BYTES;
    return 1;
  }
  if (sslen && *sslen < SS_KEY_BYTES) {
    ERR_raise(ERR_LIB_PROV, PROV_R_OUTPUT_BUFFER_TOO_SMALL);
    return 0;
  }
  if (ctlen != SS_CT_BYTES) {
    ERR_raise(ERR_LIB_PROV, PROV_R_WRONG_CIPHERTEXT_SIZE);
    return 0;
  }
  o.a = c->k->dk;
  r = ss_prov_run(c->p, &o);
  if (r != SS_BE_OK) OPENSSL_cleanse(ss, SS_KEY_BYTES);
  if (sslen) *sslen = SS_KEY_BYTES;
  return result(r, "decaps");
}

#define F(id, fn) {OSSL_FUNC_KEM_##id, (void (*)(void))fn}
const OSSL_DISPATCH ss_kem_functions[] = {
    F(NEWCTX, c_new),
    F(FREECTX, c_free),
    F(ENCAPSULATE_INIT, enc_init),
    F(ENCAPSULATE, encaps),
    F(DECAPSULATE_INIT, dec_init),
    F(DECAPSULATE, decaps),
    F(SET_CTX_PARAMS, c_set_params),
    F(SETTABLE_CTX_PARAMS, c_settable),
    OSSL_DISPATCH_END};
