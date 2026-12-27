/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ssdma_vfio.h: the card through Linux VFIO (design 1670, "Host access on bc2"): BAR0 mapped into
   the process, a DMA arena mapped through the IOMMU at a chosen IOVA, bus mastering on. The card
   can reach only the arena; anything else is an IOMMU fault and an AXI error response. */
#ifndef SSDMA_VFIO_H
#define SSDMA_VFIO_H

#include <stddef.h>
#include <stdint.h>

#include "ssdma.h"

struct ssdma_vfio {
  int container, group, device;
  void *bar;
  void *arena;
  size_t arena_len;
  uint64_t iova;
  int mapped;
  int efd; /* the MSI's eventfd (plan 6.B), -1 until ssdma_vfio_irq_on */
};

/* group_path is /dev/vfio/<n> (ss-pcie-helper bind prints n), bdf the device's PCI address. */
int ssdma_vfio_open(struct ssdma_vfio *v, struct ssdma_dev *d, const char *group_path, const char *bdf,
                    size_t arena_len, uint64_t iova);
void ssdma_vfio_close(struct ssdma_vfio *v);
/* plan 6.B: the card's one MSI vector as an eventfd (VFIO_DEVICE_SET_IRQS); sets d->irq_wait */
int ssdma_vfio_irq_on(struct ssdma_vfio *v, struct ssdma_dev *d);

#endif
