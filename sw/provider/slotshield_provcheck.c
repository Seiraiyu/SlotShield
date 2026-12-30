/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* slotshield-provcheck [provider]: run from a server's start step, with the server's OPENSSL_CONF and
   the server's libcrypto. It asks OpenSSL for ML-KEM-768 as TLS does and exits 0 only if what comes
   back is that provider's (slotshield) and it is ready. OpenSSL starts without a provider it
   couldn't load, and then uses the CPU; nothing of ours is loaded then to object, so this has to. */
#include <stdio.h>
#include <string.h>

#include <openssl/core_names.h>
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/params.h>
#include <openssl/provider.h>

int main(int argc, char **argv) {
  const char *want = argc > 1 ? argv[1] : "slotshield", *key = "nobody", *op = "nobody";
  int ready = 0, ok;
  OSSL_PARAM q[2] = {OSSL_PARAM_construct_int(OSSL_PROV_PARAM_STATUS, &ready), OSSL_PARAM_construct_end()};
  EVP_KEYMGMT *km = EVP_KEYMGMT_fetch(NULL, "ML-KEM-768", NULL);
  EVP_KEM *kem = EVP_KEM_fetch(NULL, "ML-KEM-768", NULL);
  if (km) key = OSSL_PROVIDER_get0_name(EVP_KEYMGMT_get0_provider(km));
  if (kem) {
    op = OSSL_PROVIDER_get0_name(EVP_KEM_get0_provider(kem));
    if (!OSSL_PROVIDER_get_params(EVP_KEM_get0_provider(kem), q)) ready = 0;
  }
  ok = !strcmp(key, want) && !strcmp(op, want) && ready;
  printf("slotshield-provcheck: %s: ML-KEM-768 keys go to %s, encapsulation to %s, %s: %s\n",
         OpenSSL_version(OPENSSL_VERSION), key, op, ready ? "ready" : "not ready", ok ? "ok" : "FAIL");
  EVP_KEYMGMT_free(km);
  EVP_KEM_free(kem);
  return !ok;
}
