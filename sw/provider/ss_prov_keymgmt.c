/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_prov_keymgmt.c: ML-KEM-768 keys. OpenSSL's hybrid code imports the client's half of a key share
   here; everything else serves keygen, decaps and the NIST cases (design 1829, "What the provider
   offers"). Import checks lengths only: the card does FIPS 203's key checks with each job. */
#include <string.h>

#include <openssl/core_names.h>
#include <openssl/crypto.h>
#include <openssl/err.h>
#include <openssl/params.h>
#include <openssl/proverr.h>

#include "ss_prov.h"

#define DK_EK 1152 /* dk = dkPKE || ek || H(ek) || z (FIPS 203, Algorithm 16) */
#define SEED 64    /* d || z */

static void *k_new(void *vp) {
  struct ss_key *k = OPENSSL_zalloc(sizeof *k);
  if (k) k->p = vp;
  return k;
}

static void k_free(void *vk) {
  struct ss_key *k = vk;
  if (!k) return;
  OPENSSL_secure_clear_free(k->dk, SS_DK_BYTES);
  OPENSSL_free(k);
}

static int k_has(const void *vk, int sel) {
  const struct ss_key *k = vk;
  if (!k) return 0;
  if ((sel & OSSL_KEYMGMT_SELECT_PUBLIC_KEY) && !k->pub) return 0;
  if ((sel & OSSL_KEYMGMT_SELECT_PRIVATE_KEY) && !k->dk) return 0;
  return 1;
}

static int k_match(const void *va, const void *vb, int sel) {
  const struct ss_key *a = va, *b = vb;
  if (!(sel & OSSL_KEYMGMT_SELECT_KEYPAIR)) return 1;
  if (!a->pub || !b->pub) return a->pub == b->pub; /* two empty keys match, as in OpenSSL */
  return memcmp(a->ek, b->ek, SS_EK_BYTES) == 0;
}

static int set_dk(struct ss_key *k, const uint8_t *dk) {
  if (!(k->dk = OPENSSL_secure_malloc(SS_DK_BYTES))) return 0;
  memcpy(k->dk, dk, SS_DK_BYTES);
  memcpy(k->ek, dk + DK_EK, SS_EK_BYTES);
  k->pub = 1;
  return 1;
}

static void *k_dup(const void *vk, int sel) {
  const struct ss_key *k = vk;
  struct ss_key *n = k_new(k->p);
  if (!n) return NULL;
  if ((sel & OSSL_KEYMGMT_SELECT_PRIVATE_KEY) && k->dk) {
    if (!set_dk(n, k->dk)) {
      k_free(n);
      return NULL;
    }
  } else if ((sel & OSSL_KEYMGMT_SELECT_PUBLIC_KEY) && k->pub) {
    memcpy(n->ek, k->ek, SS_EK_BYTES);
    n->pub = 1;
  }
  return n;
}

/* name's octets if they are there: 1 with *v set or NULL, 0 if they aren't len bytes */
static int octets(const OSSL_PARAM params[], const char *name, size_t len, const uint8_t **v) {
  const OSSL_PARAM *q = OSSL_PARAM_locate_const(params, name);
  const void *b = NULL;
  size_t n = 0;
  *v = NULL;
  if (!q) return 1;
  if (!OSSL_PARAM_get_octet_string_ptr(q, &b, &n) || n != len) {
    ERR_raise(ERR_LIB_PROV, PROV_R_INVALID_KEY_LENGTH);
    return 0;
  }
  *v = b;
  return 1;
}

static int k_import(void *vk, int sel, const OSSL_PARAM params[]) {
  struct ss_key *k = vk;
  const uint8_t *ek, *dk = NULL;
  if (!k || k->pub || !(sel & OSSL_KEYMGMT_SELECT_KEYPAIR)) return 0;
  if (!octets(params, OSSL_PKEY_PARAM_PUB_KEY, SS_EK_BYTES, &ek)) return 0;
  /* the hybrid code imports a public key with the private selection, so a missing dk is no error */
  if ((sel & OSSL_KEYMGMT_SELECT_PRIVATE_KEY) && !octets(params, OSSL_PKEY_PARAM_PRIV_KEY, SS_DK_BYTES, &dk)) return 0;
  if (!ek && !dk) {
    ERR_raise(ERR_LIB_PROV, PROV_R_MISSING_KEY);
    return 0;
  }
  if (dk) {
    if (ek && memcmp(ek, dk + DK_EK, SS_EK_BYTES) != 0) {
      ERR_raise(ERR_LIB_PROV, PROV_R_INVALID_KEY);
      return 0;
    }
    return set_dk(k, dk);
  }
  memcpy(k->ek, ek, SS_EK_BYTES);
  return k->pub = 1;
}

static const OSSL_PARAM key_types[] = {OSSL_PARAM_octet_string(OSSL_PKEY_PARAM_PUB_KEY, NULL, 0),
                                       OSSL_PARAM_octet_string(OSSL_PKEY_PARAM_PRIV_KEY, NULL, 0), OSSL_PARAM_END};

static const OSSL_PARAM *k_types(int sel) { return sel & OSSL_KEYMGMT_SELECT_KEYPAIR ? key_types : NULL; }

static int k_export(void *vk, int sel, OSSL_CALLBACK *cb, void *arg) {
  struct ss_key *k = vk;
  OSSL_PARAM out[3];
  int n = 0;
  if (!k || !k->pub || !(sel & OSSL_KEYMGMT_SELECT_KEYPAIR)) return 0;
  if (sel & OSSL_KEYMGMT_SELECT_PUBLIC_KEY)
    out[n++] = OSSL_PARAM_construct_octet_string(OSSL_PKEY_PARAM_PUB_KEY, k->ek, SS_EK_BYTES);
  if ((sel & OSSL_KEYMGMT_SELECT_PRIVATE_KEY) && k->dk)
    out[n++] = OSSL_PARAM_construct_octet_string(OSSL_PKEY_PARAM_PRIV_KEY, k->dk, SS_DK_BYTES);
  if (n == 0) return 0;
  out[n] = OSSL_PARAM_construct_end();
  return cb(out, arg);
}

static const OSSL_PARAM *k_gettable(void *vp) {
  static const OSSL_PARAM t[] = {OSSL_PARAM_int(OSSL_PKEY_PARAM_BITS, NULL),
                                 OSSL_PARAM_int(OSSL_PKEY_PARAM_SECURITY_BITS, NULL),
                                 OSSL_PARAM_int(OSSL_PKEY_PARAM_MAX_SIZE, NULL),
                                 OSSL_PARAM_octet_string(OSSL_PKEY_PARAM_PUB_KEY, NULL, 0),
                                 OSSL_PARAM_octet_string(OSSL_PKEY_PARAM_ENCODED_PUBLIC_KEY, NULL, 0),
                                 OSSL_PARAM_octet_string(OSSL_PKEY_PARAM_PRIV_KEY, NULL, 0),
                                 OSSL_PARAM_END};
  (void)vp;
  return t;
}

static int k_get_params(void *vk, OSSL_PARAM params[]) {
  struct ss_key *k = vk;
  OSSL_PARAM *q;
  if ((q = OSSL_PARAM_locate(params, OSSL_PKEY_PARAM_BITS)) && !OSSL_PARAM_set_int(q, 768)) return 0;
  if ((q = OSSL_PARAM_locate(params, OSSL_PKEY_PARAM_SECURITY_BITS)) && !OSSL_PARAM_set_int(q, 192)) return 0;
  if ((q = OSSL_PARAM_locate(params, OSSL_PKEY_PARAM_MAX_SIZE)) && !OSSL_PARAM_set_int(q, SS_CT_BYTES)) return 0;
  if (k->pub && (q = OSSL_PARAM_locate(params, OSSL_PKEY_PARAM_PUB_KEY)) &&
      !OSSL_PARAM_set_octet_string(q, k->ek, SS_EK_BYTES))
    return 0;
  if (k->pub && (q = OSSL_PARAM_locate(params, OSSL_PKEY_PARAM_ENCODED_PUBLIC_KEY)) &&
      !OSSL_PARAM_set_octet_string(q, k->ek, SS_EK_BYTES))
    return 0;
  if (k->dk && (q = OSSL_PARAM_locate(params, OSSL_PKEY_PARAM_PRIV_KEY)) &&
      !OSSL_PARAM_set_octet_string(q, k->dk, SS_DK_BYTES))
    return 0;
  return 1;
}

static const OSSL_PARAM *k_settable(void *vp) {
  static const OSSL_PARAM t[] = {OSSL_PARAM_octet_string(OSSL_PKEY_PARAM_ENCODED_PUBLIC_KEY, NULL, 0), OSSL_PARAM_END};
  (void)vp;
  return t;
}

/* The pure MLKEM768 TLS group puts the client's key share in this way */
static int k_set_params(void *vk, const OSSL_PARAM params[]) {
  struct ss_key *k = vk;
  const uint8_t *ek;
  if (!octets(params, OSSL_PKEY_PARAM_ENCODED_PUBLIC_KEY, SS_EK_BYTES, &ek)) return 0;
  if (!ek) return 1;
  if (k->pub) return 0; /* a key never changes */
  memcpy(k->ek, ek, SS_EK_BYTES);
  return k->pub = 1;
}

static int k_validate(const void *vk, int sel, int type) {
  const struct ss_key *k = vk;
  struct ss_be_op o = {SS_OP_CHECK_EK, k->ek, NULL, NULL, NULL};
  (void)type;
  if (!k_has(k, sel)) return 0;
  if (sel & OSSL_KEYMGMT_SELECT_PRIVATE_KEY) o = (struct ss_be_op){SS_OP_CHECK_DK, k->dk, NULL, NULL, NULL};
  else if (!(sel & OSSL_KEYMGMT_SELECT_PUBLIC_KEY)) return 1;
  return ss_prov_run(k->p, &o) == SS_BE_OK;
}

struct gen {
  struct ss_prov *p;
  int sel, have_seed;
  uint8_t seed[SEED];
};

static int g_set_params(void *vg, const OSSL_PARAM params[]) {
  struct gen *g = vg;
  const uint8_t *s;
  if (!octets(params, OSSL_PKEY_PARAM_ML_KEM_SEED, SEED, &s)) return 0;
  if (s) {
    memcpy(g->seed, s, SEED);
    g->have_seed = 1;
  }
  return 1;
}

static const OSSL_PARAM *g_settable(void *vg, void *vp) {
  static const OSSL_PARAM t[] = {OSSL_PARAM_octet_string(OSSL_PKEY_PARAM_ML_KEM_SEED, NULL, 0), OSSL_PARAM_END};
  (void)vg;
  (void)vp;
  return t;
}

static void g_cleanup(void *vg) { OPENSSL_clear_free(vg, sizeof(struct gen)); }

static void *g_init(void *vp, int sel, const OSSL_PARAM params[]) {
  struct gen *g = OPENSSL_zalloc(sizeof *g);
  if (!g) return NULL;
  g->p = vp;
  g->sel = sel;
  if (!g_set_params(g, params)) {
    g_cleanup(g);
    return NULL;
  }
  return g;
}

static void *g_gen(void *vg, OSSL_CALLBACK *cb, void *arg) {
  struct gen *g = vg;
  struct ss_key *k = k_new(g->p);
  struct ss_be_op o = {SS_OP_KEYGEN, g->seed, g->seed + 32, NULL, NULL};
  int ok = 0;
  (void)cb;
  (void)arg;
  if (!k) return NULL;
  if (!(g->sel & OSSL_KEYMGMT_SELECT_KEYPAIR)) return k; /* "parameters" only: an empty key to fill */
  if ((g->have_seed || ss_prov_random(g->seed, SEED)) && (k->dk = OPENSSL_secure_malloc(SS_DK_BYTES))) {
    o.x = k->ek;
    o.y = k->dk;
    ok = ss_prov_run(g->p, &o) == SS_BE_OK;
  }
  OPENSSL_cleanse(g->seed, SEED);
  g->have_seed = 0;
  if (!ok) {
    ERR_raise_data(ERR_LIB_PROV, PROV_R_FAILED_TO_GENERATE_KEY, "slotshield: ML-KEM-768 keygen");
    k_free(k);
    return NULL;
  }
  k->pub = 1;
  return k;
}

#define F(id, fn) {OSSL_FUNC_KEYMGMT_##id, (void (*)(void))fn}
const OSSL_DISPATCH ss_keymgmt_functions[] = {
    F(NEW, k_new),
    F(FREE, k_free),
    F(HAS, k_has),
    F(MATCH, k_match),
    F(DUP, k_dup),
    F(VALIDATE, k_validate),
    F(IMPORT, k_import),
    F(IMPORT_TYPES, k_types),
    F(EXPORT, k_export),
    F(EXPORT_TYPES, k_types),
    F(GET_PARAMS, k_get_params),
    F(GETTABLE_PARAMS, k_gettable),
    F(SET_PARAMS, k_set_params),
    F(SETTABLE_PARAMS, k_settable),
    F(GEN_INIT, g_init),
    F(GEN_SET_PARAMS, g_set_params),
    F(GEN_SETTABLE_PARAMS, g_settable),
    F(GEN, g_gen),
    F(GEN_CLEANUP, g_cleanup),
    OSSL_DISPATCH_END};
