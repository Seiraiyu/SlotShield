/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_prov.c: the provider's entry point: its settings, its two algorithms, teardown (design 1829). */
#include "ss_prov.h"

#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/random.h>
#include <unistd.h>

#include <openssl/core_names.h>
#include <openssl/crypto.h>
#include <openssl/params.h>

/* OpenSSL's own names for the algorithm, so ours is the same algorithm to it */
#define SS_ALG_NAMES "ML-KEM-768:MLKEM768:id-alg-ml-kem-768:2.16.840.1.101.3.4.4.2"
#define SS_ALG_PROPS "provider=" SS_PROV_NAME

static const OSSL_ALGORITHM ss_keymgmt[] = {
    {SS_ALG_NAMES, SS_ALG_PROPS, ss_keymgmt_functions, "SlotShield ML-KEM-768"}, {NULL, NULL, NULL, NULL}};
static const OSSL_ALGORITHM ss_kem[] = {
    {SS_ALG_NAMES, SS_ALG_PROPS, ss_kem_functions, "SlotShield ML-KEM-768"}, {NULL, NULL, NULL, NULL}};

void ss_prov_log(const char *fmt, ...) {
  char b[256];
  va_list ap;
  int n = snprintf(b, sizeof b, SS_PROV_NAME "[%ld]: ", (long)getpid()), m;
  va_start(ap, fmt);
  m = vsnprintf(b + n, sizeof b - (size_t)n - 1, fmt, ap);
  va_end(ap);
  n += m < (int)sizeof b - n - 1 ? m : (int)sizeof b - n - 2;
  b[n++] = '\n';
  if (write(STDERR_FILENO, b, (size_t)n) < 0) return; /* one write, so workers' lines don't mix */
}

int ss_prov_random(uint8_t *b, size_t n) {
  while (n) {
    ssize_t r = getrandom(b, n, 0);
    if (r < 0 && errno == EINTR) continue;
    if (r <= 0) return 0;
    b += r;
    n -= (size_t)r;
  }
  return 1;
}

/* A setting from the provider's section of the OpenSSL configuration, or NULL if it isn't there */
static const char *setting(const OSSL_CORE_HANDLE *core, OSSL_FUNC_core_get_params_fn *get, const char *name) {
  char *v = NULL;
  OSSL_PARAM q[2] = {OSSL_PARAM_utf8_ptr(name, &v, 0), OSSL_PARAM_END};
  return get(core, q) ? v : NULL;
}

static int bad(const char *name, const char *v) {
  ss_prov_log("bad setting %s = %s", name, v);
  return 0;
}

static int get_ms(const char *name, const char *v, unsigned long min, uint64_t *ns) {
  char *e;
  unsigned long ms;
  if (!v) return 1;
  ms = strtoul(v, &e, 10);
  if (v[0] < '0' || v[0] > '9' || *e || ms < min || ms > 10000) return bad(name, v);
  *ns = (uint64_t)ms * 1000000u;
  return 1;
}

static int get_path(const char *name, const char *v, char out[256]) {
  if (!v) return 1;
  if (strlen(v) >= 256) return bad(name, "(too long)");
  strcpy(out, v);
  return 1;
}

static int settings(struct ss_prov *p, OSSL_FUNC_core_get_params_fn *get) {
  const char *v;
  p->slot_wait_ns = 50000000; /* design 1829, "Failure policy": the time limits */
  p->answer_wait_ns = 100000000;
  if (!get) return 1;
  /* first, so that a provider that refuses over a bad setting still counts what it refused */
  if (!get_path("stats", setting(p->core, get, "stats"), p->stats)) return 0;
  if ((v = setting(p->core, get, "on_card_failure"))) {
    if (!strcmp(v, "software")) p->software = 1;
    else if (strcmp(v, "fail")) return bad("on_card_failure", v);
  }
  if ((v = setting(p->core, get, "require_avx2"))) {
    if (!strcmp(v, "1")) p->require_avx2 = 1;
    else if (strcmp(v, "0")) return bad("require_avx2", v);
  }
  /* ss_prov_card.c starts no job with under 65 ms left: 45 for a full ring, 20 to look at the card */
  return get_ms("slot_wait_ms", setting(p->core, get, "slot_wait_ms"), 1, &p->slot_wait_ns) &&
         get_ms("answer_wait_ms", setting(p->core, get, "answer_wait_ms"), 70, &p->answer_wait_ns) &&
         get_path("device", setting(p->core, get, "device"), p->device);
}

static void teardown(void *vp) {
  struct ss_prov *p = vp;
  ss_be_teardown(p);
  ss_soft_teardown(p);
  ss_stats_close(p->st);
  OPENSSL_free(p);
}

static const OSSL_PARAM *gettable(void *vp) {
  static const OSSL_PARAM t[] = {OSSL_PARAM_utf8_ptr(OSSL_PROV_PARAM_NAME, NULL, 0),
                                 OSSL_PARAM_int(OSSL_PROV_PARAM_STATUS, NULL), OSSL_PARAM_END};
  (void)vp;
  return t;
}

static int get_params(void *vp, OSSL_PARAM params[]) {
  struct ss_prov *p = vp;
  OSSL_PARAM *q;
  if ((q = OSSL_PARAM_locate(params, OSSL_PROV_PARAM_NAME)) && !OSSL_PARAM_set_utf8_ptr(q, SS_PROV_NAME)) return 0;
  /* slotshield-provcheck asks for this before a server starts */
  if ((q = OSSL_PARAM_locate(params, OSSL_PROV_PARAM_STATUS)) && !OSSL_PARAM_set_int(q, !p->closed && ss_be_ready(p)))
    return 0;
  return 1;
}

static const OSSL_ALGORITHM *query(void *vp, int op, int *no_cache) {
  (void)vp;
  *no_cache = 0;
  return op == OSSL_OP_KEYMGMT ? ss_keymgmt : op == OSSL_OP_KEM ? ss_kem : NULL;
}

static const OSSL_DISPATCH ss_prov_functions[] = {
    {OSSL_FUNC_PROVIDER_TEARDOWN, (void (*)(void))teardown},
    {OSSL_FUNC_PROVIDER_GETTABLE_PARAMS, (void (*)(void))gettable},
    {OSSL_FUNC_PROVIDER_GET_PARAMS, (void (*)(void))get_params},
    {OSSL_FUNC_PROVIDER_QUERY_OPERATION, (void (*)(void))query},
    OSSL_DISPATCH_END};

int ss_prov_run(struct ss_prov *p, const struct ss_be_op *o) {
  if (!p->closed) return ss_be_run(p, o);
  SS_COUNT(p, FAILED);
  return SS_BE_FAIL;
}

/* OpenSSL 3.5 carries on without a provider whose init fails, even with config_diagnostics = 1
   (provider_conf_activate() returns 0, "non-fatal"), and "?provider=slotshield" then quietly gives the
   work to the CPU. So this fails only when there is no memory. Anything else wrong, a bad setting or a
   missing card, loads a provider that refuses its operations: "fail" has to be visible. */
int OSSL_provider_init(const OSSL_CORE_HANDLE *core, const OSSL_DISPATCH *in, const OSSL_DISPATCH **out,
                       void **provctx) {
  OSSL_FUNC_core_get_params_fn *get = NULL;
  struct ss_prov *p = OPENSSL_zalloc(sizeof *p);
  if (!p) return 0;
  p->core = core;
  for (const OSSL_DISPATCH *d = in; d->function_id; d++)
    if (d->function_id == OSSL_FUNC_CORE_GET_PARAMS) get = OSSL_FUNC_core_get_params(d);
  p->closed = !settings(p, get);
  if (!(p->st = ss_stats_open(p->stats))) {
    ss_prov_log("can't use the stats file %s: %s", p->stats, errno == ETIMEDOUT ? "another program keeps it locked" : strerror(errno));
    p->closed = 1;
    p->st = ss_stats_open("");
  }
  if (!p->st || (p->software && !ss_soft_init(p, in))) {
    teardown(p);
    return 0;
  }
  if (!p->closed && !ss_be_init(p)) p->closed = 1;
  if (p->closed) ss_prov_log("not set up: refusing every ML-KEM-768 operation");
  *out = ss_prov_functions;
  *provctx = p;
  return 1;
}
