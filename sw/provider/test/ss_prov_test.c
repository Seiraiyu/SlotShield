/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss-prov-test <mode> <module.so> <provider name> <vectors dir> <scratch dir>: the provider, driven
   through OpenSSL's own EVP calls as libssl would (design 1829, "Testing approach"; plan 8.A).
     kat      every NIST ML-KEM-768 case, random chains against the golden model, the key checks, and
              X25519MLKEM768 with stock OpenSSL at the other end
     fault    each row of the design's failure table, under both policies (fake card only)
     secrets  seeds and keys searched for in freed memory, logs and the counters (fake card only)
     nocard   the real module where there is no card: it must refuse, not vanish
     procs    threads, a fork after the parent has used the card, and outages seen by several threads (fake card only)
   Prints CHECK FAILED lines and PROV_RESULT mode=<mode> provider=<name> checks=<n> errors=<n>. */
#include <errno.h>
#include <fcntl.h>
#include <malloc.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/random.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <openssl/conf.h>
#include <openssl/core_names.h>
#include <openssl/err.h>
#include <openssl/evp.h>
#include <openssl/params.h>
#include <openssl/provider.h>

#include "slotshield.h"
#include "ss_mlkem.h"
#include "ss_prov_open_fake.h"
#include "ss_prov_stats.h"
#include "ss_vectors.h"

#define ALG "ML-KEM-768"
#define HYBRID "X25519MLKEM768"
#define HYBRID_PUB (SS_EK_BYTES + 32)
#define HYBRID_CT (SS_CT_BYTES + 32)

static const char *so, *name, *vectors, *dir;
static struct ss_fake_ctl *ctl;
static const struct ss_prov_stats *st;
static _Atomic unsigned long checks, errors;

static void check(int ok, const char *what, unsigned long id) {
  checks++;
  if (ok) return;
  if (errors++ < 20) {
    printf("CHECK FAILED %s (case %lu)\n", what, id);
    ERR_print_errors_fp(stdout);
  }
  ERR_clear_error();
}
#define T(ok, what) check((ok), (what), 0)

/* ss 1's golden model keeps scratch in statics, so the test's threads take turns with it */
static pthread_mutex_t golden = PTHREAD_MUTEX_INITIALIZER;
#define GOLDEN(call)               \
  do {                             \
    pthread_mutex_lock(&golden);   \
    call;                          \
    pthread_mutex_unlock(&golden); \
  } while (0)

static uint64_t now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000u + (uint64_t)t.tv_nsec / 1000000u;
}

static void nap_ms(unsigned ms) {
  struct timespec t = {ms / 1000, (long)(ms % 1000) * 1000000};
  nanosleep(&t, NULL);
}

/* ---- freed memory and random numbers, watched in secrets mode only ---- */
extern void __libc_free(void *);
enum { SECRETS = 4096, WIN = 16 };
static uint8_t secret[SECRETS][WIN]; /* the first 16 bytes of each */
static _Atomic unsigned nsecret;
static _Atomic int watch;
static _Atomic unsigned long leaks, draws, bad_flags;
static uint8_t last_draw[64];

static void remember(const uint8_t *s, size_t n) {
  for (size_t at = 0; at + WIN <= n; at += 32) {
    unsigned i = nsecret++;
    if (i >= SECRETS) abort();
    memcpy(secret[i], s + at, WIN);
  }
}

static int holds_secret(const uint8_t *b, size_t n) {
  unsigned k = nsecret;
  for (size_t i = 0; i + WIN <= n; i++)
    for (unsigned j = 0; j < k; j++)
      if (b[i] == secret[j][0] && memcmp(b + i, secret[j], WIN) == 0) return 1;
  return 0;
}

#if !defined(__SANITIZE_ADDRESS__)
void free(void *p) {
  int e = errno;
  if (p && watch && !(ctl && ctl->inside) && holds_secret(p, malloc_usable_size(p))) leaks++;
  errno = e;
  __libc_free(p);
}
#endif

ssize_t getrandom(void *b, size_t n, unsigned flags) {
  ssize_t r = syscall(SYS_getrandom, b, n, flags);
  if (watch && r > 0 && (n == 32 || n == 64)) {
    draws++;
    if (flags) bad_flags++;
    remember(b, (size_t)r);
    memcpy(last_draw, b, (size_t)r);
  }
  return r;
}

/* ---- library contexts ---- */

/* A library context set up as an operator would, from a configuration file; NULL if it won't load */
static OSSL_LIB_CTX *open_ctx(const char *settings) {
  static _Atomic int serial;
  char path[4096];
  OSSL_LIB_CTX *c = OSSL_LIB_CTX_new();
  FILE *f;
  snprintf(path, sizeof path, "%s/%d-%d.cnf", dir, (int)getpid(), serial++);
  if (!c || !(f = fopen(path, "w"))) abort();
  fprintf(f,
          "config_diagnostics = 1\nopenssl_conf = init\n[init]\nproviders = provs\nalg_section = algs\n"
          "[provs]\ndefault = def\n%s = ss\n[def]\nactivate = 1\n[ss]\nmodule = %s\nactivate = 1\n"
          "stats = %s/stats\n%s\n[algs]\ndefault_properties = ?provider=%s\n",
          name, so, dir, settings, name);
  fclose(f);
  if (OSSL_LIB_CTX_load_config(c, path) > 0) return c;
  ERR_clear_error();
  OSSL_LIB_CTX_free(c);
  return NULL;
}

static uint64_t stat_of(enum ss_stat i) { return st ? atomic_load(&st->n[i]) : 0; }

static EVP_PKEY *load_key(OSSL_LIB_CTX *c, const char *what, const uint8_t *b, size_t n, int sel) {
  OSSL_PARAM p[2] = {OSSL_PARAM_construct_octet_string(what, (void *)(uintptr_t)b, n), OSSL_PARAM_construct_end()};
  EVP_PKEY_CTX *x = EVP_PKEY_CTX_new_from_name(c, ALG, NULL);
  EVP_PKEY *k = NULL;
  if (!x || EVP_PKEY_fromdata_init(x) <= 0 || EVP_PKEY_fromdata(x, &k, sel, p) <= 0) k = NULL;
  EVP_PKEY_CTX_free(x);
  return k;
}
static EVP_PKEY *load_ek(OSSL_LIB_CTX *c, const uint8_t *ek) {
  return load_key(c, OSSL_PKEY_PARAM_PUB_KEY, ek, SS_EK_BYTES, EVP_PKEY_PUBLIC_KEY);
}
static EVP_PKEY *load_dk(OSSL_LIB_CTX *c, const uint8_t *dk) {
  return load_key(c, OSSL_PKEY_PARAM_PRIV_KEY, dk, SS_DK_BYTES, EVP_PKEY_KEYPAIR);
}

/* seed NULL: the provider draws d and z itself */
static EVP_PKEY *keygen(OSSL_LIB_CTX *c, const uint8_t *seed) {
  OSSL_PARAM p[2] = {OSSL_PARAM_construct_octet_string(OSSL_PKEY_PARAM_ML_KEM_SEED, (void *)(uintptr_t)seed, 64),
                     OSSL_PARAM_construct_end()};
  EVP_PKEY_CTX *x = EVP_PKEY_CTX_new_from_name(c, ALG, NULL);
  EVP_PKEY *k = NULL;
  if (!x || EVP_PKEY_keygen_init(x) <= 0 || (seed && EVP_PKEY_CTX_set_params(x, p) <= 0) || EVP_PKEY_generate(x, &k) <= 0)
    k = NULL;
  EVP_PKEY_CTX_free(x);
  return k;
}

static int key_is(EVP_PKEY *k, const uint8_t *ek, const uint8_t *dk) {
  static _Thread_local uint8_t b[SS_DK_BYTES];
  size_t n;
  int ok = EVP_PKEY_get_octet_string_param(k, OSSL_PKEY_PARAM_PUB_KEY, b, sizeof b, &n) && n == SS_EK_BYTES &&
           memcmp(b, ek, n) == 0 && EVP_PKEY_get_octet_string_param(k, OSSL_PKEY_PARAM_PRIV_KEY, b, sizeof b, &n) &&
           n == SS_DK_BYTES && memcmp(b, dk, n) == 0;
  OPENSSL_cleanse(b, sizeof b);
  return ok;
}

static int encaps(OSSL_LIB_CTX *c, EVP_PKEY *k, const uint8_t *m, uint8_t *ct, uint8_t *ss) {
  OSSL_PARAM p[2] = {OSSL_PARAM_construct_octet_string(OSSL_KEM_PARAM_IKME, (void *)(uintptr_t)m, 32),
                     OSSL_PARAM_construct_end()};
  size_t cl = SS_CT_BYTES, sl = SS_KEY_BYTES;
  EVP_PKEY_CTX *x = EVP_PKEY_CTX_new_from_pkey(c, k, NULL);
  int ok = x && EVP_PKEY_encapsulate_init(x, m ? p : NULL) > 0 && EVP_PKEY_encapsulate(x, ct, &cl, ss, &sl) > 0 &&
           cl == SS_CT_BYTES && sl == SS_KEY_BYTES;
  EVP_PKEY_CTX_free(x);
  return ok;
}

static int decaps(OSSL_LIB_CTX *c, EVP_PKEY *k, const uint8_t *ct, uint8_t *ss) {
  size_t sl = SS_KEY_BYTES;
  EVP_PKEY_CTX *x = EVP_PKEY_CTX_new_from_pkey(c, k, NULL);
  int ok = x && EVP_PKEY_decapsulate_init(x, NULL) > 0 && EVP_PKEY_decapsulate(x, ss, &sl, ct, SS_CT_BYTES) > 0 &&
           sl == SS_KEY_BYTES;
  EVP_PKEY_CTX_free(x);
  return ok;
}

/* 1 valid, 0 not, -1 the key didn't load */
static int key_check(OSSL_LIB_CTX *c, EVP_PKEY *k, int priv) {
  EVP_PKEY_CTX *x = k ? EVP_PKEY_CTX_new_from_pkey(c, k, NULL) : NULL;
  int r = !x ? -1 : (priv ? EVP_PKEY_private_check(x) : EVP_PKEY_public_check(x)) > 0;
  EVP_PKEY_CTX_free(x);
  ERR_clear_error();
  return r;
}

/* splitmix64: the test's own inputs, the same on every run */
static _Thread_local uint64_t rng = 1;
static void fill(uint8_t *b, size_t n) {
  for (size_t i = 0; i < n; i++) {
    uint64_t z = (rng += 0x9E3779B97F4A7C15ull);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
    b[i] = (uint8_t)(z >> 56);
  }
}

/* keygen, encaps, decaps and a tampered decaps, each against the golden model */
static void chain(OSSL_LIB_CTX *c, unsigned long id) {
  uint8_t seed[64], m[32], ek[SS_EK_BYTES], dk[SS_DK_BYTES], ct[SS_CT_BYTES], ss[32], gct[SS_CT_BYTES], gss[32];
  EVP_PKEY *k;
  fill(seed, sizeof seed);
  fill(m, sizeof m);
  GOLDEN(ss_mlkem768_keygen_internal(ek, dk, seed, seed + 32));
  k = keygen(c, seed);
  check(k && key_is(k, ek, dk), "keygen equals the golden model", id);
  if (!k) return;
  GOLDEN(ss_mlkem768_encaps_internal(gss, gct, ek, m));
  check(encaps(c, k, m, ct, ss) && !memcmp(ct, gct, sizeof ct) && !memcmp(ss, gss, 32), "encaps equals the golden model", id);
  check(encaps(c, k, NULL, ct, ss) && memcmp(ct, gct, sizeof ct), "encaps with its own m differs", id);
  check(decaps(c, k, ct, gss) && !memcmp(ss, gss, 32), "decaps gives the same secret", id);
  ct[id % SS_CT_BYTES] ^= (uint8_t)(1u << (id % 8));
  GOLDEN(ss_mlkem768_decaps_internal(gss, dk, ct));
  check(decaps(c, k, ct, ss) && !memcmp(ss, gss, 32), "a tampered ciphertext gives the implicit-rejection key", id);
  EVP_PKEY_free(k);
}

/* ---- kat ---- */
static int few; /* one case of each */
static void nist(OSSL_LIB_CTX *c) {
  uint8_t ct[SS_CT_BYTES], ss[32];
  struct ss_vecs v;
  unsigned total = 0;
  T(ss_vecs_load(&v, vectors, "mlkem768_keygen.hex", 1) == 0, "keygen vectors load");
  for (unsigned i = 0; i < (few ? 1 : v.count); i++) {
    const uint8_t *r = ss_vec(&v, i);
    EVP_PKEY *k = keygen(c, r + 8);
    check(k && key_is(k, r + 72, r + 72 + SS_EK_BYTES), "NIST keygen", ss_le32(r));
    if (k && i == 0) {
      T(!strcmp(OSSL_PROVIDER_get0_name(EVP_PKEY_get0_provider(k)), name), "the key is in our provider");
      T(EVP_PKEY_get_bits(k) == 768 && EVP_PKEY_get_security_bits(k) == 192 && EVP_PKEY_get_size(k) == SS_CT_BYTES,
        "bits, security bits and size as in OpenSSL's ML-KEM-768");
    }
    EVP_PKEY_free(k);
  }
  total += few ? 1 : v.count;
  ss_vecs_free(&v);
  T(ss_vecs_load(&v, vectors, "mlkem768_encaps.hex", 2) == 0, "encaps vectors load");
  for (unsigned i = 0; i < (few ? 1 : v.count); i++) {
    const uint8_t *r = ss_vec(&v, i), *m = r + 8 + SS_EK_BYTES;
    EVP_PKEY *k = load_ek(c, r + 8);
    check(k && encaps(c, k, m, ct, ss) && !memcmp(ct, m + 32, sizeof ct) && !memcmp(ss, m + 32 + SS_CT_BYTES, 32),
          "NIST encaps", ss_le32(r));
    EVP_PKEY_free(k);
  }
  total += few ? 1 : v.count;
  ss_vecs_free(&v);
  T(ss_vecs_load(&v, vectors, "mlkem768_decaps.hex", 3) == 0, "decaps vectors load");
  for (unsigned i = 0; i < (few ? 1 : v.count); i++) {
    const uint8_t *r = ss_vec(&v, i), *x = r + 72 + SS_DK_BYTES;
    EVP_PKEY *k = load_dk(c, r + 72);
    check(k && decaps(c, k, x, ss) && !memcmp(ss, x + SS_CT_BYTES, 32), "NIST decaps", ss_le32(r));
    EVP_PKEY_free(k);
  }
  total += few ? 1 : v.count;
  ss_vecs_free(&v);
  T(ss_vecs_load(&v, vectors, "mlkem768_ekcheck.hex", 4) == 0, "ek check vectors load");
  for (unsigned i = 0; i < (few ? 1 : v.count); i++) {
    const uint8_t *r = ss_vec(&v, i);
    EVP_PKEY *k = load_ek(c, r + 8);
    check(key_check(c, k, 0) == r[7], "NIST encapsulation key check", ss_le32(r));
    check(encaps(c, k, NULL, ct, ss) == r[7], "and encaps refuses the same keys", ss_le32(r));
    ERR_clear_error();
    EVP_PKEY_free(k);
  }
  total += few ? 1 : v.count;
  ss_vecs_free(&v);
  T(ss_vecs_load(&v, vectors, "mlkem768_dkcheck.hex", 5) == 0, "dk check vectors load");
  for (unsigned i = 0; i < (few ? 1 : v.count); i++) {
    const uint8_t *r = ss_vec(&v, i);
    EVP_PKEY *k = load_dk(c, r + 8);
    check(key_check(c, k, 1) == r[7], "NIST decapsulation key check", ss_le32(r));
    EVP_PKEY_free(k);
  }
  total += few ? 1 : v.count;
  ss_vecs_free(&v);
  printf("NIST cases: %u\n", total);
  T(total == (few ? 5 : 167), "all 167 NIST ML-KEM-768 cases ran, or one of each");
}

/* One X25519MLKEM768 exchange. The client makes the key; the server gets it the way libssl does:
   an empty key for the group, then the client's key share. */
static int hybrid(OSSL_LIB_CTX *client, OSSL_LIB_CTX *server) {
  uint8_t ct[HYBRID_CT], a[64], b[64], *pub = NULL;
  size_t cl = sizeof ct, al = sizeof a, bl = sizeof b;
  EVP_PKEY *mine = EVP_PKEY_Q_keygen(client, NULL, HYBRID), *peer = NULL;
  EVP_PKEY_CTX *g = EVP_PKEY_CTX_new_from_name(server, HYBRID, NULL), *e = NULL, *d = NULL;
  int ok = mine && g && EVP_PKEY_get1_encoded_public_key(mine, &pub) == HYBRID_PUB && EVP_PKEY_paramgen_init(g) > 0 &&
           EVP_PKEY_paramgen(g, &peer) > 0 && EVP_PKEY_set1_encoded_public_key(peer, pub, HYBRID_PUB) > 0 &&
           (e = EVP_PKEY_CTX_new_from_pkey(server, peer, NULL)) && EVP_PKEY_encapsulate_init(e, NULL) > 0 &&
           EVP_PKEY_encapsulate(e, ct, &cl, a, &al) > 0 && (d = EVP_PKEY_CTX_new_from_pkey(client, mine, NULL)) &&
           EVP_PKEY_decapsulate_init(d, NULL) > 0 && EVP_PKEY_decapsulate(d, b, &bl, ct, cl) > 0 && al == 64 && bl == 64 &&
           !memcmp(a, b, 64);
  EVP_PKEY_CTX_free(g);
  EVP_PKEY_CTX_free(e);
  EVP_PKEY_CTX_free(d);
  EVP_PKEY_free(mine);
  EVP_PKEY_free(peer);
  OPENSSL_free(pub);
  return ok;
}

/* EVP calls that the handshake doesn't make but a program might. They run on stock OpenSSL first, so
   what they expect is what OpenSSL's own ML-KEM-768 does. */
static void api(OSSL_LIB_CTX *c, const char *who) {
  EVP_PKEY *a = keygen(c, NULL), *b = keygen(c, NULL), *d = a ? EVP_PKEY_dup(a) : NULL, *e1 = NULL, *e2 = NULL, *pub = NULL;
  EVP_PKEY_CTX *x = EVP_PKEY_CTX_new_from_name(c, ALG, NULL), *y;
  OSSL_PARAM *p = NULL;
  const OSSL_PARAM *q;
  uint8_t ek[SS_EK_BYTES], ct[SS_CT_BYTES], s1[32], s2[32];
  size_t n = 0, cl = 0, sl = 0;
  printf("api calls on %s\n", who);
  if (!a || !b || !d || !x) abort();
  T(EVP_PKEY_eq(a, d) == 1 && EVP_PKEY_eq(a, b) == 0, "a copy matches, another key doesn't");
  T(encaps(c, a, NULL, ct, s1) && decaps(c, d, ct, s2) && !memcmp(s1, s2, 32), "and the copy has the private key");
  T(EVP_PKEY_paramgen_init(x) > 0 && EVP_PKEY_paramgen(x, &e1) > 0 && EVP_PKEY_paramgen(x, &e2) > 0, "empty keys");
  T(EVP_PKEY_eq(e1, e2) == 1 && EVP_PKEY_eq(e1, a) == 0 && EVP_PKEY_eq(a, e1) == 0, "two empty keys match, an empty and a full one don't");
  T(EVP_PKEY_get_octet_string_param(a, OSSL_PKEY_PARAM_PUB_KEY, ek, sizeof ek, &n) && n == sizeof ek, "the public key reads out");
  T(EVP_PKEY_todata(a, EVP_PKEY_PUBLIC_KEY, &p) > 0 && (q = OSSL_PARAM_locate_const(p, OSSL_PKEY_PARAM_PUB_KEY)) &&
        q->data_size == sizeof ek && !memcmp(q->data, ek, sizeof ek) && !OSSL_PARAM_locate_const(p, OSSL_PKEY_PARAM_PRIV_KEY),
    "EVP_PKEY_todata: the public key alone");
  OSSL_PARAM_free(p);
  p = NULL;
  T(EVP_PKEY_todata(a, EVP_PKEY_KEYPAIR, &p) > 0 && (q = OSSL_PARAM_locate_const(p, OSSL_PKEY_PARAM_PRIV_KEY)) && q->data_size == SS_DK_BYTES,
    "and with the private key");
  OSSL_PARAM_free(p);
  pub = load_ek(c, ek);
  T(pub && EVP_PKEY_eq(pub, a) == 1, "a public key matches its key pair");
  y = EVP_PKEY_CTX_new_from_pkey(c, a, NULL);
  T(y && EVP_PKEY_encapsulate_init(y, NULL) > 0 && EVP_PKEY_encapsulate(y, NULL, &cl, NULL, &sl) > 0 && cl == SS_CT_BYTES && sl == 32,
    "encapsulate says its sizes");
  sl = 0;
  T(EVP_PKEY_decapsulate_init(y, NULL) > 0 && EVP_PKEY_decapsulate(y, NULL, &sl, ct, sizeof ct) > 0 && sl == 32, "decapsulate says its size");
  ERR_clear_error();
  EVP_PKEY_CTX_free(x);
  EVP_PKEY_CTX_free(y);
  EVP_PKEY_free(a);
  EVP_PKEY_free(b);
  EVP_PKEY_free(d);
  EVP_PKEY_free(e1);
  EVP_PKEY_free(e2);
  EVP_PKEY_free(pub);
}

/* The first NIST case of each operation: the PR's quick look (ci/host/tls-smoke.sh) */
static void smoke(void) {
  OSSL_LIB_CTX *c = open_ctx("");
  T(c != NULL, "the provider loads from a configuration file");
  if (!c) return;
  few = 1;
  nist(c);
  chain(c, 1);
  OSSL_LIB_CTX_free(c);
}

static void kat(void) {
  OSSL_LIB_CTX *c = open_ctx(""), *stock = OSSL_LIB_CTX_new();
  uint8_t short_key[SS_EK_BYTES - 1] = {0};
  uint64_t e, k, d;
  T(c != NULL, "the provider loads from a configuration file");
  if (!c) return;
  nist(c);
  for (unsigned long i = 0; i < 1000; i++) chain(c, i);
  api(stock, "stock OpenSSL");
  api(c, name);
  T(!load_key(c, OSSL_PKEY_PARAM_PUB_KEY, short_key, sizeof short_key, EVP_PKEY_PUBLIC_KEY), "a short key is refused");
  ERR_clear_error();
  /* OpenSSL's hybrid must do its ML-KEM half here, and X25519 itself */
  e = stat_of(SS_N_ENCAPS), k = stat_of(SS_N_KEYGEN), d = stat_of(SS_N_DECAPS);
  for (int i = 0; i < 20; i++) T(hybrid(stock, c), "server role: X25519MLKEM768 with stock OpenSSL");
  T(stat_of(SS_N_ENCAPS) == e + 20 && stat_of(SS_N_KEYGEN) == k && stat_of(SS_N_DECAPS) == d,
    "20 server exchanges are exactly 20 encaps of ours");
  for (int i = 0; i < 20; i++) T(hybrid(c, stock), "client role: X25519MLKEM768 with stock OpenSSL");
  T(stat_of(SS_N_ENCAPS) == e + 20 && stat_of(SS_N_KEYGEN) == k + 20 && stat_of(SS_N_DECAPS) == d + 20,
    "20 client exchanges are exactly 20 keygens and 20 decaps of ours");
  T(stat_of(SS_N_FALLBACK) == 0 && stat_of(SS_N_FAILED) == 0 && stat_of(SS_N_RETRY) == 0, "nothing fell back, failed or retried");
  OSSL_LIB_CTX_free(c);
  OSSL_LIB_CTX_free(stock);
}

/* ---- fault ---- */
struct snap {
  uint64_t n[SS_N_COUNT];
  int opens;
};
static struct snap snap(void) {
  struct snap s;
  for (int i = 0; i < SS_N_COUNT; i++) s.n[i] = stat_of(i);
  s.opens = ctl->opens;
  return s;
}
static int rose(const struct snap *s, enum ss_stat i) { return (int)(stat_of(i) - s->n[i]); }

static uint8_t f_ek[SS_EK_BYTES], f_dk[SS_DK_BYTES];
/* One encaps with a fixed m: 1 and equal to the golden model, or 0 (failed), or -1 (wrong answer) */
static int one(OSSL_LIB_CTX *c, EVP_PKEY *k) {
  uint8_t m[32], ct[SS_CT_BYTES], ss[32], gct[SS_CT_BYTES], gss[32];
  fill(m, sizeof m);
  if (!encaps(c, k, m, ct, ss)) {
    ERR_clear_error();
    return 0;
  }
  GOLDEN(ss_mlkem768_encaps_internal(gss, gct, f_ek, m));
  return !memcmp(ct, gct, sizeof ct) && !memcmp(ss, gss, 32) ? 1 : -1;
}

/* Is k ours, and does our provider say it is ready? */
static int ready(EVP_PKEY *k) {
  int r = -1;
  OSSL_PARAM q[2] = {OSSL_PARAM_construct_int(OSSL_PROV_PARAM_STATUS, &r), OSSL_PARAM_construct_end()};
  const OSSL_PROVIDER *p = k ? EVP_PKEY_get0_provider(k) : NULL;
  return p && !strcmp(OSSL_PROVIDER_get0_name(p), name) && OSSL_PROVIDER_get_params(p, q) ? r : -1;
}

/* OpenSSL carries on without a provider that doesn't load, so ours must load and then refuse */
static void fault_start(int soft, const char *policy) {
  for (unsigned long i = 0; i < 3; i++) { /* no device node; a loopback image; a wrong known answer */
    struct snap s = snap();
    OSSL_LIB_CTX *c;
    EVP_PKEY *k;
    if (i == 0) ctl->open_err = ENOENT;
    if (i == 1) ctl->loopback = 1;
    if (i == 2) ctl->corrupt_n = 1;
    c = open_ctx(policy);
    k = c ? load_ek(c, f_ek) : NULL;
    check(ready(k) == soft, "a bad card at start: ours still, ready only under software", i);
    check(one(c, k) == soft && rose(&s, SS_N_FALLBACK) == soft && rose(&s, SS_N_FAILED) == !soft &&
              rose(&s, SS_N_DOWN) == 1 && rose(&s, SS_N_ENCAPS) == 0,
          "and the policy, counted", i);
    ctl->open_err = ctl->loopback = 0;
    ctl->corrupt_n = 1; /* a card turns up, but its known answer is wrong */
    nap_ms(1100);
    s = snap();
    check(one(c, k) == soft && rose(&s, SS_N_SELFTEST) == 1 && rose(&s, SS_N_ENCAPS) == 0 && ctl->corrupt_n == 0,
          "a card that turns up later gets no job before its known answer is right", i);
    nap_ms(1100);
    s = snap();
    check(one(c, k) == 1 && rose(&s, SS_N_SELFTEST) == 1 && rose(&s, SS_N_ENCAPS) == 1 && ready(k) == 1, "and then it is used", i);
    EVP_PKEY_free(k);
    OSSL_LIB_CTX_free(c);
  }
}

static void fault_run(int soft, const char *policy) {
  OSSL_LIB_CTX *c = open_ctx(policy);
  EVP_PKEY *k = c ? load_ek(c, f_ek) : NULL, *bad;
  uint8_t bad_ek[SS_EK_BYTES], ct[SS_CT_BYTES], ss[32];
  struct snap s;
  uint64_t t0, dt;
  T(k && one(c, k) == 1, "a good card works");
  if (!k) return;

/* What a call that the card can't do must give: the policy, once */
#define POLICY(what)                                                                                          \
  do {                                                                                                        \
    T(one(c, k) == soft, what);                                                                               \
    T(rose(&s, SS_N_FALLBACK) == soft && rose(&s, SS_N_FAILED) == !soft && rose(&s, SS_N_ENCAPS) == 0, what); \
  } while (0)

  for (int i = 0; i < 2; i++) { /* the card was reset, or an engine failed */
    int e = i ? ETIMEDOUT : EIO;
    s = snap();
    ctl->op_err = e;
    ctl->op_err_n = 1;
    T(one(c, k) == 1 && rose(&s, SS_N_RETRY) == 1 && rose(&s, SS_N_ENCAPS) == 1 && ctl->opens == s.opens,
      "one failed job: retried once, same m, same context");
    s = snap();
    ctl->op_err_n = 2;
    POLICY("two failed jobs: the policy");
    T(ctl->op_err_n == 0 && rose(&s, SS_N_RETRY) == 1 && rose(&s, SS_N_DOWN) == 0, "one retry only, and not down");
  }
  s = snap(); /* a failed job has no answer. The card fake once spoiled it all the same, 4 GiB further on (host run 34501) */
  ctl->op_err = EIO;
  ctl->op_err_n = ctl->corrupt_n = 1;
  T(one(c, k) == -1 && ctl->corrupt_n == 0 && rose(&s, SS_N_RETRY) == 1, "a failed job has no answer to spoil: the wrong bit is in the next one");
  s = snap();
  ctl->garble_n = 1;
  T(one(c, k) == 1 && rose(&s, SS_N_RETRY) == 1 && ctl->opens == s.opens + 1 && rose(&s, SS_N_SELFTEST) == 1 &&
        rose(&s, SS_N_DOWN) == 0,
    "an invalid answer: a new context, checked again, and one retry");
  s = snap();
  ctl->garble_n = 2; /* the known-answer check fails too */
  POLICY("invalid answers from the new context as well: the policy");
  T(rose(&s, SS_N_DOWN) == 1, "and down");
  nap_ms(1100);

  s = snap();
  T(one(c, k) == 1 && rose(&s, SS_N_ENCAPS) == 1 && ctl->opens == s.opens + 1, "a second later the card is tried again, and back");
  s = snap();
  ctl->mode = SS_FAKE_BUSY;
  t0 = now_ms();
  POLICY("a full ring: the policy");
  dt = now_ms() - t0;
  T(rose(&s, SS_N_BUSY) == 1 && rose(&s, SS_N_DOWN) == 0 && dt >= 45 && dt < 400, "counted busy after slot_wait_ms, not down");
  ctl->mode = SS_FAKE_OK;
  s = snap();
  T(one(c, k) == 1 && rose(&s, SS_N_ENCAPS) == 1 && ctl->opens == s.opens, "and the next call uses the card, in the same context");

  s = snap();
  ctl->mode = SS_FAKE_SLOW;
  t0 = now_ms();
  POLICY("a slow card: the policy");
  dt = now_ms() - t0;
  T(rose(&s, SS_N_SLOW) == 1 && rose(&s, SS_N_DOWN) == 0 && dt >= 75 && dt < 500, "counted slow after answer_wait_ms, not down");
  ctl->mode = SS_FAKE_OK;
  s = snap();
  T(one(c, k) == 1 && rose(&s, SS_N_ENCAPS) == 1, "and the next call uses the card");

  s = snap();
  ctl->mode = SS_FAKE_STUCK;
  POLICY("a stuck card: the policy");
  T(rose(&s, SS_N_DOWN) == 1 && rose(&s, SS_N_SLOW) == 0, "and down");
  t0 = now_ms();
  s = snap();
  for (int i = 0; i < 20; i++) T(one(c, k) == soft, "while down: the policy");
  T(now_ms() - t0 < 500 && ctl->opens == s.opens, "at once, without waiting on the card or opening it");
  nap_ms(1100);
  s = snap();
  T(one(c, k) == soft && rose(&s, SS_N_DOWN) == 0, "a card still stuck a second later is the same outage");
  ctl->mode = SS_FAKE_OK;
  nap_ms(1100);
  s = snap();
  T(one(c, k) == 1 && rose(&s, SS_N_ENCAPS) == 1, "and then it is back");

  s = snap();
  ctl->mode = SS_FAKE_GONE;
  POLICY("a lost card: the policy");
  T(rose(&s, SS_N_DOWN) == 1 && rose(&s, SS_N_RETRY) == 0, "down, without a retry");
  ctl->mode = SS_FAKE_OK;
  nap_ms(1100);
  T(one(c, k) == 1, "back again");
  s = snap();
  ctl->losses++; /* gone and back while this process had nothing to do: its context is dead, the card isn't */
  T(one(c, k) == 1 && rose(&s, SS_N_ENCAPS) == 1 && rose(&s, SS_N_RETRY) == 0 && rose(&s, SS_N_SELFTEST) == 1 &&
        rose(&s, SS_N_DOWN) == 0,
    "a card that was away while we were idle: a new context, checked, and the job is done");
  for (int try = 0; try < 3; try++) { /* a crowded test host only adds time, so one try of three is enough */
    ctl->lag_ms = 30;
    s = snap();
    ctl->losses++;
    ctl->lose_in = 2; /* the new context passes its self-test, and then the card goes for good */
    t0 = now_ms();
    POLICY("lost twice in one operation: the policy");
    dt = now_ms() - t0;
    T(rose(&s, SS_N_DOWN) == 1 && rose(&s, SS_N_SELFTEST) == 1 && rose(&s, SS_N_RETRY) == 0 && ctl->lose_in == 0 &&
          ctl->opens == s.opens + 1,
      "one down, after one new context and no more");
    ctl->lag_ms = 0;
    nap_ms(1100);
    T(one(c, k) == 1, "and back a second later");
    if (dt < 150) break;
  }
  printf("lost twice in one operation: %d ms\n", (int)dt);
  T(dt < 150, "within the 150 ms of one operation");

  memcpy(bad_ek, f_ek, sizeof bad_ek);
  bad_ek[0] = 0xFF; /* the first coefficient becomes 0xFFF, above q */
  bad_ek[1] |= 0x0F;
  bad = load_ek(c, bad_ek);
  T(one(c, k) == 1, "the card is back");
  s = snap();
  T(bad && !encaps(c, bad, NULL, ct, ss), "a client's bad key is refused");
  ERR_clear_error();
  T(rose(&s, SS_N_REFUSED) == 1 && rose(&s, SS_N_RETRY) == 0 && rose(&s, SS_N_FALLBACK) == 0 && rose(&s, SS_N_FAILED) == 0,
    "never retried, never sent to software");
  EVP_PKEY_free(bad);
  if (soft) { /* the fallback's other operations, on a card that is down */
    ctl->mode = SS_FAKE_GONE;
    s = snap();
    for (unsigned long i = 0; i < 20; i++) chain(c, i);
    T(rose(&s, SS_N_FALLBACK) == 100 && rose(&s, SS_N_ENCAPS) == 0, "20 whole chains in software, all counted");
    bad = load_ek(c, bad_ek);
    s = snap();
    T(key_check(c, bad, 0) == 0 && rose(&s, SS_N_REFUSED) == 1, "software refuses a bad key too");
    EVP_PKEY_free(bad);
    bad = load_dk(c, f_dk);
    T(key_check(c, bad, 1) == 1, "and accepts a good private key");
    EVP_PKEY_free(bad);
    ctl->mode = SS_FAKE_OK;
  }
  EVP_PKEY_free(k);
  OSSL_LIB_CTX_free(c);
  T(ctl->opens == ctl->closes, "every context opened was closed");
}

/* Does the provider load with this setting, answer for ML-KEM-768, and do nothing, card or no card? */
static int refuses(const char *setting) {
  OSSL_LIB_CTX *c = open_ctx(setting);
  EVP_PKEY *k = c ? load_ek(c, f_ek) : NULL;
  int jobs = ctl->jobs, ok = k && ready(k) == 0 && one(c, k) == 0 && !keygen(c, NULL) && ctl->jobs == jobs;
  ERR_clear_error();
  EVP_PKEY_free(k);
  OSSL_LIB_CTX_free(c);
  return ok;
}

/* Load on a card that works mustn't take it down, whichever job meets it: the known-answer job of a new
   context too (design 1829, "Failure policy") */
static void fault_load(int soft, const char *policy) {
  static const struct {
    int full_ms, lag_ms;
  } late[] = {{0, 30}, {0, 40}, {0, 60}, {0, 75}, {45, 75}};
  struct snap s = snap();
  OSSL_LIB_CTX *c;
  EVP_PKEY *k;
  uint64_t t0;

  /* At start-up nobody waits for an answer, so the check has a second. "Ready" always means that the
     known answer was right. */
  ctl->lag_ms = 300;
  c = open_ctx(policy);
  ctl->lag_ms = 0;
  k = c ? load_ek(c, f_ek) : NULL;
  T(ready(k) == 1 && rose(&s, SS_N_DOWN) == 0 && one(c, k) == 1 && rose(&s, SS_N_ENCAPS) == 1, "start-up: a slow right answer is ready");
  EVP_PKEY_free(k);
  OSSL_LIB_CTX_free(c);
  for (int n = 1; n <= 2; n++) {
    s = snap();
    ctl->op_err = EIO;
    ctl->op_err_n = n;
    c = open_ctx(policy);
    k = c ? load_ek(c, f_ek) : NULL;
    T(ready(k) == (soft || n == 1) && rose(&s, SS_N_DOWN) == n - 1 && rose(&s, SS_N_RETRY) == 1 && ctl->op_err_n == 0,
      "start-up: one reset is retried, two are down");
    ctl->op_err_n = 0;
    EVP_PKEY_free(k);
    OSSL_LIB_CTX_free(c);
  }
  s = snap();
  ctl->mode = SS_FAKE_SLOW;
  t0 = now_ms();
  c = open_ctx(policy);
  T(now_ms() - t0 >= 600 && now_ms() - t0 < 1500, "start-up: no answer in about a second");
  ctl->mode = SS_FAKE_OK;
  k = c ? load_ek(c, f_ek) : NULL;
  T(ready(k) == soft && rose(&s, SS_N_DOWN) == 1 && one(c, k) == soft, "is down, and not ready under fail");
  nap_ms(1100);
  T(one(c, k) == 1 && ready(k) == 1, "until it answers a second later");

  /* In service. Each slow call drops the context, so the next one starts with the known-answer job. */
  s = snap();
  ctl->mode = SS_FAKE_SLOW;
  for (int i = 1; i <= 3; i++)
    check(one(c, k) == soft && rose(&s, SS_N_SLOW) == i && rose(&s, SS_N_DOWN) == 0, "slow calls in a row: the policy, never down", (unsigned long)i);
  T(rose(&s, SS_N_SELFTEST) == 2 && rose(&s, SS_N_FALLBACK) == 3 * soft && rose(&s, SS_N_FAILED) == 3 * !soft, "two of them met the known-answer job");
  ctl->mode = SS_FAKE_OK;
  T(one(c, k) == 1 && rose(&s, SS_N_ENCAPS) == 1, "and the next call uses the card at once");
  for (int n = 1; n <= 2; n++) {
    ctl->mode = SS_FAKE_SLOW; /* only to drop the context */
    one(c, k);
    ctl->mode = SS_FAKE_OK;
    s = snap();
    ctl->op_err = n == 1 ? EIO : ETIMEDOUT;
    ctl->op_err_n = n;
    T(one(c, k) == (soft || n == 1) && rose(&s, SS_N_SELFTEST) == 1 && rose(&s, SS_N_RETRY) == 1 && rose(&s, SS_N_ENCAPS) == (n == 1) &&
          rose(&s, SS_N_DOWN) == 0,
      "a reset on the known-answer job: one retry, then the policy, not down");
    T(ctl->op_err_n == 0, "each reset met a job");
    ctl->op_err_n = 0;
    T(one(c, k) == 1, "and the next call uses the card at once");
  }

  /* A bad answer that comes late leaves little time for a new context, its check and the retry. A
     fresh provider, so that nothing above can have left its card down. */
  EVP_PKEY_free(k);
  OSSL_LIB_CTX_free(c);
  c = open_ctx(policy);
  k = c ? load_ek(c, f_ek) : NULL;
  T(one(c, k) == 1, "a fresh provider for the late retries");
  for (unsigned i = 0; i < sizeof late / sizeof *late; i++) {
    int r, ms = 0;
    /* The limit is 130 ms. A busy test host adds a few (132 seen under ASan), a try with no time left
       ends at 165 or later, so 145 tells them apart. One try of three is enough: noise only adds. */
    for (int try = 0; try < 3; try++) {
      struct timespec ts;
      clock_gettime(CLOCK_MONOTONIC, &ts);
      s = snap();
      ctl->full_ms = late[i].full_ms;
      ctl->lag_ms = late[i].lag_ms;
      ctl->garble_n = 1;
      ctl->latest = 0;
      r = one(c, k);
      ms = (int)(((int64_t)ctl->latest - (int64_t)ts.tv_sec * 1000000000 - ts.tv_nsec) / 1000000);
      check((r == 1 || r == soft) && rose(&s, SS_N_DOWN) == 0, "a late retry on a working card: not down", i);
      if (late[i].full_ms) check(ctl->opens == s.opens, "with under 65 ms left there is no new try", i);
      ctl->garble_n = 0;
      ctl->full_ms = ctl->lag_ms = 0;
      T(one(c, k) == 1, "and the next call uses the card at once");
      check(ms > 0, "the late job did wait", i);
      printf("late case %u, try %d: a wait could end after %d ms\n", i, try + 1, ms);
      if (ms < 145) break;
    }
    check(ms < 145, "and no wait may end after 130 ms, which leaves the last look its 20", i);
  }

  /* A card that is down needs a right answer to come back, and is tried once a second */
  ctl->mode = SS_FAKE_STUCK;
  s = snap();
  T(one(c, k) == soft && rose(&s, SS_N_DOWN) == 1, "stuck: down");
  nap_ms(1100);
  ctl->mode = SS_FAKE_SLOW;
  s = snap();
  T(one(c, k) == soft && ctl->opens == s.opens + 1 && rose(&s, SS_N_SLOW) == 1 && ready(k) == soft, "a slow try doesn't bring it back");
  ctl->mode = SS_FAKE_OK;
  T(one(c, k) == soft && ctl->opens == s.opens + 1, "and the next try is a second later");
  nap_ms(1100);
  T(one(c, k) == 1 && rose(&s, SS_N_DOWN) == 0 && ready(k) == 1, "when a right answer does");
  EVP_PKEY_free(k);
  OSSL_LIB_CTX_free(c);
}

static void fault_config(void) {
  static const char *const bad[] = {"on_card_failure = maybe", "slot_wait_ms = 0", "slot_wait_ms = 5x", "answer_wait_ms = 69",
                                    "answer_wait_ms = -1", "require_avx2 = yes",
                                    "on_card_failure = software\nslot_wait_ms = 0"};
  char path[4096], line[4200], got[16] = {0};
  FILE *f;
  for (unsigned i = 0; i < sizeof bad / sizeof *bad; i++) {
    uint64_t was = stat_of(SS_N_FAILED);
    check(refuses(bad[i]), "a bad setting refuses every operation", i);
    check(stat_of(SS_N_FAILED) == was + 2, "and counts both that were asked for", i);
  }
  snprintf(path, sizeof path, "%s/not-stats", dir);
  snprintf(line, sizeof line, "stats = %s", path);
  if (!(f = fopen(path, "w"))) abort();
  fputs("someone's file", f);
  fclose(f);
  T(refuses(line), "and so does a stats file that isn't one");
  if (!(f = fopen(path, "r"))) abort();
  T(fread(got, 1, sizeof got - 1, f) == 14 && !strcmp(got, "someone's file"), "which is left as it was");
  fclose(f);
}

static void fault(void) {
  for (int soft = 0; soft < 2; soft++) {
    const char *policy = soft ? "on_card_failure = software" : "on_card_failure = fail";
    fault_start(soft, policy);
    fault_run(soft, policy);
    fault_load(soft, policy);
  }
  fault_config();
}

/* ---- nocard: the module as installed, on a machine without a card ---- */
static void nocard(void) {
  OSSL_LIB_CTX *c = open_ctx("");
  EVP_PKEY *k = c ? load_ek(c, f_ek) : NULL;
  T(ready(k) == 0, "it loads, and says it isn't ready");
  T(one(c, k) == 0 && !keygen(c, NULL) && stat_of(SS_N_FAILED) == 2 && stat_of(SS_N_ENCAPS) == 0, "and refuses");
  ERR_clear_error();
  EVP_PKEY_free(k);
  OSSL_LIB_CTX_free(c);
  c = open_ctx("on_card_failure = software");
  k = c ? load_ek(c, f_ek) : NULL;
  T(ready(k) == 1 && one(c, k) == 1 && stat_of(SS_N_FALLBACK) == 1 && stat_of(SS_N_ENCAPS) == 0, "or, under software, falls back");
  EVP_PKEY_free(k);
  OSSL_LIB_CTX_free(c);
  /* Why it must: this is what OpenSSL does with a module it can't load. If this check ever fails,
     OpenSSL has changed for the better. */
  so = "/nonexistent.so";
  c = open_ctx("");
  k = c ? load_ek(c, f_ek) : NULL;
  T(k && ready(k) == -1 && one(c, k) == 1, "without the module, OpenSSL carries on with its own ML-KEM");
  EVP_PKEY_free(k);
  OSSL_LIB_CTX_free(c);
}

/* ---- secrets ---- */
static int file_holds_secret(const char *path) {
  static const char hex[] = "0123456789abcdef";
  struct stat s;
  uint8_t *b;
  int fd = open(path, O_RDONLY), hit = 0;
  if (fd < 0 || fstat(fd, &s) || !(b = malloc((size_t)s.st_size + 1)) || read(fd, b, (size_t)s.st_size) != s.st_size) abort();
  close(fd);
  b[s.st_size] = 0;
  hit = holds_secret(b, (size_t)s.st_size);
  for (off_t i = 0; i < s.st_size; i++)
    if (b[i] >= 'A' && b[i] <= 'F') b[i] = (uint8_t)(b[i] + 32);
  for (unsigned j = 0; j < nsecret && !hit; j++) { /* 8 bytes in hex, either case */
    char h[17] = {0};
    for (int i = 0; i < 8; i++) h[2 * i] = hex[secret[j][i] >> 4], h[2 * i + 1] = hex[secret[j][i] & 15];
    hit = memmem(b, (size_t)s.st_size, h, 16) != NULL;
  }
  free(b);
  return hit;
}

static void secrets(void) {
  uint8_t seed[64], m[32], ek[SS_EK_BYTES], dk[SS_DK_BYTES], ct[SS_CT_BYTES], ss[32], gct[SS_CT_BYTES], gss[32], *p;
  char log[4096], stats[4096];
  int err = dup(STDERR_FILENO), fd;
  snprintf(log, sizeof log, "%s/stderr.txt", dir);
  snprintf(stats, sizeof stats, "%s/stats", dir);
  if ((fd = open(log, O_RDWR | O_CREAT | O_TRUNC, 0600)) < 0) abort();
  dup2(fd, STDERR_FILENO);
  close(fd);
  for (int soft = 0; soft < 2; soft++) {
    OSSL_LIB_CTX *c = open_ctx(soft ? "on_card_failure = software" : "");
    if (!c) abort();
    for (int i = 0; i < 40; i++) {
      EVP_PKEY *k;
      nsecret = 0;
      fill(seed, sizeof seed);
      fill(m, sizeof m);
      GOLDEN(ss_mlkem768_keygen_internal(ek, dk, seed, seed + 32));
      GOLDEN(ss_mlkem768_encaps_internal(gss, gct, ek, m));
      remember(seed, 64);
      remember(m, 32);
      remember(gss, 32);
      remember(dk, 1152); /* dkPKE; the rest of dk is ek, H(ek) and z */
      if (soft && i == 20) ctl->mode = SS_FAKE_GONE;
      if (!soft && i % 4 == 1) { /* the retry keeps m a little longer */
        ctl->op_err = EIO;
        ctl->op_err_n = 1;
      }
      if (!soft && i % 4 == 2) ctl->garble_n = 1;
      watch = 1;
      k = keygen(c, seed);
      check(k && encaps(c, k, m, ct, ss) && !memcmp(ss, gss, 32) && decaps(c, k, ct, ss), "operations with known secrets", (unsigned long)i);
      EVP_PKEY_free(k);
      draws = 0;
      k = keygen(c, NULL); /* d and z from getrandom() */
      GOLDEN(ss_mlkem768_keygen_internal(ek, dk, last_draw, last_draw + 32));
      check(k && draws >= 1 && key_is(k, ek, dk), "d and z are what getrandom() gave", (unsigned long)i);
      draws = 0;
      if (!encaps(c, k, NULL, ct, ss)) memset(ss, 0, sizeof ss);
      GOLDEN(ss_mlkem768_encaps_internal(gss, gct, ek, last_draw));
      check(draws == 1 && !memcmp(ss, gss, 32), "m is what getrandom() gave", (unsigned long)i);
      EVP_PKEY_free(k);
      watch = 0;
      check(!file_holds_secret(log) && !file_holds_secret(stats), "no secret in the log or the counters", (unsigned long)i);
    }
    ctl->mode = SS_FAKE_OK;
    OSSL_LIB_CTX_free(c);
  }
  dup2(err, STDERR_FILENO);
  close(err);
  printf("freed blocks that held a secret: %lu\n", leaks);
  T(leaks == 0, "no secret in freed memory");
  T(bad_flags == 0, "getrandom() with no flags");
  /* The red: the watch and the file search must be able to find one */
  watch = 1;
  if (!(p = malloc(100))) abort();
  memcpy(p + 7, m, 32);
  leaks = 0;
  free(p);
  watch = 0;
  T(leaks == 1, "red: a seed left in freed memory is found");
  if ((fd = open(log, O_WRONLY | O_APPEND)) < 0) abort();
  for (int i = 0; i < 32; i++) dprintf(fd, "%02X", m[i]);
  close(fd);
  T(file_holds_secret(log), "red: a seed printed in the log is found");
}

/* ---- procs ---- */
struct job {
  OSSL_LIB_CTX *c;
  unsigned long id;
};
static void *worker(void *vj) {
  struct job *j = vj;
  rng = 1000 + j->id;
  for (unsigned long i = 0; i < 20; i++) chain(j->c, j->id * 100 + i);
  OPENSSL_thread_stop_ex(j->c);
  return NULL;
}

static void eight_threads(OSSL_LIB_CTX *c) {
  pthread_t t[8];
  struct job j[8];
  int before = ctl->opens;
  for (unsigned long i = 0; i < 8; i++) {
    j[i] = (struct job){c, i};
    if (pthread_create(&t[i], NULL, worker, &j[i])) abort();
  }
  for (int i = 0; i < 8; i++) pthread_join(t[i], NULL);
  T(ctl->opens == before + 8, "each thread opened one context");
}

/* Threads that keep their contexts through an outage. A round lets one of them, or all at once, do one
   encaps; answer[] says what came of it. */
enum { CREW = 4, ALL = -1, QUIT = -2 };
static struct {
  pthread_barrier_t gate;
  int turn, answer[CREW];
  OSSL_LIB_CTX *c;
  EVP_PKEY *k;
} crew;

static void *hand(void *vi) {
  int i = *(int *)vi;
  rng = 9000 + (uint64_t)i;
  for (;;) {
    pthread_barrier_wait(&crew.gate);
    if (crew.turn == QUIT) return NULL;
    if (crew.turn == ALL || crew.turn == i) crew.answer[i] = one(crew.c, crew.k);
    pthread_barrier_wait(&crew.gate);
  }
}

static int go(int turn) { /* that thread's answer; for ALL, how many were right */
  int n = 0;
  crew.turn = turn;
  pthread_barrier_wait(&crew.gate);
  if (turn == QUIT) return 0;
  pthread_barrier_wait(&crew.gate);
  if (turn != ALL) return crew.answer[turn];
  for (int i = 0; i < CREW; i++) n += crew.answer[i] == 1;
  return n;
}

/* One outage is one down, however many threads had the card open, and every one of them checks the
   card again before its next job (design 1829: the image check and the known answer) */
static void outages(OSSL_LIB_CTX *c) {
  pthread_t t[CREW];
  int id[CREW];
  struct snap s;
  crew.c = c;
  if (!(crew.k = load_ek(c, f_ek)) || pthread_barrier_init(&crew.gate, NULL, CREW + 1)) abort();
  for (int i = 0; i < CREW; i++) {
    id[i] = i;
    if (pthread_create(&t[i], NULL, hand, &id[i])) abort();
  }
  T(go(ALL) == CREW, "every thread has the card open");

  s = snap(); /* lost: one thread notices, and the others come back later with dead contexts */
  ctl->mode = SS_FAKE_GONE;
  ctl->losses++;
  T(go(0) == 0, "lost: the thread that hits it fails");
  ctl->mode = SS_FAKE_OK;
  nap_ms(1100);
  for (int i = 0; i < CREW; i++) check(go(i) == 1, "back: every thread's next job works", (unsigned long)i);
  T(rose(&s, SS_N_DOWN) == 1, "a lost card is one down, not one a thread");
  T(rose(&s, SS_N_SELFTEST) == CREW, "and every thread checked the card before its next job");

  s = snap(); /* stuck: a thread that never saw the outage is the first one back */
  ctl->mode = SS_FAKE_STUCK;
  T(go(0) == 0, "stuck: the thread that hits it fails");
  ctl->mode = SS_FAKE_OK;
  nap_ms(1100);
  T(go(1) == 1 && rose(&s, SS_N_SELFTEST) == 1, "a thread with an old context checks a returning card first");
  T(go(ALL) == CREW && rose(&s, SS_N_SELFTEST) == CREW && rose(&s, SS_N_DOWN) == 1, "and so does every other, for one down");

  s = snap(); /* all of them hit the same loss together, and all come back together */
  ctl->mode = SS_FAKE_GONE;
  ctl->losses++;
  ctl->open_ms = 20; /* long enough for all of them to look before the first one marks it down */
  T(go(ALL) == 0, "lost under load: every thread fails");
  ctl->open_ms = 0;
  T(ctl->opens - s.opens <= CREW, "and none looks for a new card more than once");
  s.opens = ctl->opens;
  nap_ms(1100);
  ctl->open_ms = 20; /* long enough for every thread to come by while one is trying */
  T(go(ALL) == 0, "still lost a second later");
  ctl->open_ms = 0;
  T(ctl->opens == s.opens + 1, "one thread tries the card again, not each of them");
  ctl->mode = SS_FAKE_OK;
  nap_ms(1100);
  go(ALL); /* one checks the card; the others may still be refused meanwhile */
  T(go(ALL) == CREW && rose(&s, SS_N_DOWN) == 1, "then all work again, for one down");

  go(QUIT);
  for (int i = 0; i < CREW; i++) pthread_join(t[i], NULL);
  pthread_barrier_destroy(&crew.gate);
  EVP_PKEY_free(crew.k);
}

/* Several programs, one stats file: slotshield-provcheck beside a server, a second server, a reload. A
   program that hangs while it loads must fail a check here, not run into the job's timeout. */
static pid_t program(const char *settings, int want) { /* load it, ask whether it's ready, leave */
  pid_t pid;
  fflush(stdout);
  if ((pid = fork()) == 0) {
    OSSL_LIB_CTX *c;
    EVP_PKEY *k;
    alarm(10);
    c = open_ctx(settings);
    k = c ? load_ek(c, f_ek) : NULL;
    _exit(!(k && ready(k) == want));
  }
  return pid;
}

static int left_well(pid_t pid) {
  int s;
  return pid > 0 && waitpid(pid, &s, 0) == pid && WIFEXITED(s) && WEXITSTATUS(s) == 0;
}

static void programs(void) { /* called while this program has the provider loaded */
  char path[4096], line[4200];
  pid_t p[8];
  int s, fd;
  T(left_well(program("", 1)), "another program loads the provider while this one runs");
  for (int i = 0; i < 8; i++) p[i] = program("", 1);
  for (int i = 0; i < 8; i++) check(left_well(p[i]), "and eight more at the same time", (unsigned long)i);

  snprintf(path, sizeof path, "%s/half-made", dir);
  snprintf(line, sizeof line, "stats = %s", path);
  fflush(stdout);
  if ((p[0] = fork()) == 0) { /* dies with the lock, the file sized but not yet marked as ours */
    fd = open(path, O_RDWR | O_CREAT, 0600);
    if (fd < 0 || flock(fd, LOCK_EX) || ftruncate(fd, sizeof(struct ss_prov_stats))) _exit(1);
    kill(getpid(), SIGKILL);
  }
  T(waitpid(p[0], &s, 0) == p[0] && WIFSIGNALED(s), "a program dies while it holds the lock");
  T(left_well(program(line, 1)), "and the next one uses its stats file");

  if ((fd = open(path, O_RDWR)) < 0 || flock(fd, LOCK_EX)) abort(); /* a holder that never lets go */
  T(left_well(program(line, 0)), "a lock that is never released: loaded in time, and refusing");
  close(fd);
  T(left_well(program(line, 1)), "and after it all is well");
}

static void procs(void) {
  /* The fake card computes in software, one job at a time, so eight threads on a busy host can use up
     150 ms. This is about answers, contexts and outages; fault_load() tests the time limits. */
  OSSL_LIB_CTX *c = open_ctx("answer_wait_ms = 2000");
  uint64_t e;
  int before;
  if (!c) abort();
  T(ctl->opens == 1 && ctl->closes == 1, "the start-up check closes its context before anyone forks");
  programs();
  chain(c, 1); /* the parent's own context is open now */
  before = ctl->opens;
  e = stat_of(SS_N_ENCAPS);
  fflush(stdout);
  for (unsigned long i = 0; i < 4; i++)
    if (fork() == 0) {
      errors = 0;
      rng = 77 + i;
      chain(c, 5000 + i);
      if (i == 0) {
        struct job j = {c, 60};
        pthread_t t;
        if (pthread_create(&t, NULL, worker, &j)) abort();
        pthread_join(t, NULL);
      }
      fflush(stdout);
      _exit(errors != 0);
    }
  for (unsigned long i = 0; i < 20; i++) chain(c, 6000 + i); /* at the same time */
  for (int i = 0; i < 4; i++) {
    int s;
    T(wait(&s) > 0 && WIFEXITED(s) && WEXITSTATUS(s) == 0, "a forked worker's answers are right");
  }
  T(ctl->opens == before + 5, "each child, and its thread, opened its own; the parent kept its own");
  T(stat_of(SS_N_ENCAPS) == e + 2 * (4 + 20 + 20), "one set of counters for all processes");
  eight_threads(c);
  outages(c);
  OSSL_LIB_CTX_free(c);
  T(ctl->opens == ctl->closes, "every context opened was closed");
}

int main(int argc, char **argv) {
  char path[4096];
  int fd;
  if (argc != 6) {
    fprintf(stderr, "usage: ss-prov-test kat|smoke|fault|nocard|secrets|procs <module.so> <provider name> <vectors dir> <scratch dir>\n");
    return 2;
  }
  so = argv[2], name = argv[3], vectors = argv[4], dir = argv[5];
  if (getenv("SS_FAKE_CTL")) snprintf(path, sizeof path, "%s", getenv("SS_FAKE_CTL")); /* the caller wants the counts */
  else snprintf(path, sizeof path, "%s/ctl", dir);
  if ((fd = open(path, O_RDWR | O_CREAT | O_TRUNC, 0600)) < 0 || ftruncate(fd, sizeof *ctl)) abort();
  ctl = mmap(NULL, sizeof *ctl, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  close(fd);
  if (ctl == MAP_FAILED || setenv("SS_FAKE_CTL", path, 1)) abort();
  snprintf(path, sizeof path, "%s/stats", dir);
  ss_stats_close(ss_stats_open(path)); /* so that it can be read before the provider's first load */
  st = ss_stats_read(path);
  T(st != NULL, "the stats file opens");
  {
    uint8_t seed[64];
    fill(seed, sizeof seed);
    GOLDEN(ss_mlkem768_keygen_internal(f_ek, f_dk, seed, seed + 32));
  }
  if (!strcmp(argv[1], "kat")) kat();
  else if (!strcmp(argv[1], "smoke")) smoke();
  else if (!strcmp(argv[1], "fault")) fault();
  else if (!strcmp(argv[1], "secrets")) secrets();
  else if (!strcmp(argv[1], "nocard")) nocard();
  else if (!strcmp(argv[1], "procs")) procs();
  else return 2;
  printf("PROV_RESULT mode=%s provider=%s checks=%lu errors=%lu\n", argv[1], name, checks, errors);
  return errors || checks == 0;
}
