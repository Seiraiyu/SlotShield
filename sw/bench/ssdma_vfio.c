/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ssdma_vfio.c: see ssdma_vfio.h. The calls follow the kernel's VFIO documentation
   (Documentation/driver-api/vfio.rst, "VFIO Usage Example"): container, group, IOMMU type 1 v2,
   device, region info, DMA map. */
#define _GNU_SOURCE
#include "ssdma_vfio.h"

#include <errno.h>
#include <fcntl.h>
#include <linux/vfio.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <unistd.h>

#define BAR_LEN 4096u

static uint64_t vf_rd(void *ctx, uint32_t off) {
  struct ssdma_vfio *v = ctx;
  return *(volatile uint64_t *)(void *)((uint8_t *)v->bar + off);
}

static void vf_wr(void *ctx, uint32_t off, uint64_t val) {
  struct ssdma_vfio *v = ctx;
  *(volatile uint64_t *)(void *)((uint8_t *)v->bar + off) = val;
}

#define FAIL(...)                                      \
  do {                                                 \
    fprintf(stderr, "ssdma-loop: vfio: " __VA_ARGS__); \
    fputc('\n', stderr);                               \
    ssdma_vfio_close(v);                               \
    return -1;                                         \
  } while (0)

int ssdma_vfio_open(struct ssdma_vfio *v, struct ssdma_dev *d, const char *group_path, const char *bdf,
                    size_t arena_len, uint64_t iova) {
  struct vfio_group_status gs = { .argsz = sizeof gs };
  struct vfio_region_info bar = { .argsz = sizeof bar, .index = VFIO_PCI_BAR0_REGION_INDEX };
  struct vfio_region_info cfg = { .argsz = sizeof cfg, .index = VFIO_PCI_CONFIG_REGION_INDEX };
  struct vfio_iommu_type1_dma_map map = { .argsz = sizeof map };
  struct rlimit rl;
  uint16_t cmd;

  memset(v, 0, sizeof *v);
  v->container = v->group = v->device = -1;
  v->bar = v->arena = MAP_FAILED;
  if (getrlimit(RLIMIT_MEMLOCK, &rl) == 0 && rl.rlim_cur != RLIM_INFINITY && rl.rlim_cur < arena_len)
    FAIL("RLIMIT_MEMLOCK is %llu bytes and the arena %zu: VFIO pins the arena, so raise this user's "
         "memlock limit (sw/bench/README.md)",
         (unsigned long long)rl.rlim_cur, arena_len);
  if ((v->container = open("/dev/vfio/vfio", O_RDWR)) < 0) FAIL("open /dev/vfio/vfio: %s", strerror(errno));
  if (ioctl(v->container, VFIO_GET_API_VERSION) != VFIO_API_VERSION) FAIL("unexpected VFIO API version");
  if (ioctl(v->container, VFIO_CHECK_EXTENSION, VFIO_TYPE1v2_IOMMU) <= 0) FAIL("no type 1 v2 IOMMU: is the IOMMU on?");
  if ((v->group = open(group_path, O_RDWR)) < 0) FAIL("open %s: %s", group_path, strerror(errno));
  if (ioctl(v->group, VFIO_GROUP_GET_STATUS, &gs) < 0 || !(gs.flags & VFIO_GROUP_FLAGS_VIABLE))
    FAIL("%s is not viable: every device in the group must be bound to vfio-pci", group_path);
  if (ioctl(v->group, VFIO_GROUP_SET_CONTAINER, &v->container) < 0) FAIL("VFIO_GROUP_SET_CONTAINER: %s", strerror(errno));
  if (ioctl(v->container, VFIO_SET_IOMMU, VFIO_TYPE1v2_IOMMU) < 0) FAIL("VFIO_SET_IOMMU: %s", strerror(errno));
  if ((v->device = ioctl(v->group, VFIO_GROUP_GET_DEVICE_FD, bdf)) < 0)
    FAIL("no device %s in %s: %s", bdf, group_path, strerror(errno));
  if (ioctl(v->device, VFIO_DEVICE_GET_REGION_INFO, &bar) < 0 || bar.size < BAR_LEN ||
      !(bar.flags & VFIO_REGION_INFO_FLAG_MMAP))
    FAIL("BAR0 is not a mappable region of at least 4 KiB");
  v->bar = mmap(NULL, BAR_LEN, PROT_READ | PROT_WRITE, MAP_SHARED, v->device, (off_t)bar.offset);
  if (v->bar == MAP_FAILED) FAIL("mmap BAR0: %s", strerror(errno));
  /* Memory space and bus mastering on: the PCI command register (config offset 4), bits 1 and 2. */
  if (ioctl(v->device, VFIO_DEVICE_GET_REGION_INFO, &cfg) < 0 ||
      pread(v->device, &cmd, sizeof cmd, (off_t)cfg.offset + 4) != (ssize_t)sizeof cmd)
    FAIL("reading the PCI command register: %s", strerror(errno));
  cmd |= 0x6;
  if (pwrite(v->device, &cmd, sizeof cmd, (off_t)cfg.offset + 4) != (ssize_t)sizeof cmd)
    FAIL("enabling bus mastering: %s", strerror(errno));
  v->arena = mmap(NULL, arena_len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_POPULATE, -1, 0);
  if (v->arena == MAP_FAILED) FAIL("mmap the %zu-byte arena: %s", arena_len, strerror(errno));
  v->arena_len = arena_len;
  map.flags = VFIO_DMA_MAP_FLAG_READ | VFIO_DMA_MAP_FLAG_WRITE;
  map.vaddr = (uint64_t)(uintptr_t)v->arena;
  map.iova = iova;
  map.size = arena_len;
  if (ioctl(v->container, VFIO_IOMMU_MAP_DMA, &map) < 0)
    FAIL("VFIO_IOMMU_MAP_DMA at IOVA 0x%llx: %s", (unsigned long long)iova, strerror(errno));
  v->mapped = 1;
  v->iova = iova;
  d->ctx = v;
  d->rd = vf_rd;
  d->wr = vf_wr;
  d->arena = v->arena;
  d->arena_iova = iova;
  d->arena_len = arena_len;
  return 0;
}

void ssdma_vfio_close(struct ssdma_vfio *v) {
  if (v->mapped) {
    struct vfio_iommu_type1_dma_unmap u = { .argsz = sizeof u, .iova = v->iova, .size = v->arena_len };
    ioctl(v->container, VFIO_IOMMU_UNMAP_DMA, &u);
    v->mapped = 0;
  }
  if (v->arena != MAP_FAILED) munmap(v->arena, v->arena_len);
  if (v->bar != MAP_FAILED) munmap(v->bar, BAR_LEN);
  if (v->device >= 0) close(v->device);
  if (v->group >= 0) close(v->group);
  if (v->container >= 0) close(v->container);
  v->arena = v->bar = MAP_FAILED;
  v->device = v->group = v->container = -1;
}
