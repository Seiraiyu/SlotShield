/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss-kemraw: what liboqs's own ML-KEM-768 encapsulation costs, with nothing around it (plan 8.C). It is linked
   with the same liboqs.a as slotshield_swref.so, so beside ss-kemcost's figure for the twin it shows how much
   OpenSSL, our provider and getrandom() add, and whether the library itself is as fast as it should be.
     ss-kemraw [-n N]
   Pin it to one performance core. Last line:
     KEMRAW_RESULT liboqs=<version> path=<x86_64|c> n=<n> ns=<CPU time each> ghz=<clock> cycles=<ns x ghz>
   path is the code that liboqs chose for this CPU: mlkem-native's AVX2 assembly, or its portable C. liboqs
   can't say, so the linker (--wrap, build.sh) puts a counter in front of each of the two functions.
   One public key for all, as in ss-kemcost; the message changes each time. Exit 1 if a key doesn't match. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <oqs/oqs.h>

#include "ss_ghz.h"

#define AVX2_ENC PQCP_MLKEM_NATIVE_MLKEM768_X86_64_enc_derand_oqs
#define C_ENC PQCP_MLKEM_NATIVE_MLKEM768_C_enc_derand_oqs
#define CAT_(a, b) a##b
#define CAT(a, b) CAT_(a, b)
#define COUNTED(f, n)                                                                              \
  int CAT(__real_, f)(uint8_t *, uint8_t *, const uint8_t *, const uint8_t *);                     \
  int CAT(__wrap_, f)(uint8_t *, uint8_t *, const uint8_t *, const uint8_t *);                     \
  static unsigned long n;                                                                          \
  int CAT(__wrap_, f)(uint8_t *c, uint8_t *s, const uint8_t *k, const uint8_t *m) {                \
    n++;                                                                                           \
    return CAT(__real_, f)(c, s, k, m);                                                            \
  }
COUNTED(AVX2_ENC, by_avx2)
COUNTED(C_ENC, by_c)

int main(int argc, char **argv) {
  static uint8_t ek[OQS_KEM_ml_kem_768_length_public_key], dk[OQS_KEM_ml_kem_768_length_secret_key],
      ct[OQS_KEM_ml_kem_768_length_ciphertext], ss[OQS_KEM_ml_kem_768_length_shared_secret], back[sizeof ss], m[32];
  unsigned long n = 100000;
  uint64_t t;
  double g, ns;
  if (argc == 3 && !strcmp(argv[1], "-n")) n = strtoul(argv[2], NULL, 10);
  else if (argc != 1) n = 0;
  if (!n || n > 100000000) {
    fprintf(stderr, "usage: ss-kemraw [-n encapsulations]\n");
    return 2;
  }
  OQS_init();
  if (OQS_KEM_ml_kem_768_keypair(ek, dk) != OQS_SUCCESS) return 1;
  for (unsigned long i = 0; i < n / 100 + 1; i++) /* warm up, as ss-kemcost's first one does and more */
    if (OQS_KEM_ml_kem_768_encaps_derand(ct, ss, ek, m) != OQS_SUCCESS) return 1;
  by_avx2 = by_c = 0;
  g = ghz();
  t = ns_of(CLOCK_THREAD_CPUTIME_ID);
  for (unsigned long i = 0; i < n; i++) {
    memcpy(m, &i, sizeof i);
    if (OQS_KEM_ml_kem_768_encaps_derand(ct, ss, ek, m) != OQS_SUCCESS) return 1;
  }
  ns = (double)(ns_of(CLOCK_THREAD_CPUTIME_ID) - t) / (double)n;
  g = (g + ghz()) / 2;
  /* the last answer opens with the private key, so what was timed was ML-KEM */
  if (OQS_KEM_ml_kem_768_decaps(back, ct, dk) != OQS_SUCCESS || memcmp(back, ss, sizeof ss)) return 1;
  if (by_avx2 != n && by_c != n) {
    fprintf(stderr, "ss-kemraw: %lu by the AVX2 code and %lu by the C code, not all %lu by one of them\n", by_avx2, by_c, n);
    return 1;
  }
  printf("KEMRAW_RESULT liboqs=%s path=%s n=%lu ns=%.0f ghz=%.3f cycles=%.0f\n", OQS_version(),
         by_avx2 == n ? "x86_64" : "c", n, ns, g, ns * g);
  return 0;
}
