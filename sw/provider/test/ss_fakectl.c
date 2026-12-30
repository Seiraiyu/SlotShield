/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss-fakectl: the fake card's knobs and counts for shell tests (plan 8.B). Every process that has the
   same file in SS_FAKE_CTL uses them, as every process shares one real card.
     ss-fakectl <file> new                  a fresh file, every knob at 0
     ss-fakectl <file> set <knob> <value>   one of the names below
     ss-fakectl <file> info                 the driver's counters, worded as `slotshield-tool info` does
     ss-fakectl <file> visit <n>            n encaps jobs from a process that isn't the server's */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#include "ss_prov.h"
#include "ss_prov_open_fake.h"
#include "ss_prov_selftest.h"

static int set(struct ss_fake_ctl *c, const char *name, int v) {
  const struct {
    const char *name;
    _Atomic int *at;
  } k[] = {{"open_err", &c->open_err}, {"loopback", &c->loopback}, {"mode", &c->mode}, {"losses", &c->losses},
           {"op_err", &c->op_err}, {"op_err_n", &c->op_err_n}, {"garble_n", &c->garble_n}, {"corrupt_n", &c->corrupt_n}};
  for (size_t i = 0; i < sizeof k / sizeof *k; i++)
    if (!strcmp(name, k[i].name)) {
      atomic_store(k[i].at, v);
      return 0;
    }
  fprintf(stderr, "ss-fakectl: no knob %s\n", name);
  return 2;
}

static int visit(const char *file, int n) {
  uint8_t c[SS_CT_BYTES], k[SS_KEY_BYTES];
  ss_ctx *x;
  if (setenv("SS_FAKE_CTL", file, 1) || !(x = ss_prov_open(""))) return 1;
  while (n-- > 0)
    if (ss_mlkem768_encaps(x, ss_selftest_ek, ss_selftest_m, c, k) != SS_OK) return 1;
  ss_close(x);
  return 0;
}

int main(int argc, char **argv) {
  struct ss_fake_ctl *c;
  int fd, make = argc == 3 && !strcmp(argv[2], "new");
  if (argc < 3) return 2;
  fd = open(argv[1], O_RDWR | (make ? O_CREAT | O_TRUNC : 0), 0600);
  if (fd < 0 || (make && ftruncate(fd, sizeof *c))) {
    fprintf(stderr, "ss-fakectl: %s: %s\n", argv[1], strerror(errno));
    return 1;
  }
  if (make) return 0;
  c = mmap(NULL, sizeof *c, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  if (c == MAP_FAILED) return 1;
  if (argc == 5 && !strcmp(argv[2], "set")) return set(c, argv[3], atoi(argv[4]));
  if (argc == 4 && !strcmp(argv[2], "visit")) return visit(argv[1], atoi(argv[3]));
  if (argc == 3 && !strcmp(argv[2], "info")) {
    int over = c->done + c->lost, jobs = c->jobs;
    printf("the fake card, inflight %d\nsubmitted %d, completed %d, timeouts %d, resets %d\n", jobs - over, jobs, c->done,
           c->timeouts, c->resets);
    return 0;
  }
  return 2;
}
