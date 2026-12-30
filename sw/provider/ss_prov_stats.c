/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_prov_stats.c: see ss_prov_stats.h. */
#include "ss_prov_stats.h"

#include <errno.h>
#include <fcntl.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

const char *const ss_stats_names[SS_N_COUNT] = {
#define X(id, name) name,
    SS_STATS_LIST(X)
#undef X
};

/* The lock covers making the file, a few microseconds, and the kernel drops it when its holder dies. So
   a holder that keeps it for a second is stopped or isn't one of ours. Then the provider refuses its
   operations and says why; waiting on would hang the program that loads it, with no word at all. */
static int lock(int fd) {
  const struct timespec ms = {0, 1000000};
  for (int i = 0; i < 1000; i++) {
    if (flock(fd, LOCK_EX | LOCK_NB) == 0) return 1;
    if (errno != EWOULDBLOCK && errno != EINTR) return 0;
    nanosleep(&ms, NULL);
  }
  errno = ETIMEDOUT;
  return 0;
}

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
  if (!lock(fd)) {
    int why = errno;
    close(fd);
    errno = why;
    return NULL;
  }
  if (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) &&
      ((st.st_size == 0 && ftruncate(fd, (off_t)len) == 0) || st.st_size == (off_t)len))
    s = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  if (s != MAP_FAILED) {
    if (!s->magic) s->magic = SS_STATS_MAGIC; /* new, or its maker died before this line */
    if (s->magic != SS_STATS_MAGIC) {
      munmap(s, len);
      s = MAP_FAILED;
    }
  }
  flock(fd, LOCK_UN); /* close() wouldn't: the mapping keeps the open file, and so its lock, alive */
  close(fd);
  if (s != MAP_FAILED) return s;
  errno = EINVAL;
  return NULL;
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
