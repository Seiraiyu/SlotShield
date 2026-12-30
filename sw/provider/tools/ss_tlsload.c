/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss-tlsload: the load client (design 1829, "The load client"). P processes make N full TLS 1.3
   handshakes between them, one after another each, and check the server's certificate and the key
   exchange group in every one. Its last line is what tls-gate.sh reads:
     TLS_RESULT client=ss-tlsload handshakes=<n> failed=<n> group=<name> ...
   "seconds" runs from the moment every process is ready, with its certificates loaded, to the end of the
   last handshake. So starting up isn't in per_s, not even in a short run.
   A handshake counts when the server's Finished has been checked, which proves that both ends have
   the same X25519MLKEM768 secret. The client never uses the card: it loads OpenSSL's own provider into
   a library context of its own and doesn't read OPENSSL_CONF. */
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <openssl/err.h>
#include <openssl/provider.h>
#include <openssl/ssl.h>

static const char *host = "127.0.0.1", *port = "8443", *ca, *group = "X25519MLKEM768", *name = "localhost", *module,
                  *label = "ss-tlsload";
static struct addrinfo *at;
static unsigned long limit = 10; /* seconds that the server may be silent */

struct shared {
  _Atomic uint64_t next, end; /* the next handshake to do; when the last one ended */
  _Atomic uint32_t us[]; /* one time per handshake; 0 is one that failed */
};

static uint64_t now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000000000u + (uint64_t)t.tv_nsec;
}

static SSL_CTX *context(void) {
  OSSL_LIB_CTX *lib = OSSL_LIB_CTX_new();
  SSL_CTX *c;
  char dir[4096];
  if (!lib || !OSSL_PROVIDER_load(lib, "default")) return NULL;
  if (module) { /* another provider for the client's ML-KEM: <dir>/<name>, as oqs-provider's test needs */
    const char *slash = strrchr(module, '/');
    if (!slash || (size_t)(slash - module) >= sizeof dir) return NULL;
    memcpy(dir, module, (size_t)(slash - module));
    dir[slash - module] = 0;
    if (!OSSL_PROVIDER_set_default_search_path(lib, dir) || !OSSL_PROVIDER_load(lib, slash + 1)) return NULL;
  }
  if (!(c = SSL_CTX_new_ex(lib, NULL, TLS_client_method()))) return NULL;
  SSL_CTX_set_verify(c, SSL_VERIFY_PEER, NULL);
  SSL_CTX_set_session_cache_mode(c, SSL_SESS_CACHE_OFF);
  if (!SSL_CTX_set_min_proto_version(c, TLS1_3_VERSION) || !SSL_CTX_set1_groups_list(c, group) ||
      !SSL_CTX_load_verify_locations(c, ca, NULL))
    return NULL;
  return c;
}

static int dial(unsigned who) {
  int fd = socket(at->ai_family, SOCK_STREAM | SOCK_CLOEXEC, 0);
  const struct sockaddr_in *to = (const struct sockaddr_in *)(const void *)at->ai_addr;
  const struct timeval tv = {.tv_sec = (time_t)limit};
  if (fd < 0) return -1;
  if (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv) || setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv))
    goto bad; /* the second one limits connect() too */
  if (at->ai_family == AF_INET && ntohl(to->sin_addr.s_addr) >> 24 == 127) {
    /* closed connections keep their port for a minute, so each process gets a loopback address of its own */
    struct sockaddr_in me = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(0x7f010001u + who)};
    int on = 1;
    setsockopt(fd, IPPROTO_IP, IP_BIND_ADDRESS_NO_PORT, &on, sizeof on);
    if (bind(fd, (struct sockaddr *)&me, sizeof me)) goto bad;
  }
  if (connect(fd, at->ai_addr, at->ai_addrlen) == 0) return fd;
bad:
  close(fd);
  return -1;
}

/* One handshake: its time in µs, or 0. The first failure of each process says why. */
static uint32_t handshake(SSL_CTX *c, unsigned who) {
  static int said;
  uint64_t t0 = now_ns();
  const char *why = "no connection", *g;
  SSL *s = NULL;
  uint32_t us = 0;
  int fd = dial(who);
  if (fd < 0) goto out;
  why = "no memory";
  if (!(s = SSL_new(c)) || !SSL_set_fd(s, fd) || !SSL_set1_host(s, name) || !SSL_set_tlsext_host_name(s, name)) goto out;
  why = "handshake";
  if (SSL_connect(s) != 1) {
    if (SSL_want_read(s)) why = "no answer from the server in time";
    goto out;
  }
  why = "certificate";
  if (SSL_get_verify_result(s) != X509_V_OK) goto out;
  why = "group";
  g = SSL_get0_group_name(s);
  if (!g || strcasecmp(g, group)) goto out;
  us = (uint32_t)((now_ns() - t0) / 1000u) + 1;
  SSL_shutdown(s);
out:
  if (!us && !said++) {
    fprintf(stderr, "%s: %s: %s\n", label, why, fd < 0 ? strerror(errno) : "");
    ERR_print_errors_fp(stderr);
  }
  ERR_clear_error();
  SSL_free(s);
  if (fd >= 0) close(fd);
  return us;
}

static int by_time(const void *a, const void *b) {
  uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b;
  return (x > y) - (x < y);
}

static unsigned long number(const char *v, unsigned long max) {
  char *e;
  unsigned long n = strtoul(v, &e, 10);
  if (v[0] < '0' || v[0] > '9' || *e || !n || n > max) {
    fprintf(stderr, "ss-tlsload: bad number %s\n", v);
    exit(2);
  }
  return n;
}

int main(int argc, char **argv) {
  const struct addrinfo want = {.ai_socktype = SOCK_STREAM};
  unsigned long n = 1, procs = 1, ok = 0;
  uint32_t *us, top = 0;
  struct shared *sh;
  size_t len;
  uint64_t t0;
  double secs;
  pid_t self = getpid();
  int o, ready[2], go[2];
  char x;
  while ((o = getopt(argc, argv, "h:p:n:P:C:g:N:m:l:T:")) != -1) switch (o) {
      case 'h': host = optarg; break;
      case 'p': port = optarg; break;
      case 'n': n = number(optarg, 100000000); break;
      case 'P': procs = number(optarg, 256); break;
      case 'C': ca = optarg; break;
      case 'g': group = optarg; break;
      case 'N': name = optarg; break;
      case 'm': module = optarg; break;
      case 'l': label = optarg; break;
      case 'T': limit = number(optarg, 3600); break;
      default: ca = NULL, optind = argc + 1;
    }
  if (!ca || optind != argc) {
    fprintf(stderr, "usage: ss-tlsload -C <CA file> [-h host] [-p port] [-n handshakes] [-P processes] [-g group]\n"
                    "                  [-N name in the certificate] [-m <dir>/<provider>] [-l label]\n"
                    "                  [-T seconds that the server may be silent, 10]\n");
    return 2;
  }
  signal(SIGPIPE, SIG_IGN);
  if (getaddrinfo(host, port, &want, &at)) {
    fprintf(stderr, "ss-tlsload: no address for %s port %s\n", host, port);
    return 2;
  }
  len = sizeof *sh + n * sizeof sh->us[0];
  sh = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
  if (sh == MAP_FAILED) return 2;
  /* each process writes a byte to `ready`, then waits until `go` is closed */
  if (pipe2(ready, O_CLOEXEC) || pipe2(go, O_CLOEXEC)) return 2;
  for (unsigned long p = 0; p < procs; p++) {
    pid_t pid = fork();
    if (pid < 0) { /* those that have started must not do the load without the rest */
      perror("ss-tlsload: fork");
      atomic_store(&sh->next, n);
      close(go[1]);
      while (wait(NULL) > 0) {}
      return 2;
    }
    if (pid == 0) {
      /* `go` closes when the parent dies too: that isn't the start */
      if (prctl(PR_SET_PDEATHSIG, SIGKILL) || getppid() != self) _exit(2);
      SSL_CTX *c = context();
      if (!c) {
        ERR_print_errors_fp(stderr);
        _exit(2);
      }
      close(go[1]);
      if (write(ready[1], "r", 1) != 1) _exit(2);
      close(ready[1]);
      if (read(go[0], &x, 1) != 0) _exit(2);
      for (uint64_t i, t, was; (i = atomic_fetch_add(&sh->next, 1)) < n;) {
        atomic_store(&sh->us[i], handshake(c, (unsigned)p));
        for (t = now_ns(), was = atomic_load(&sh->end); was < t && !atomic_compare_exchange_weak(&sh->end, &was, t);) {}
      }
      _exit(0);
    }
  }
  close(ready[1]);
  for (unsigned long p = 0; p < procs; p++)
    if (read(ready[0], &x, 1) != 1) { /* all have written or gone, and one has gone: don't start */
      atomic_store(&sh->next, n);
      close(go[1]);
      while (wait(NULL) > 0) {}
      fprintf(stderr, "ss-tlsload: a process didn't get ready\n");
      return 2;
    }
  t0 = now_ns();
  close(go[1]);
  while (wait(NULL) > 0) {}
  if (!(us = malloc(n * sizeof *us))) return 2;
  for (unsigned long i = 0; i < n; i++)
    if (sh->us[i]) us[ok++] = sh->us[i];
  qsort(us, ok, sizeof *us, by_time);
  if (ok) top = us[ok - 1];
  for (uint32_t lo = 64, i = 0; ok && i < ok; lo *= 2) { /* times up to twice the one before */
    uint32_t j = i;
    while (j < ok && us[j] < 2 * lo) j++;
    if (j > i) printf("  %7u us and up: %u\n", lo == 64 ? 0 : lo, j - i);
    i = j;
  }
  secs = sh->end > t0 ? (double)(sh->end - t0) / 1e9 : 0; /* 0: every process died before its first one ended */
  printf("TLS_RESULT client=%s handshakes=%lu failed=%lu group=%s processes=%lu seconds=%.3f per_s=%.0f p50_us=%u p99_us=%u max_us=%u\n",
         label, ok, n - ok, ok ? group : "none", procs, secs, secs > 0 ? (double)ok / secs : 0,
         ok ? us[ok / 2] : 0, ok ? us[ok - 1 - ok / 100] : 0, top);
  return ok != n;
}
