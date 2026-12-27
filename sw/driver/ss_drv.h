/* SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0 */
/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/*
 * ss_drv.h: the SlotShield driver's shared state (design 1765). One struct ssd per card, one
 * struct ssf per open file, one struct ssc per job from SUBMIT to REAP. Locking: d->lock (a mutex)
 * covers the ring core, d->files, d->dead and every ssf's inflight and closed; an ssf's qlock (a
 * spinlock) covers its finished-jobs list. Everything runs in process context: the ioctls and the
 * poll thread.
 */
#ifndef SS_DRV_H
#define SS_DRV_H

#include <linux/kref.h>
#include <linux/list.h>
#include <linux/miscdevice.h>
#include <linux/mutex.h>
#include <linux/pci.h>
#include <linux/spinlock.h>
#include <linux/wait.h>

#include "ss_ring.h"

struct ssd {
	struct kref kref;		/* the PCI binding holds one, every open file one */
	struct pci_dev *pdev;
	void __iomem *bar;
	struct mutex lock;		/* the ring core, files, dead, every ssf's inflight and closed */
	struct ss_ring ring;
	struct ss_ring_plat plat;
	struct ss_ring_mem mem;
	struct ss_ring_job *jobs;
	u64 bar0_id;
	int image;			/* SS_IMAGE_* */
	u8 dead;			/* removed or unreachable: no MMIO, no new jobs */
	struct list_head files;		/* open struct ssf */
	wait_queue_head_t kick;		/* wakes the poll thread when jobs go in */
	struct task_struct *thread;
	struct miscdevice misc;
	char name[24];
	int index;
};

struct ssf {
	struct ssd *d;
	struct list_head node;		/* in d->files until release */
	spinlock_t qlock;		/* covers done and ndone */
	struct list_head done;		/* struct ssc, oldest first */
	unsigned int ndone;
	wait_queue_head_t wq;
	unsigned int inflight;		/* jobs on the card */
	u8 closed;			/* released while jobs were in flight: freed by the last */
};

struct ssc {
	struct list_head node;
	u64 user_tag;
	u64 out;			/* the caller's response buffer */
	u32 out_len;			/* capped at SS_MAX_JOB_BYTES */
	s32 err;			/* 0 or a positive errno, as struct ss_cpl carries it */
	u32 len;
	u8 data[];			/* out_len bytes */
};

extern const struct file_operations ss_fops;
void ss_done(void *ctx, void *owner, void *priv, int err, const u8 *rsp, u32 len);
void ss_mark_dead(struct ssd *d);
void ss_free(struct kref *kref);
int ss_thread(void *arg);

#endif
