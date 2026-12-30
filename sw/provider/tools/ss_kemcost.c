/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss-kemcost: what one ML-KEM-768 encapsulation costs this host's CPU (design 1829, "Host CPU time per
   encaps"; plan 8.C). P processes do N encapsulations each through OpenSSL, set up by OPENSSL_CONF as a
   server's is, with no TLS around them. One is what TLS does with a client's share: read the public
   key in, then encapsulate.
     ss-kemcost -e <provider that must do it> [-n N] [-P P] [-s plain|restart]
   Last line: KEMCOST_RESULT, every time in ns of CPU per encapsulation:
     user_ns, sys_ns   the processes' own
     thread_ns         the driver's completion thread and its interrupt thread, which no process's
                       figures include (/proc/<pid>/schedstat)
     host_ns           the three together: what offloading costs
     busy_ns, idle_ns  the cross-check: the whole machine's busy time (/proc/stat), and the same for a pause
                       just as long after it. The hard interrupt is only in here. So is everything else
                       that runs on a shared host, so look at it only when idle_ns is small
     ghz, cycles       the clock from a chain of multiplications just before and after, and host_ns in
                       cycles. Meaningful only for one process that is pinned to one performance core
     p50_us, max_us    wall time of single ones
   -s sends each process a signal every 10 ms, with a handler installed with or without SA_RESTART: a held
   card (slotshield-tool hold) then shows in max_us how long the provider's time limit really is. */
#include <dirent.h>
#include <errno.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <openssl/core_names.h>
#include <openssl/err.h>
#include <openssl/evp.h>
#include <openssl/provider.h>

#define EK 1184u
#define CT 1088u
#define SS 32u

struct proc {
  uint64_t user, sys, end; /* ns */
  unsigned long ok;
  double ghz;
};

static uint64_t ns_of(clockid_t c) {
  struct timespec t;
  clock_gettime(c, &t);
  return (uint64_t)t.tv_sec * 1000000000u + (uint64_t)t.tv_nsec;
}
static uint64_t tv_ns(struct timeval t) { return (uint64_t)t.tv_sec * 1000000000u + (uint64_t)t.tv_usec * 1000u; }

/* Each of these multiplications needs the one before it, and one takes 3 cycles, so 30 million take 90
   million cycles. 3 is uops.info's measurement for "IMUL R64, R64" with the same register twice, on Intel's
   performance cores (Arrow Lake-P included, where two different registers take 4) and on AMD's Zen.
   Efficiency cores need 4 or 5, so pin the process to a performance core. CPU time, not wall time: a
   neighbour that takes the core for a while doesn't count. */
static double ghz(void) {
  uint64_t x = 3, t = ns_of(CLOCK_THREAD_CPUTIME_ID);
  for (int i = 0; i < 3000000; i++)
    __asm__ volatile("imul %0,%0\n imul %0,%0\n imul %0,%0\n imul %0,%0\n imul %0,%0\n"
                     "imul %0,%0\n imul %0,%0\n imul %0,%0\n imul %0,%0\n imul %0,%0\n" : "+r"(x) : : "cc");
  return 90e6 / (double)(ns_of(CLOCK_THREAD_CPUTIME_ID) - t);
}

/* CPU time so far of the driver's threads: "slotshield0" and "irq/<n>-slotshi", cut at 15 letters */
static uint64_t threads(int *n) {
  DIR *d = opendir("/proc");
  struct dirent *e;
  uint64_t sum = 0;
  *n = 0;
  while (d && (e = readdir(d))) {
    char path[300], comm[32] = "";
    unsigned long long run = 0;
    FILE *f;
    if (e->d_name[0] < '0' || e->d_name[0] > '9') continue;
    snprintf(path, sizeof path, "/proc/%s/comm", e->d_name);
    if (!(f = fopen(path, "r"))) continue;
    if (!fgets(comm, sizeof comm, f)) comm[0] = 0;
    fclose(f);
    if (strcmp(comm, "slotshield0\n") && !(strncmp(comm, "irq/", 4) == 0 && strstr(comm, "-slots"))) continue;
    snprintf(path, sizeof path, "/proc/%s/schedstat", e->d_name);
    if (!(f = fopen(path, "r"))) continue;
    if (fscanf(f, "%llu", &run) == 1) sum += run, ++*n;
    fclose(f);
  }
  if (d) closedir(d);
  return sum;
}

/* The whole machine's busy time so far, in ns: everything but idle and iowait */
static uint64_t busy(void) {
  unsigned long long v[8] = {0};
  FILE *f = fopen("/proc/stat", "r");
  int got = f ? fscanf(f, "cpu %llu %llu %llu %llu %llu %llu %llu %llu", v, v + 1, v + 2, v + 3, v + 4, v + 5, v + 6, v + 7) : 0;
  if (f) fclose(f);
  if (got != 8) return 0;
  return (v[0] + v[1] + v[2] + v[5] + v[6] + v[7]) * (1000000000u / (unsigned long)sysconf(_SC_CLK_TCK));
}

static void on_signal(int s) { (void)s; }

static int encaps(const uint8_t *ek, const char *want, uint8_t *ct, uint8_t *ss) {
  size_t cl = CT, sl = SS;
  EVP_PKEY *k = EVP_PKEY_new_raw_public_key_ex(NULL, "ML-KEM-768", NULL, ek, EK);
  EVP_PKEY_CTX *c = k ? EVP_PKEY_CTX_new_from_pkey(NULL, k, NULL) : NULL;
  int ok = c && EVP_PKEY_encapsulate_init(c, NULL) > 0 && EVP_PKEY_encapsulate(c, ct, &cl, ss, &sl) > 0 && cl == CT && sl == SS;
  if (ok && want) { /* OpenSSL goes on without a provider that it couldn't load */
    const char *by = OSSL_PROVIDER_get0_name(EVP_PKEY_get0_provider(k));
    if (strcmp(by, want)) {
      fprintf(stderr, "ss-kemcost: %s does the work, not %s\n", by, want);
      ok = 0;
    }
  }
  EVP_PKEY_CTX_free(c);
  EVP_PKEY_free(k);
  return ok;
}

static int by_time(const void *a, const void *b) {
  uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b;
  return (x > y) - (x < y);
}

static int one(struct proc *me, uint32_t *us, unsigned long n, const char *want, const char *sig, int ready, int go) {
  uint8_t ek[EK], ct[CT], ss[SS], back[SS];
  size_t el = EK, bl = SS;
  struct rusage a, b;
  double g;
  char x;
  EVP_PKEY *k = EVP_PKEY_Q_keygen(NULL, NULL, "ML-KEM-768");
  EVP_PKEY_CTX *d;
  if (!k || EVP_PKEY_get_raw_public_key(k, ek, &el) <= 0 || !encaps(ek, want, ct, ss)) return 2;
  g = ghz();
  if (write(ready, "r", 1) != 1) return 2;
  close(ready);
  if (read(go, &x, 1) != 0) return 2;
  if (sig) {
    const struct itimerval every = {{0, 10000}, {0, 10000}};
    struct sigaction h = {.sa_handler = on_signal, .sa_flags = strcmp(sig, "restart") ? 0 : SA_RESTART};
    if (sigaction(SIGALRM, &h, NULL) || setitimer(ITIMER_REAL, &every, NULL)) return 2;
  }
  getrusage(RUSAGE_SELF, &a);
  for (unsigned long i = 0; i < n; i++) {
    uint64_t t = ns_of(CLOCK_MONOTONIC);
    if (!encaps(ek, NULL, ct, ss)) {
      if (me->ok == i) ERR_print_errors_fp(stderr); /* the first failure says why */
      ERR_clear_error();
      us[i] = (uint32_t)((ns_of(CLOCK_MONOTONIC) - t) / 1000u) + 1;
      continue;
    }
    us[i] = (uint32_t)((ns_of(CLOCK_MONOTONIC) - t) / 1000u) + 1;
    me->ok++;
  }
  getrusage(RUSAGE_SELF, &b);
  me->end = ns_of(CLOCK_MONOTONIC);
  me->user = tv_ns(b.ru_utime) - tv_ns(a.ru_utime);
  me->sys = tv_ns(b.ru_stime) - tv_ns(a.ru_stime);
  me->ghz = (g + ghz()) / 2;
  /* the last answer opens with the private key, so what was timed was ML-KEM */
  if (me->ok != n) return 1;
  d = EVP_PKEY_CTX_new_from_pkey(NULL, k, NULL);
  if (!d || EVP_PKEY_decapsulate_init(d, NULL) <= 0 || EVP_PKEY_decapsulate(d, back, &bl, ct, CT) <= 0 || memcmp(back, ss, SS)) return 1;
  EVP_PKEY_CTX_free(d);
  EVP_PKEY_free(k);
  return 0;
}

int main(int argc, char **argv) {
  unsigned long n = 1000, procs = 1, ok = 0;
  const char *want = NULL, *sig = NULL;
  uint64_t t0, end = 0, u = 0, s = 0, th, bz, idle, wall;
  struct proc *p;
  uint32_t *us;
  double g = 0, per, host;
  int o, bad = 0, st, nth, ready[2], go[2];
  pid_t self = getpid();
  char x;
  while ((o = getopt(argc, argv, "e:n:P:s:")) != -1) switch (o) {
      case 'e': want = optarg; break;
      case 'n': n = strtoul(optarg, NULL, 10); break;
      case 'P': procs = strtoul(optarg, NULL, 10); break;
      case 's': sig = optarg; break;
      default: want = NULL, optind = argc + 1;
    }
  if (!want || optind != argc || !n || n > 10000000 || !procs || procs > 256 || (sig && strcmp(sig, "plain") && strcmp(sig, "restart"))) {
    fprintf(stderr, "usage: ss-kemcost -e <provider that must do it> [-n each] [-P processes] [-s plain|restart]\n");
    return 2;
  }
  p = mmap(NULL, procs * sizeof *p, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
  us = mmap(NULL, procs * n * sizeof *us, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS | MAP_POPULATE, -1, 0);
  if (p == MAP_FAILED || us == MAP_FAILED || pipe(ready) || pipe(go)) return 2;
  for (unsigned long i = 0; i < procs; i++) {
    pid_t pid = fork();
    if (pid < 0) return 2; /* the others die with us */
    if (pid == 0) {
      if (prctl(PR_SET_PDEATHSIG, SIGKILL) || getppid() != self) _exit(2);
      close(go[1]);
      _exit(one(p + i, us + i * n, n, want, sig, ready[1], go[0]));
    }
  }
  close(ready[1]);
  for (unsigned long i = 0; i < procs; i++)
    if (read(ready[0], &x, 1) != 1) {
      fprintf(stderr, "ss-kemcost: a process didn't get ready\n");
      return 2;
    }
  th = threads(&nth);
  bz = busy();
  t0 = ns_of(CLOCK_MONOTONIC);
  close(go[1]);
  while (wait(&st) > 0) bad |= !WIFEXITED(st) || WEXITSTATUS(st) != 0;
  bz = busy() - bz;
  th = threads(&nth) - th;
  wall = ns_of(CLOCK_MONOTONIC) - t0;
  idle = busy();
  if (!sig) nanosleep(&(struct timespec){(time_t)(wall / 1000000000u), (long)(wall % 1000000000u)}, NULL);
  idle = busy() - idle;
  for (unsigned long i = 0; i < procs; i++) {
    ok += p[i].ok, u += p[i].user, s += p[i].sys, g += p[i].ghz / (double)procs;
    if (p[i].end > end) end = p[i].end;
  }
  if (end <= t0) end = t0 + 1; /* no process lived to its end */
  qsort(us, procs * n, sizeof *us, by_time);
  per = ok ? (double)ok : 1;
  host = (double)(u + s + th) / per;
  printf("KEMCOST_RESULT provider=%s processes=%lu ok=%lu failed=%lu seconds=%.3f per_s=%.0f user_ns=%.0f sys_ns=%.0f threads=%d "
         "thread_ns=%.0f host_ns=%.0f busy_ns=%.0f idle_ns=%.0f ghz=%.3f cycles=%.0f p50_us=%u p99_us=%u max_us=%u signals=%s\n",
         want, procs, ok, procs * n - ok, (double)(end - t0) / 1e9, (double)ok * 1e9 / (double)(end - t0), (double)u / per,
         (double)s / per, nth, (double)th / per, host, (double)bz / per, (double)idle / per, g, host * g, us[procs * n / 2],
         us[procs * n - 1 - procs * n / 100], us[procs * n - 1], sig ? sig : "none");
  return bad || ok != procs * n;
}
