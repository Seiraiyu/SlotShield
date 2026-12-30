/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_lib.c: libslotshield's layer 1 (design 1765, "The library"): contexts, and the kernel
   backend over /dev/slotshield<N>'s ioctls (uapi/slotshield.h). */
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#include "ss_lib_int.h"

struct kb {
  int fd;
};

static uint64_t now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000000000u + (uint64_t)t.tv_nsec;
}

static int kb_info(void *b, struct ss_info *out) {
  return ioctl(((struct kb *)b)->fd, SS_IOC_INFO, out) ? -errno : 0;
}

static int kb_submit(void *b, const struct ss_job *jobs, unsigned n) {
  struct ss_submit s = {(uintptr_t)jobs, n, 0};
  int r = ioctl(((struct kb *)b)->fd, SS_IOC_SUBMIT, &s);
  return r < 0 ? -errno : r;
}

/* A signal doesn't restart a bounded wait, but only if its handler was installed without SA_RESTART.
   With it, the kernel restarts the ioctl with the full timeout and we never see EINTR. */
static int kb_reap(void *b, struct ss_cpl *out, unsigned max, unsigned min, uint64_t timeout_ns) {
  struct ss_reap r = {(uintptr_t)out, timeout_ns, max, min};
  const int bounded = timeout_ns && timeout_ns != SS_REAP_FOREVER;
  uint64_t start = bounded ? now_ns() : 0, gone;
  int n;
  for (;;) {
    n = ioctl(((struct kb *)b)->fd, SS_IOC_REAP, &r);
    if (n >= 0 || errno != EINTR) return n < 0 ? -errno : n;
    if (!bounded) continue;
    gone = now_ns() - start; /* a signal takes its time off the wait; past the end, one last look */
    r.timeout_ns = gone < timeout_ns ? timeout_ns - gone : 0;
  }
}

static int kb_fd(void *b) { return ((struct kb *)b)->fd; }

static void kb_close(void *b) {
  close(((struct kb *)b)->fd);
  free(b);
}

static const struct ss_backend kb_ops = {kb_info, kb_submit, kb_reap, kb_fd, kb_close};

ss_ctx *ss_open_backend(const struct ss_backend *ops, void *b) {
  ss_ctx *c = calloc(1, sizeof *c);
  if (!c) return NULL;
  c->ops = ops;
  c->b = b;
  c->next_tag = 1;
  ss_set_wait(c, SS_SLOT_WAIT_NS, SS_ANSWER_WAIT_NS);
  return c;
}

ss_ctx *ss_open(const char *path) {
  struct kb *k = malloc(sizeof *k);
  struct ss_info i;
  ss_ctx *c;
  int e;
  if (!k) {
    errno = ENOMEM;
    return NULL;
  }
  k->fd = open(path ? path : SS_DEFAULT_DEV, O_RDWR | O_CLOEXEC);
  if (k->fd < 0) {
    e = errno;
    free(k);
    errno = e;
    return NULL;
  }
  if (!(c = ss_open_backend(&kb_ops, k))) {
    kb_close(k);
    errno = ENOMEM;
    return NULL;
  }
  e = ss_info(c, &i);
  if (e || i.uapi_version != SS_UAPI_VERSION) {
    ss_close(c);
    errno = e ? -e : EPROTO;
    return NULL;
  }
  return c;
}

void ss_close(ss_ctx *c) {
  if (!c) return;
  c->ops->close(c->b);
  free(c);
}

void ss_set_wait(ss_ctx *c, uint64_t slot_ns, uint64_t answer_ns) {
  c->slot_wait_ns = slot_ns;
  c->answer_wait_ns = answer_ns;
}

int ss_info(ss_ctx *c, struct ss_info *out) { return c->ops->info(c->b, out); }

int ss_submit(ss_ctx *c, const struct ss_job *jobs, unsigned n) {
  if (c->broken) return -EIO; /* a failed batch left jobs whose out buffers are freed: close it */
  if (n == 0 || n > SS_MAX_BATCH) return -EINVAL;
  return c->ops->submit(c->b, jobs, n);
}

int ss_reap(ss_ctx *c, struct ss_cpl *out, unsigned max, unsigned min, uint64_t timeout_ns) {
  if (c->broken) return -EIO;
  if (max == 0 || max > SS_MAX_BATCH || min > max) return -EINVAL;
  return c->ops->reap(c->b, out, max, min, timeout_ns);
}

int ss_fd(ss_ctx *c) { return c->ops->fd(c->b); }
