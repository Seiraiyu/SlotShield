/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss-oqs-interop <rounds>: liboqs and our provider must agree on random keys, both ways round, with no
   TLS between them (design 1829, "Interoperability"). OPENSSL_CONF loads the provider.
     liboqs key -> our encaps -> liboqs decaps       our key -> liboqs encaps -> our decaps
   Every fourth round also flips a bit of the ciphertext: both must then give the same rejection key. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <openssl/core_names.h>
#include <openssl/evp.h>
#include <openssl/params.h>
#include <openssl/provider.h>

#include <oqs/oqs.h>

enum { EK = 1184, DK = 2400, CT = 1088, SS = 32 };

static EVP_PKEY *load(const char *what, uint8_t *b, size_t n, int sel) {
  OSSL_PARAM p[2] = {OSSL_PARAM_construct_octet_string(what, b, n), OSSL_PARAM_construct_end()};
  EVP_PKEY_CTX *x = EVP_PKEY_CTX_new_from_name(NULL, "ML-KEM-768", NULL);
  EVP_PKEY *k = NULL;
  if (!x || EVP_PKEY_fromdata_init(x) <= 0 || EVP_PKEY_fromdata(x, &k, sel, p) <= 0) k = NULL;
  EVP_PKEY_CTX_free(x);
  return k;
}

static int decaps(EVP_PKEY *k, const uint8_t *ct, uint8_t *ss) {
  size_t n = SS;
  EVP_PKEY_CTX *x = EVP_PKEY_CTX_new_from_pkey(NULL, k, NULL);
  int ok = x && EVP_PKEY_decapsulate_init(x, NULL) > 0 && EVP_PKEY_decapsulate(x, ss, &n, ct, CT) > 0 && n == SS;
  EVP_PKEY_CTX_free(x);
  return ok;
}

static int encaps(EVP_PKEY *k, uint8_t *ct, uint8_t *ss) {
  size_t n = SS, c = CT;
  EVP_PKEY_CTX *x = EVP_PKEY_CTX_new_from_pkey(NULL, k, NULL);
  int ok = x && EVP_PKEY_encapsulate_init(x, NULL) > 0 && EVP_PKEY_encapsulate(x, ct, &c, ss, &n) > 0 && n == SS && c == CT;
  EVP_PKEY_CTX_free(x);
  return ok;
}

int main(int argc, char **argv) {
  unsigned long n = argc == 2 ? strtoul(argv[1], NULL, 10) : 0, bad = 0, rejected = 0;
  OQS_KEM *q;
  OQS_init();
  q = OQS_KEM_new(OQS_KEM_alg_ml_kem_768);
  if (!n || !q || q->length_public_key != EK || q->length_secret_key != DK || q->length_ciphertext != CT) return 2;
  for (unsigned long i = 0; i < n; i++) {
    uint8_t ek[EK], dk[DK], ct[CT], a[SS], b[SS];
    EVP_PKEY *k;
    size_t len = 0;
    int ok, flip = i % 4 == 3;
    /* liboqs's key, our encaps */
    ok = OQS_KEM_keypair(q, ek, dk) == OQS_SUCCESS && (k = load(OSSL_PKEY_PARAM_PUB_KEY, ek, EK, EVP_PKEY_PUBLIC_KEY));
    if (ok) {
      if (i == 0 && strcmp(OSSL_PROVIDER_get0_name(EVP_PKEY_get0_provider(k)), "slotshield")) {
        printf("ML-KEM-768 isn't ours: the test would compare liboqs with somebody else\n");
        return 1;
      }
      ok = encaps(k, ct, a) && OQS_KEM_decaps(q, b, ct, dk) == OQS_SUCCESS && !memcmp(a, b, SS);
      EVP_PKEY_free(k);
    }
    bad += !ok;
    /* our key, liboqs's encaps; for a spoilt ciphertext liboqs decapsulates too, with our dk */
    ok = (k = EVP_PKEY_Q_keygen(NULL, NULL, "ML-KEM-768")) &&
         EVP_PKEY_get_octet_string_param(k, OSSL_PKEY_PARAM_PUB_KEY, ek, EK, &len) > 0 && len == EK &&
         EVP_PKEY_get_octet_string_param(k, OSSL_PKEY_PARAM_PRIV_KEY, dk, DK, &len) > 0 && len == DK &&
         OQS_KEM_encaps(q, ct, a, ek) == OQS_SUCCESS;
    if (ok && flip) {
      uint8_t was[SS];
      memcpy(was, a, SS);
      ct[(i * 7919) % CT] ^= (uint8_t)(1u << (i / 4 % 8));
      ok = OQS_KEM_decaps(q, a, ct, dk) == OQS_SUCCESS && memcmp(was, a, SS);
      rejected++;
    }
    ok = ok && decaps(k, ct, b) && !memcmp(a, b, SS);
    EVP_PKEY_free(k);
    bad += !ok;
  }
  printf("OQS_RESULT liboqs=%s rounds=%lu each way, %lu with a spoilt ciphertext, errors=%lu\n", OQS_version(), n, rejected, bad);
  OQS_KEM_free(q);
  return bad != 0;
}
