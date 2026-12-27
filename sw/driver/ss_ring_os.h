/* SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0 */
/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/*
 * ss_ring_os.h: what the ring core needs from where it runs (design 1765, "The ring core"):
 * fixed-width types and errno values, a load of a status word the card writes, DMA read and write
 * barriers, and a wipe the compiler can't drop. In the kernel these are the kernel's own. In
 * userspace (the unit tests and the fake backend, x86-64 only) they are C11 atomics and
 * explicit_bzero(); build with -D_DEFAULT_SOURCE.
 */
#ifndef SS_RING_OS_H
#define SS_RING_OS_H

#ifdef __KERNEL__
#include <linux/compiler.h>
#include <linux/errno.h>
#include <linux/string.h>
#include <linux/types.h>
#include <asm/barrier.h>
#include <asm/byteorder.h>

static inline u32 ss_ld32(const u8 *p)
{
	return le32_to_cpu(READ_ONCE(*(const __le32 *)p));
}

#define ss_rmb() dma_rmb()
#define ss_wmb() dma_wmb()
#define ss_wipe(p, n) memzero_explicit((p), (n))
#else
#include <errno.h>
#include <string.h>

#include "ss_ktypes.h"

static inline u32 ss_ld32(const u8 *p)
{
	return __atomic_load_n((const u32 *)(const void *)p, __ATOMIC_ACQUIRE);
}

#define ss_rmb() __atomic_thread_fence(__ATOMIC_ACQUIRE)
#define ss_wmb() __atomic_thread_fence(__ATOMIC_RELEASE)
#define ss_wipe(p, n) explicit_bzero((p), (n))
#endif

#endif
