/* SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0 */
/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/*
 * ss_drv.h: the SlotShield driver's shared state (design 1765). One struct ssd per card, one
 * struct ssf per open file, one struct ssc per job from SUBMIT to REAP. Everything runs in process
 * context: the ioctls, the kernel thread and, in interrupt mode (plan 6.B), the MSI's threaded
 * handler. Locking:
 *  - d->sub (a mutex, taken before d->lock) covers the spare buffers, so one SUBMIT at a time
 *    copies requests, and completions don't wait for it (ss 7.C);
 *  - d->lock (a mutex) covers the ring core, d->files, d->wakes, d->dead, d->resting and every
 *    ssf's inflight and closed;
 *  - an ssf's qlock (a spinlock) covers its finished-jobs list.
 */
#ifndef SS_DRV_H
#define SS_DRV_H

#include <linux/interrupt.h>
#include <linux/kref.h>
#include <linux/ktime.h>
#include <linux/list.h>
#include <linux/miscdevice.h>
#include <linux/mutex.h>
#include <linux/pci.h>
#include <linux/spinlock.h>
#include <linux/wait.h>

#include "ss_ring.h"
#include "uapi/slotshield.h"

#define SS_SPARES 32		/* requests one SUBMIT copies before it posts them */

struct ssd {
	struct kref kref;		/* the PCI binding holds one, every open file one */
	struct pci_dev *pdev;
	void __iomem *bar;
	struct mutex lock;		/* see above */
	struct mutex sub;		/* the spares; before lock */
	u8 *spare[SS_SPARES];		/* H2C bounce buffers in no slot: SUBMIT fills them */
	u64 spare_bus[SS_SPARES];
	struct ss_ring ring;
	struct ss_ring_plat plat;
	struct ss_ring_mem mem;
	struct ss_ring_job *jobs;
	u64 bar0_id;
	int image;			/* SS_IMAGE_* */
	u8 dead;			/* removed or unreachable: no MMIO, no new jobs */
	struct list_head files;		/* open struct ssf */
	struct list_head wakes;		/* those with jobs finished: ss_wake_files() */
	wait_queue_head_t kick;		/* wakes the kernel thread when it rests */
	bool resting;			/* the kernel thread sleeps until a job goes in */
	struct task_struct *thread;
	int irq;			/* the MSI's Linux irq, or 0 in poll mode (plan 6.B) */
	u64 irqs;			/* MSIs handled, under lock */
	u64 resets_logged;		/* ring.st.resets when last logged, under lock */
	struct miscdevice misc;
	char name[24];
	int index;
	bool timing;			/* count into t: SS_IOC_DBG_TUNE only */
	struct ss_dbg_times t;		/* each field by its own path, so approximate */
};

struct ssf {
	struct ssd *d;
	struct list_head node;		/* in d->files until release */
	struct list_head wnode;		/* in d->wakes while a wake-up is due */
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

/*
 * Time counters (ss 7.C). Only a debug build's SS_IOC_DBG_TUNE turns them on; off, each costs one
 * untaken branch. ss_t0() is 0 when they are off.
 */
static inline u64 ss_t0(struct ssd *d)
{
	return READ_ONCE(d->timing) ? ktime_get_ns() : 0;
}

static inline void ss_t1(__u64 *sum, u64 t0)
{
	if (t0)
		*sum += ktime_get_ns() - t0;
}

static inline void ss_tn(struct ssd *d, __u64 *sum, u64 n)
{
	if (READ_ONCE(d->timing))
		*sum += n;
}

extern const struct file_operations ss_fops;
void ss_cdev_done(void *ctx, void *owner, void *priv, int err, const u8 *rsp, u32 len);
void ss_stop_card(struct ssd *d);
void ss_mark_dead(struct ssd *d);
void ss_free(struct kref *kref);
int ss_thread(void *arg);
irqreturn_t ss_irq_thread(int irq, void *arg);

#endif
