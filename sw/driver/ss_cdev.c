// SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0
// SPDX-FileCopyrightText: 2026 The SlotShield authors
/*
 * ss_cdev.c: /dev/slotshield<N> (design 1765, "The char device and its UAPI"), the ring core's
 * done() callback, the MSI's threaded handler (interrupt mode, plan 6.B), and the kernel thread
 * that reaps while jobs are in flight: every poll_us in poll mode, every 10 ms in interrupt mode as
 * a watchdog for deadlines and lost MSIs. In interrupt mode it keeps ticking for a second after the
 * last job, so that a SUBMIT doesn't have to wake it (ss 7.C). A job's struct ssc is allocated at
 * SUBMIT, so completing it never allocates; it carries the response from done() to REAP, and
 * ss_job_free() wipes the response before it frees it.
 */
#include <linux/delay.h>
#include <linux/fs.h>
#include <linux/kthread.h>
#include <linux/module.h>
#include <linux/poll.h>
#include <linux/slab.h>
#include <linux/uaccess.h>

#include "ss_drv.h"
#include "ssdma_regs.h"
#include "uapi/slotshield.h"

static unsigned int poll_us = 5;
module_param(poll_us, uint, 0444);
MODULE_PARM_DESC(poll_us,
		 "poll mode: microseconds between reaps while jobs are in flight (default 5)");

/*
 * Under d->lock: ss_ring_shutdown(), and an error line if the card didn't finish its soft reset,
 * here or in a recovery before. That line is the operator's cue to reprogram the card before the
 * next load (plan 6.D Task 20); run-driver.sh looks for it.
 */
void ss_stop_card(struct ssd *d)
{
	int rc = ss_ring_shutdown(&d->ring, -ENODEV);

	if (rc)
		dev_err(&d->pdev->dev,
			"the card did not come back from its soft reset (%d), STATUS %llx; reprogram it before loading the driver again\n",
			rc, d->plat.rd(d, SSDMA_OFF_R_STATUS));
}

/* Wipes the response, not the whole slab object as kfree_sensitive() would (ss 7.C), and frees */
static void ss_job_free(struct ssc *c)
{
	memzero_explicit(c->data, min(c->len, c->out_len));
	kfree(c);
}

/*
 * Under d->lock, after every call that may have run ss_cdev_done(): one wake-up for each file with
 * jobs finished, however many (ss 7.C).
 */
static void ss_wake_files(struct ssd *d)
{
	struct ssf *f, *t;

	list_for_each_entry_safe(f, t, &d->wakes, wnode) {
		list_del_init(&f->wnode);
		wake_up_interruptible(&f->wq);
	}
}

/*
 * Under d->lock: the card stops, its DMA ends, every job in flight fails ENODEV, every waiter
 * wakes. It sleeps, so call it only from process context (the thread, the MSI's thread, an
 * ioctl, remove).
 */
void ss_mark_dead(struct ssd *d)
{
	struct ssf *f;

	if (d->dead)
		return;
	ss_stop_card(d);
	WRITE_ONCE(d->dead, 1);
	list_for_each_entry(f, &d->files, node)
		wake_up_interruptible(&f->wq);
}

/*
 * Under d->lock, after anything that may have recovered the ring: says so in the kernel log (plan
 * 6.D). Rate-limited: a card that resets in a loop must not flood it; SS_IOC_INFO has the counts.
 */
static void ss_log_reset(struct ssd *d)
{
	const struct ss_ring_stats *st = &d->ring.st;

	if (st->resets == d->resets_logged)
		return;
	d->resets_logged = st->resets;
	dev_warn_ratelimited(&d->pdev->dev,
			     "card soft-reset: %llu resets, %llu ring errors, %llu timeouts, %llu mid-answer\n",
			     st->resets, st->ring_errors, st->timeouts, st->mid_answer);
}

/* The ring core's done(), under d->lock */
void ss_cdev_done(void *ctx, void *owner, void *priv, int err, const u8 *rsp, u32 len)
{
	struct ssf *f = owner;
	struct ssc *c = priv;

	c->len = len;
	c->err = -err;
	if (!err) {
		memcpy(c->data, rsp, min(len, c->out_len));
		if (len > c->out_len)
			c->err = EMSGSIZE;
	}
	f->inflight--;
	if (f->closed) {
		ss_job_free(c);
		if (!f->inflight)
			kfree(f);
		return;
	}
	spin_lock(&f->qlock);
	list_add_tail(&c->node, &f->done);
	WRITE_ONCE(f->ndone, f->ndone + 1);
	spin_unlock(&f->qlock);
	if (list_empty(&f->wnode))
		list_add_tail(&f->wnode, &f->d->wakes);
}

/* The MSI's work, in its thread (request_threaded_irq with no hard handler) */
irqreturn_t ss_irq_thread(int irq, void *arg)
{
	struct ssd *d = arg;
	u64 t = ss_t0(d);

	mutex_lock(&d->lock);
	ss_t1(&d->t.irq_wait_ns, t);
	d->irqs++;
	if (!d->dead && ss_ring_irq(&d->ring) < 0) {
		dev_err(&d->pdev->dev,
			"the card stopped answering; jobs fail with ENODEV\n");
		ss_mark_dead(d);
	}
	ss_log_reset(d);
	ss_wake_files(d);
	ss_t1(&d->t.irq_ns, t);
	ss_tn(d, &d->t.irqs, 1);
	mutex_unlock(&d->lock);
	return IRQ_HANDLED;
}

#define SS_TICK_MS 10		/* interrupt mode: the watchdog's period */
#define SS_REST_TICKS 100	/* and the ticks without a job before it rests */

/*
 * Interrupt mode, while the counters run: the kernel thread found got finished jobs. That is normal
 * while an interrupt is on its way; IRQ_PEND's completion bit is then still set. With the bit clear
 * nothing would have announced them: the handler cleared it before their statuses reached memory,
 * which PF_PCIE allows (it answers a status write before it sends it, and sends register reads'
 * completions first: DS50003188K, 1.4.2 and 1.4.2.1). At most got; a job is late by up to a tick.
 */
static void ss_count_watchdog(struct ssd *d, int got)
{
	if (!READ_ONCE(d->timing))
		return;
	d->t.wd_jobs += got;
	if (!(d->plat.rd(d, SSDMA_OFF_R_IRQ_PEND) & SSDMA_IRQ_C2H))
		d->t.wd_missed += got;
}

int ss_thread(void *arg)
{
	struct ssd *d = arg;
	unsigned int quiet = 0;
	u64 seen = 0;

	while (!kthread_should_stop()) {
		bool rest, idle;
		int got;

		mutex_lock(&d->lock);
		got = d->dead ? 0 : ss_ring_reap(&d->ring);
		if (got > 0 && d->irq)
			ss_count_watchdog(d, got);
		if (got < 0) {
			dev_err(&d->pdev->dev,
				"the card stopped answering; jobs fail with ENODEV\n");
			ss_mark_dead(d);
		}
		ss_log_reset(d);
		ss_wake_files(d);
		ss_tn(d, &d->t.ticks, 1);
		idle = ss_ring_idle(&d->ring);
		if (!idle || d->ring.st.submitted != seen)
			quiet = 0;
		else
			quiet++;
		seen = d->ring.st.submitted;
		rest = d->dead || (d->irq ? quiet >= SS_REST_TICKS : idle);
		d->resting = rest;
		mutex_unlock(&d->lock);
		if (rest)
			wait_event_idle(d->kick, kthread_should_stop() || !READ_ONCE(d->resting));
		else if (d->irq)
			wait_event_idle_timeout(d->kick, kthread_should_stop(),
						msecs_to_jiffies(SS_TICK_MS));
		else
			usleep_range(poll_us, poll_us + 10);
	}
	return 0;
}

static int ss_open(struct inode *inode, struct file *file)
{
	struct miscdevice *misc = file->private_data;	/* misc_open() sets it */
	struct ssd *d = container_of(misc, struct ssd, misc);
	struct ssf *f;

	f = kzalloc_obj(*f, GFP_KERNEL);
	if (!f)
		return -ENOMEM;
	spin_lock_init(&f->qlock);
	INIT_LIST_HEAD(&f->done);
	INIT_LIST_HEAD(&f->wnode);
	init_waitqueue_head(&f->wq);
	f->d = d;
	mutex_lock(&d->lock);
	if (d->dead) {
		mutex_unlock(&d->lock);
		kfree(f);
		return -ENODEV;
	}
	kref_get(&d->kref);
	list_add_tail(&f->node, &d->files);
	mutex_unlock(&d->lock);
	file->private_data = f;
	return stream_open(inode, file);
}

static int ss_release(struct inode *inode, struct file *file)
{
	struct ssf *f = file->private_data;
	struct ssd *d = f->d;
	struct ssc *c, *t;
	LIST_HEAD(drop);
	bool free_now;

	mutex_lock(&d->lock);
	list_del(&f->node);
	list_del_init(&f->wnode);
	f->closed = 1;
	spin_lock(&f->qlock);
	list_splice_init(&f->done, &drop);
	f->ndone = 0;
	spin_unlock(&f->qlock);
	free_now = !f->inflight;
	mutex_unlock(&d->lock);
	list_for_each_entry_safe(c, t, &drop, node)
		ss_job_free(c);
	if (free_now)
		kfree(f);
	kref_put(&d->kref, ss_free);
	return 0;
}

static long ss_ioctl_info(struct ssf *f, void __user *arg)
{
	struct ssd *d = f->d;
	struct ss_info i = { 0 };

	mutex_lock(&d->lock);
	i.uapi_version = SS_UAPI_VERSION;
	i.regs_version = d->ring.version;
	i.bar0_id = d->bar0_id;
	i.image = d->image;
	i.mode = d->irq ? SS_MODE_IRQ : SS_MODE_POLL;
	i.ring_slots = d->ring.n;
	i.max_job_bytes = SS_MAX_JOB_BYTES;
	i.flags = d->dead ? SS_INFO_DEAD : 0;
	i.inflight = d->ring.inflight;
	i.submitted = d->ring.st.submitted;
	i.completed = d->ring.st.completed;
	i.timeouts = d->ring.st.timeouts;
	i.resets = d->ring.st.resets;
	i.ring_errors = d->ring.st.ring_errors;
	i.irqs = d->irqs;
	i.mid_answer = d->ring.st.mid_answer;
	i.irq_hold_us = d->ring.irq_hold_us;
	mutex_unlock(&d->lock);
	return copy_to_user(arg, &i, sizeof(i)) ? -EFAULT : 0;
}

/* One request of a SUBMIT, without d->lock: checked, copied into buf, its struct ssc allocated */
static struct ssc *ss_take_job(const struct ss_job *j, u8 *buf)
{
	u32 cap = min_t(u32, j->out_len, SS_MAX_JOB_BYTES);
	struct ssc *c;

	if (j->in_len < SS_RING_MIN_JOB || j->in_len > SS_MAX_JOB_BYTES || j->in_len % 8)
		return ERR_PTR(-EINVAL);
	/* charged to the caller's memory cgroup */
	c = kmalloc(struct_size(c, data, cap), GFP_KERNEL_ACCOUNT);
	if (!c)
		return ERR_PTR(-ENOMEM);
	c->user_tag = j->user_tag;
	c->out = j->out;
	c->out_len = cap;
	c->len = 0;
	if (copy_from_user(buf, u64_to_user_ptr(j->in), j->in_len)) {
		memzero_explicit(buf, SS_RING_BUF_BYTES);	/* part of it may have arrived */
		kfree(c);
		return ERR_PTR(-EFAULT);
	}
	return c;
}

/*
 * SUBMIT in chunks of up to SS_SPARES jobs: ask for room under d->lock, copy the requests into the
 * spares without it, then post them, with one doorbell, under it again. d->sub is held throughout,
 * so only this SUBMIT uses the spares and the room it was told can only grow. A request that
 * faults slowly holds up other SUBMITs, but no completion. They wait killably, not interruptibly:
 * a signal the caller handles must not turn into an EINTR that SUBMIT never gave before.
 */
static long ss_ioctl_submit(struct ssf *f, void __user *arg)
{
	struct ssc *c[SS_SPARES];
	struct ssd *d = f->d;
	u32 ok = 0, room, k, i;
	struct ss_job *jobs;
	struct ss_submit s;
	bool kick = false;
	long ret = 0;
	u64 t, tc;
	int rc;

	if (copy_from_user(&s, arg, sizeof(s)))
		return -EFAULT;
	if (s.flags || !s.n || s.n > SS_MAX_BATCH)
		return -EINVAL;
	t = ss_t0(d);
	jobs = memdup_array_user(u64_to_user_ptr(s.jobs), s.n, sizeof(*jobs));
	if (IS_ERR(jobs))
		return PTR_ERR(jobs);
	/* another SUBMIT may be stuck in a page fault: whoever waits for it can still be killed */
	if (mutex_lock_killable(&d->sub)) {
		kfree(jobs);
		return -EINTR;
	}
	while (ok < s.n && !ret) {
		mutex_lock(&d->lock);
		if (d->dead)
			ret = -ENODEV;
		/* the per-file cap (ss_ring.h): at it, accept nothing more until a REAP */
		room = min(ss_ring_file_room(&d->ring, f->inflight, READ_ONCE(f->ndone)),
			   ss_ring_room(&d->ring, min_t(u32, s.n - ok, SS_SPARES)));
		mutex_unlock(&d->lock);
		if (ret || !room)
			break;
		tc = ss_t0(d);
		for (k = 0; k < room; k++) {
			c[k] = ss_take_job(&jobs[ok + k], d->spare[k]);
			if (IS_ERR(c[k])) {
				ret = PTR_ERR(c[k]);
				break;
			}
		}
		ss_t1(&d->t.copy_ns, tc);
		rc = 0;
		mutex_lock(&d->lock);
		for (i = 0; i < k; i++) {
			rc = ss_ring_post(&d->ring, f, c[i], jobs[ok + i].in_len, &d->spare[i],
					  &d->spare_bus[i]);
			if (rc)
				break;
			f->inflight++;
		}
		if (i) {
			ss_ring_doorbell(&d->ring);
			kick |= d->resting;
			d->resting = false;
		}
		mutex_unlock(&d->lock);
		ok += i;
		if (rc) {	/* the card died meanwhile: what wasn't posted goes nowhere */
			ret = rc;
			for (; i < k; i++) {
				memzero_explicit(d->spare[i], SS_RING_BUF_BYTES);
				kfree(c[i]);
			}
		}
	}
	mutex_unlock(&d->sub);
	kfree(jobs);
	if (kick)
		wake_up(&d->kick);
	ss_t1(&d->t.submit_ns, t);
	ss_tn(d, &d->t.submits, 1);
	ss_tn(d, &d->t.jobs, ok);
	return ok ? ok : ret;
}

static bool ss_ready(struct ssf *f, u32 min)
{
	return READ_ONCE(f->ndone) >= min || READ_ONCE(f->d->dead);
}

static long ss_ioctl_reap(struct ssf *f, void __user *arg)
{
	struct ss_cpl __user *out;
	struct ss_reap r;
	struct ss_cpl cpl;
	unsigned long jif;
	struct ssc *c;
	long t;
	u32 n;

	if (copy_from_user(&r, arg, sizeof(r)))
		return -EFAULT;
	if (!r.max || r.max > SS_MAX_BATCH || r.min > r.max)
		return -EINVAL;
	out = u64_to_user_ptr(r.cpls);
	if (r.min) {
		if (r.timeout_ns == SS_REAP_FOREVER) {
			t = wait_event_interruptible(f->wq, ss_ready(f, r.min));
		} else {
			/* a sub-jiffy timeout waits one jiffy, not spins; 0 doesn't wait */
			jif = nsecs_to_jiffies(min_t(u64, r.timeout_ns, 3600ULL * NSEC_PER_SEC));
			if (r.timeout_ns && !jif)
				jif = 1;
			t = wait_event_interruptible_timeout(f->wq, ss_ready(f, r.min), jif);
		}
		if (t < 0)
			return t;
	}
	for (n = 0; n < r.max; n++) {
		spin_lock(&f->qlock);
		c = list_first_entry_or_null(&f->done, struct ssc, node);
		if (c) {
			list_del(&c->node);
			WRITE_ONCE(f->ndone, f->ndone - 1);
		}
		spin_unlock(&f->qlock);
		if (!c)
			break;
		cpl.user_tag = c->user_tag;
		cpl.err = c->err;
		cpl.len = c->len;
		if ((!c->err || c->err == EMSGSIZE) &&
		    copy_to_user(u64_to_user_ptr(c->out), c->data, min(c->len, c->out_len)))
			cpl.err = EFAULT;
		if (copy_to_user(out + n, &cpl, sizeof(cpl))) {
			/* not delivered: back to the head of the queue, for the next REAP */
			spin_lock(&f->qlock);
			list_add(&c->node, &f->done);
			WRITE_ONCE(f->ndone, f->ndone + 1);
			spin_unlock(&f->qlock);
			return n ? n : -EFAULT;
		}
		ss_job_free(c);
	}
	if (!n && READ_ONCE(f->d->dead))
		return -ENODEV;
	return n;
}

#ifdef SS_DEBUG
/*
 * SS_IOC_DBG_HOLD, debug builds only (plan 6.C): the recovery test's wedged card. noinline
 * keeps the symbol, which drv-build looks for (none in a release build).
 */
static noinline long ss_ioctl_dbg_hold(struct ssf *f)
{
	struct ssd *d = f->d;
	long rc = 0;

	mutex_lock(&d->lock);
	if (d->dead)
		rc = -ENODEV;
	else
		ss_ring_dbg_hold(&d->ring);
	mutex_unlock(&d->lock);
	return rc;
}

/* SS_IOC_DBG_RESET, debug builds only (plan 6.D): a ring error on demand, with jobs in flight */
static noinline long ss_ioctl_dbg_reset(struct ssf *f)
{
	struct ssd *d = f->d;
	long rc = -ENODEV;

	mutex_lock(&d->lock);
	if (!d->dead) {
		rc = ss_ring_dbg_reset(&d->ring);
		if (rc < 0)
			ss_mark_dead(d);
		ss_log_reset(d);
		ss_wake_files(d);
	}
	mutex_unlock(&d->lock);
	return rc;
}

/* SS_IOC_DBG_TUNE, debug builds only (ss 7.C): the hold-off, and the time counters on or off */
static noinline long ss_ioctl_dbg_tune(struct ssf *f, void __user *arg)
{
	struct ssd *d = f->d;
	struct ss_dbg_tune u;
	long rc = 0;

	if (copy_from_user(&u, arg, sizeof(u)))
		return -EFAULT;
	if (u.timing > 1)
		return -EINVAL;
	mutex_lock(&d->lock);
	if (u.irq_hold_us != SS_DBG_KEEP)
		rc = ss_ring_irq_hold(&d->ring, u.irq_hold_us);
	if (!rc) {
		memset(&d->t, 0, sizeof(d->t));
		WRITE_ONCE(d->timing, u.timing);
	}
	mutex_unlock(&d->lock);
	return rc;
}

/* SS_IOC_DBG_TIMES, debug builds only (ss 7.C): the counters since the last SS_IOC_DBG_TUNE */
static noinline long ss_ioctl_dbg_times(struct ssf *f, void __user *arg)
{
	struct ssd *d = f->d;
	struct ss_dbg_times t;

	mutex_lock(&d->lock);
	t = d->t;
	mutex_unlock(&d->lock);
	return copy_to_user(arg, &t, sizeof(t)) ? -EFAULT : 0;
}

/* SS_IOC_DBG_ENG, debug builds only (ss 7.D): the engines' registers */
static noinline long ss_ioctl_dbg_eng(struct ssf *f, void __user *arg)
{
	struct ssd *d = f->d;
	struct ss_dbg_eng u;
	u64 v[SS_RING_ENG_WORDS];
	long rc;
	int i;

	if (copy_from_user(&u, arg, sizeof(u)))
		return -EFAULT;
	if (u.set & ~(SS_DBG_ENG_EN | SS_DBG_ENG_RESET))
		return -EINVAL;
	mutex_lock(&d->lock);
	if (d->dead)
		rc = -ENODEV;
	else
		rc = ss_ring_dbg_eng(&d->ring, u.set & SS_DBG_ENG_EN ? u.en : -1,
				     u.set & SS_DBG_ENG_RESET ? u.reset : 0, v);
	if (rc == -ENODEV)
		ss_mark_dead(d);
	mutex_unlock(&d->lock);
	if (rc)
		return rc;
	memset(&u, 0, sizeof(u));
	u.count = v[0];
	u.en = v[1];
	u.busy = v[2];
	u.off = v[2] >> 8;
	for (i = 0; i < 8; i++) {
		u.faults[i] = v[3] >> (8 * i);
		u.jobs[i] = v[4 + i];
	}
	return copy_to_user(arg, &u, sizeof(u)) ? -EFAULT : 0;
}
#endif

static long ss_ioctl(struct file *file, unsigned int cmd, unsigned long arg)
{
	struct ssf *f = file->private_data;
	void __user *p = (void __user *)arg;

	switch (cmd) {
	case SS_IOC_INFO:
		return ss_ioctl_info(f, p);
	case SS_IOC_SUBMIT:
		return ss_ioctl_submit(f, p);
	case SS_IOC_REAP:
		return ss_ioctl_reap(f, p);
#ifdef SS_DEBUG
	case SS_IOC_DBG_HOLD:
		return ss_ioctl_dbg_hold(f);
	case SS_IOC_DBG_RESET:
		return ss_ioctl_dbg_reset(f);
	case SS_IOC_DBG_TUNE:
		return ss_ioctl_dbg_tune(f, p);
	case SS_IOC_DBG_TIMES:
		return ss_ioctl_dbg_times(f, p);
	case SS_IOC_DBG_ENG:
		return ss_ioctl_dbg_eng(f, p);
#endif
	default:
		return -ENOTTY;
	}
}

static __poll_t ss_poll(struct file *file, poll_table *wait)
{
	struct ssf *f = file->private_data;
	__poll_t m = 0;

	poll_wait(file, &f->wq, wait);
	if (READ_ONCE(f->ndone))
		m |= EPOLLIN | EPOLLRDNORM;
	if (READ_ONCE(f->d->dead))
		m |= EPOLLERR;
	return m;
}

const struct file_operations ss_fops = {
	.owner = THIS_MODULE,
	.open = ss_open,
	.release = ss_release,
	.unlocked_ioctl = ss_ioctl,
	.compat_ioctl = compat_ptr_ioctl,
	.poll = ss_poll,
};
