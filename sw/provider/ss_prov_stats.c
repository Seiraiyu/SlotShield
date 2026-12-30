/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_prov_stats.c: see ss_prov_stats.h. */
#include "ss_prov_stats.h"

#include <fcntl.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

const char *const ss_stats_names[SS_N_COUNT] = {
#define X(id, name) name,
    SS_STATS_LIST(X)
#undef X
};

struct ss_prov_stats *ss_stats_open(const char *path) {
  const size_t len = sizeof(struct ss_prov_stats);
  struct ss_prov_stats *s = MAP_FAILED;
  struct stat st;
  int fd;
  if (!path[0]) {
    s = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
    if (s == MAP_FAILED) return NULL;
    s->magic = SS_STATS_MAGIC;
    return s;
  }
  fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0644);
  if (fd < 0) return NULL;
  if (flock(fd, LOCK_EX) == 0 && fstat(fd, &st) == 0 && S_ISREG(st.st_mode) &&
      ((st.st_size == 0 && ftruncate(fd, (off_t)len) == 0) || st.st_size == (off_t)len))
    s = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  if (s != MAP_FAILED) {
    if (st.st_size == 0) s->magic = SS_STATS_MAGIC;
    if (s->magic != SS_STATS_MAGIC) {
      munmap(s, len);
      s = MAP_FAILED;
    }
  }
  close(fd); /* and the lock; the mapping stays */
  return s == MAP_FAILED ? NULL : s;
}

const struct ss_prov_stats *ss_stats_read(const char *path) {
  const size_t len = sizeof(struct ss_prov_stats);
  struct ss_prov_stats *s = MAP_FAILED;
  struct stat st;
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) return NULL;
  if (fstat(fd, &st) == 0 && st.st_size == (off_t)len) s = mmap(NULL, len, PROT_READ, MAP_SHARED, fd, 0);
  close(fd);
  if (s == MAP_FAILED) return NULL;
  if (s->magic != SS_STATS_MAGIC) {
    munmap(s, len);
    return NULL;
  }
  return s;
}

void ss_stats_close(const struct ss_prov_stats *s) {
  if (s) munmap((void *)(uintptr_t)s, sizeof *s);
}
