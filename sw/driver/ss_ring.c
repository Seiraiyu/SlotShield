// SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0
// SPDX-FileCopyrightText: 2026 The SlotShield authors
/*
 * ss_ring.c: the ring core; see ss_ring.h. Register offsets, descriptor bits and the ID come from
 * ssdma_regs.h (generated from rtl/dma/ssDmaPkg.sv), the job magic numbers from ssmlkem_job.h
 * (generated from rtl/mlkem/ssMlkemPkg.sv), so the core can't drift from the RTL.
 */
#include "ss_ring.h"
#include "ssdma_regs.h"
#include "ssmlkem_job.h"

#define SS_ST_BYTES 0x1ffffu		/* status [16:0]: bytes transferred (design 1670) */
#define SS_DESC_STATUS 0x10u		/* the status word's offset in a descriptor */
#define SS_FLAG_EOP 1u			/* descriptor flags [0] */
#define SS_CTRL_EN 3u			/* CTRL [0] H2C enable, [1] C2H enable */
#define SS_CTRL_RESET 0x100u		/* CTRL [8]: soft reset; reads 1 until done */
#define SS_ID_MAGIC 0x53535043u		/* "SSPC" */
#define SS_H2C_TAIL (SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_TAIL)
#define SS_C2H_TAIL (SSDMA_OFF_R_C2H_BLK + SSDMA_OFF_C_TAIL)

static void ss_put32(u8 *p, u32 v)
{
	p[0] = (u8)v;
	p[1] = (u8)(v >> 8);
	p[2] = (u8)(v >> 16);
	p[3] = (u8)(v >> 24);
}

static u32 ss_get32(const u8 *p)
{
	return (u32)p[0] | (u32)p[1] << 8 | (u32)p[2] << 16 | (u32)p[3] << 24;
}

static u64 ss_rd(const struct ss_ring *r, u32 off)
{
	return r->p->rd(r->p->ctx, off);
}

static void ss_wr(const struct ss_ring *r, u32 off, u64 val)
{
	r->p->wr(r->p->ctx, off, val);
}

static u64 ss_now(const struct ss_ring *r)
{
	return r->p->now_ns(r->p->ctx);
}

static u32 ss_slot(const struct ss_ring *r, u16 idx)
{
	return idx & (r->n - 1);
}

static u8 *ss_desc(const struct ss_ring *r, int ch, u32 slot)
{
	return r->m.desc[ch] + (size_t)slot * SSDMA_DESC_BYTES;
}

/* One descriptor: address, length, flags, and a zero status for the card to fill (design 1670) */
static void ss_desc_put(u8 *d, u64 addr, u32 len, u32 flags)
{
	ss_put32(d + 0x00, (u32)addr);
	ss_put32(d + 0x04, (u32)(addr >> 32));
	ss_put32(d + 0x08, len);
	ss_put32(d + 0x0c, flags);
	memset(d + SS_DESC_STATUS, 0, SSDMA_DESC_BYTES - SS_DESC_STATUS);
}

int ss_ring_id_version(u64 id)
{
	u32 v = (u32)id;

	if ((u32)(id >> 32) != SS_ID_MAGIC || v < 2 || v > 4)
		return -1;
	return (int)v;
}

int ss_ring_id_check(u64 (*rd)(void *ctx, u32 off), int (*reset)(void *ctx), void *ctx,
		     struct ss_id_check *c)
{
	memset(c, 0, sizeof(*c));
	c->first = rd(ctx, SSDMA_OFF_R_ID);
	c->second = c->first;
	if (c->first == ~0ull) {
		c->reset_tried = 1;
		c->reset_rc = reset(ctx);
		if (c->reset_rc)
			return -1;
		c->second = rd(ctx, SSDMA_OFF_R_ID);
	}
	return ss_ring_id_version(c->second);
}

/* Hands a finished job to its owner, or to ss_ring_probe_image() when the ring itself sent it */
static void ss_deliver(struct ss_ring *r, struct ss_ring_job *j, int err,
		       const u8 *rsp, u32 len)
{
	u32 magic;

	if (j->owner != r) {
		r->p->done(r->p->ctx, j->owner, j->priv, err, rsp, len);
		return;
	}
	magic = rsp ? (u32)rsp[0] | (u32)rsp[1] << 8 : 0;
	if (!err && magic == SSMLKEM_RSP_MAGIC)
		r->probe_kind = SS_RING_IMAGE_ENGINE;
	else if (!err && magic == SSMLKEM_REQ_MAGIC)
		r->probe_kind = SS_RING_IMAGE_LOOPBACK;
	else
		r->probe_kind = SS_RING_IMAGE_UNKNOWN;
}

static void ss_wipe_all(struct ss_ring *r)
{
	u32 i;
	int ch;

	for (ch = 0; ch < 2; ch++)
		for (i = 0; i < r->n; i++)
			ss_wipe(r->m.buf[ch][i], SS_RING_BUF_BYTES);
}

/* Fails every job not yet answered with err (with -ETIMEDOUT: only those past their deadline) */
static void ss_fail_all(struct ss_ring *r, int err)
{
	u64 now = ss_now(r);
	u32 i;

	for (i = 0; i < r->n; i++) {
		struct ss_ring_job *j = &r->jobs[i];
		int e = err;

		if ((j->state & (SS_JOB_POSTED | SS_JOB_ANSWERED)) != SS_JOB_POSTED) {
			j->state = 0;
			continue;
		}
		if (err == -ETIMEDOUT && now <= j->deadline_ns)
			e = -EIO;
		if (e == -ETIMEDOUT)
			r->st.timeouts++;
		j->state = 0;
		ss_deliver(r, j, e, NULL, 0);
	}
	r->inflight = 0;
}

/* The card doesn't answer or didn't finish its soft reset: dead; ss_ring_shutdown() says why */
static int ss_ring_lost(struct ss_ring *r, int rc)
{
	r->dead = 1;
	r->stop_rc = rc;
	return rc;
}

/*
 * Soft reset, and wait for it: from then on our DMA starts nothing new. PF_PCIE may still hold a
 * write, though: Microchip's guide lets it accept one before sending it, and send a register
 * read's completion first. So wait SS_RING_DRAIN_US more for it to send what it holds, then read
 * once more, which pushes writes already on the link into memory. The guide gives no bound for
 * that, so the wait makes a later write very unlikely, not impossible (plan 6.D Task 20, point 4).
 * It helps a recovery, before the wipe, and the unload, before bus mastering ends. It doesn't help
 * the load: bus mastering is still off there, so PF_PCIE should send nothing while we wait.
 * A card that doesn't come back is marked dead but may still write to memory; its owner then calls
 * ss_ring_shutdown(), which ends its DMA and wipes, or, if ss_ring_init() failed, ends the DMA and
 * frees.
 */
static int ss_ring_quiesce(struct ss_ring *r)
{
	u64 end, ctrl;

	ss_wr(r, SSDMA_OFF_R_CTRL, SS_CTRL_RESET);
	end = ss_now(r) + (u64)SS_RING_RESET_US * 1000;
	for (;;) {
		ctrl = ss_rd(r, SSDMA_OFF_R_CTRL);
		if (ctrl == ~0ull)	/* the link is down or the card was reprogrammed */
			return ss_ring_lost(r, -ENODEV);
		if (!(ctrl & SS_CTRL_RESET))
			break;
		if (ss_now(r) > end)
			return ss_ring_lost(r, -ETIMEDOUT);
		r->p->delay_us(r->p->ctx, 10);
	}
	r->p->delay_us(r->p->ctx, SS_RING_DRAIN_US);
	if (ss_rd(r, SSDMA_OFF_R_CTRL) == ~0ull)
		return ss_ring_lost(r, -ENODEV);
	return 0;
}

/*
 * After ss_ring_quiesce() and before the wipe: is there an answer whose status never came? Every
 * posted C2H buffer was wiped, and an answer's first word is never 0, so the first buffer with no
 * status yet holds something only if the card had begun to write an answer to it. The answer may be
 * whole: since ss 7.C the card starts the next one before it writes this one's status.
 */
static int ss_ring_mid_answer(const struct ss_ring *r)
{
	u32 i, s;

	for (i = 0; i < r->n; i++) {
		s = ss_slot(r, (u16)(r->c_head + i));
		if (!(ss_ld32(ss_desc(r, 1, s) + SS_DESC_STATUS) & (SSDMA_ST_DONE | SSDMA_ST_ERR)))
			return ss_get32(r->m.buf[1][s]) != 0;
	}
	return 0;
}

/*
 * On a quiet card, both rings from scratch: every buffer wiped, every C2H buffer posted, both
 * channels enabled. The wipe comes after the soft reset, never before: until then the card can
 * still write an answer into a buffer already wiped.
 */
static void ss_ring_fill(struct ss_ring *r)
{
	u32 i;
	int ch;

	for (ch = 0; ch < 2; ch++)
		memset(r->m.desc[ch], 0, (size_t)r->n * SSDMA_DESC_BYTES);
	ss_wipe_all(r);
	ss_wr(r, SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_BASE, r->m.desc_bus[0]);
	ss_wr(r, SSDMA_OFF_R_H2C_BLK + SSDMA_OFF_C_LOG2, r->log2);
	ss_wr(r, SSDMA_OFF_R_C2H_BLK + SSDMA_OFF_C_BASE, r->m.desc_bus[1]);
	ss_wr(r, SSDMA_OFF_R_C2H_BLK + SSDMA_OFF_C_LOG2, r->log2);
	r->h_tail = 0;
	r->h_head = 0;
	r->c_head = 0;
	for (i = 0; i < r->n; i++)
		ss_desc_put(ss_desc(r, 1, i), r->m.buf_bus[1][i], SS_RING_BUF_BYTES, 0);
	r->c_tail = (u16)r->n;
	/* the C2H descriptors are in memory before the card may fetch them */
	ss_wmb();
	if (r->irq_hold_us)	/* the soft reset cleared IRQ_HOLD, IRQ_EN and IRQ_PEND */
		ss_wr(r, SSDMA_OFF_R_IRQ_HOLD, r->irq_hold_us);
	if (r->irq_mask)
		ss_wr(r, SSDMA_OFF_R_IRQ_EN, r->irq_mask);
	ss_wr(r, SSDMA_OFF_R_CTRL, SS_CTRL_EN);
	r->hold = 0;
	ss_wr(r, SS_C2H_TAIL, r->c_tail);
}

int ss_ring_init(struct ss_ring *r, const struct ss_ring_plat *p,
		 const struct ss_ring_mem *m, struct ss_ring_job *jobs,
		 unsigned int log2, u64 timeout_ns)
{
	u64 engines;
	int rc;

	memset(r, 0, sizeof(*r));
	if (log2 < 1 || log2 > 12)
		return -EINVAL;
	r->p = p;
	r->m = *m;
	r->jobs = jobs;
	r->log2 = log2;
	r->n = 1u << log2;
	r->timeout_ns = timeout_ns;
	r->probe_kind = -1;
	memset(jobs, 0, (size_t)r->n * sizeof(*jobs));
	r->version = ss_ring_id_version(ss_rd(r, SSDMA_OFF_R_ID));
	if (r->version < 0) {
		r->dead = 1;
		return -ENODEV;
	}
	rc = ss_ring_quiesce(r);
	if (rc)
		return rc;
	/* only now: a card stuck since an earlier load must not finish its write to that memory */
	r->p->dma_on(r->p->ctx);
	ss_ring_fill(r);
	/*
	 * ENG_EN outlives a soft reset, and so the driver that wrote it (SS_IOC_DBG_ENG). A driver
	 * starts with every engine on; a recovery keeps the mask. The count is 0 on images without
	 * engines, and all ones when the card is gone.
	 */
	engines = ss_rd(r, SSDMA_OFF_R_ENG_COUNT);
	if (engines >= 1 && engines <= 8)
		ss_wr(r, SSDMA_OFF_R_ENG_EN, 0xff);
	return 0;
}

u8 *ss_ring_reserve(struct ss_ring *r)
{
	u32 s = ss_slot(r, r->h_tail);

	if (r->dead || (u16)(r->h_tail - r->h_head) >= r->n || r->jobs[s].state)
		return NULL;
	return r->m.buf[0][s];
}

void ss_ring_unreserve(struct ss_ring *r)
{
	ss_wipe(r->m.buf[0][ss_slot(r, r->h_tail)], SS_RING_BUF_BYTES);
}

u32 ss_ring_room(const struct ss_ring *r, u32 max)
{
	u32 n = r->n - (u16)(r->h_tail - r->h_head), i;

	if (r->dead)
		return 0;
	if (n > max)
		n = max;
	for (i = 0; i < n; i++)
		if (r->jobs[ss_slot(r, (u16)(r->h_tail + i))].state)
			break;
	return i;
}

int ss_ring_commit(struct ss_ring *r, void *owner, void *priv, u32 len)
{
	u32 s = ss_slot(r, r->h_tail);
	struct ss_ring_job *j = &r->jobs[s];
	u8 *b = r->m.buf[0][s];

	if (!ss_ring_reserve(r))
		return r->dead ? -ENODEV : -EBUSY;
	if (len < SS_RING_MIN_JOB || len > SS_RING_BUF_BYTES || len % 8) {
		ss_wipe(b, SS_RING_BUF_BYTES);
		return -EINVAL;
	}
	j->gen++;
	j->owner = owner;
	j->priv = priv;
	j->len = (u16)len;
	j->hdr_tag = ss_get32(b + 4);
	j->deadline_ns = ss_now(r) + r->timeout_ns;
	j->state = SS_JOB_POSTED;
	ss_put32(b + 4, s | (u32)j->gen << 16);
	ss_desc_put(ss_desc(r, 0, s), r->m.buf_bus[0][s], len, SS_FLAG_EOP);
	r->h_tail++;
	r->inflight++;
	r->st.submitted++;
	return 0;
}

int ss_ring_post(struct ss_ring *r, void *owner, void *priv, u32 len, u8 **buf, u64 *bus)
{
	u32 s = ss_slot(r, r->h_tail);
	u8 *b = *buf;
	u64 a = *bus;

	if (!ss_ring_reserve(r))
		return r->dead ? -ENODEV : -EBUSY;
	*buf = r->m.buf[0][s];
	*bus = r->m.buf_bus[0][s];
	r->m.buf[0][s] = b;
	r->m.buf_bus[0][s] = a;
	return ss_ring_commit(r, owner, priv, len);
}

void ss_ring_doorbell(struct ss_ring *r)
{
	if (r->dead)
		return;
	/* the descriptors and buffers are in memory before the doorbell */
	ss_wmb();
	ss_wr(r, SS_H2C_TAIL, r->h_tail);
}

static void ss_job_settle(struct ss_ring_job *j)
{
	if ((j->state & (SS_JOB_SENT | SS_JOB_ANSWERED)) == (SS_JOB_SENT | SS_JOB_ANSWERED))
		j->state = 0;
}

/* A ring error or a passed deadline: fail everything in flight, reset, start again */
static int ss_ring_recover(struct ss_ring *r, int why)
{
	int rc;

	if (why == -EIO)
		r->st.ring_errors++;
	r->st.resets++;
	ss_fail_all(r, why);
	rc = ss_ring_quiesce(r);
	if (rc)
		return rc;
	if (ss_ring_mid_answer(r))
		r->st.mid_answer++;
	ss_ring_fill(r);
	return 0;
}

/*
 * Has a job passed its deadline? The scan reads every slot, so it runs at most once a millisecond
 * (ss 7.C): a job may be found up to that much late.
 */
static int ss_any_expired(struct ss_ring *r)
{
	u64 now = ss_now(r);
	u32 i;

	if (now < r->scan_ns)
		return 0;
	r->scan_ns = now + 1000000u;
	for (i = 0; i < r->n; i++) {
		const struct ss_ring_job *j = &r->jobs[i];

		if ((j->state & (SS_JOB_POSTED | SS_JOB_ANSWERED)) == SS_JOB_POSTED &&
		    now > j->deadline_ns)
			return 1;
	}
	return 0;
}

static int ss_reap_h2c(struct ss_ring *r)
{
	while (r->h_head != r->h_tail) {
		u32 s = ss_slot(r, r->h_head);
		u32 st = ss_ld32(ss_desc(r, 0, s) + SS_DESC_STATUS);

		if (!(st & (SSDMA_ST_DONE | SSDMA_ST_ERR)))
			break;
		if (st & SSDMA_ST_ERR)
			return -EIO;
		/* the request's own bytes: the rest was zero when the slot was filled */
		ss_wipe(r->m.buf[0][s], r->jobs[s].len);
		r->jobs[s].state |= SS_JOB_SENT;
		ss_job_settle(&r->jobs[s]);
		r->h_head++;
	}
	return 0;
}

/* One C2H slot: 1 delivered, 0 not finished yet, -EIO a ring error */
static int ss_reap_c2h_one(struct ss_ring *r)
{
	u32 s = ss_slot(r, r->c_head);
	u8 *rsp = r->m.buf[1][s];
	u32 st = ss_ld32(ss_desc(r, 1, s) + SS_DESC_STATUS);
	u32 len = st & SS_ST_BYTES;
	struct ss_ring_job *j;
	u32 tag, js;

	if (!(st & (SSDMA_ST_DONE | SSDMA_ST_ERR)))
		return 0;
	/* the status is read before the response it covers */
	ss_rmb();
	if ((st & SSDMA_ST_ERR) || !(st & SSDMA_ST_EOP) || len < SS_RING_MIN_JOB ||
	    len > SS_RING_BUF_BYTES || len % 8)
		return -EIO;
	tag = ss_get32(rsp + 4);
	js = tag & 0xffffu;
	if (js >= r->n)
		return -EIO;
	j = &r->jobs[js];
	if ((j->state & (SS_JOB_POSTED | SS_JOB_ANSWERED)) != SS_JOB_POSTED ||
	    j->gen != (u16)(tag >> 16))
		return -EIO;
	ss_put32(rsp + 4, j->hdr_tag);
	j->state |= SS_JOB_ANSWERED;
	r->inflight--;
	r->st.completed++;
	ss_deliver(r, j, 0, rsp, len);
	ss_job_settle(j);
	/* the card wrote len bytes; the rest was zero when the buffer was posted */
	ss_wipe(rsp, len);
	ss_desc_put(ss_desc(r, 1, s), r->m.buf_bus[1][s], SS_RING_BUF_BYTES, 0);
	r->c_head++;
	r->c_tail++;
	return 1;
}

int ss_ring_reap(struct ss_ring *r)
{
	int got = 0, rc = 0;
	u32 k;

	if (r->dead)
		return -ENODEV;
	if (ss_reap_h2c(r))
		goto ring_error;
	for (k = 0; k < r->n; k++) {
		rc = ss_reap_c2h_one(r);
		if (rc <= 0)
			break;
		got++;
	}
	if (got && !r->hold) {
		/* the reposted C2H descriptors are in memory before the doorbell */
		ss_wmb();
		ss_wr(r, SS_C2H_TAIL, r->c_tail);
	}
	if (rc < 0)
		goto ring_error;
	if (r->inflight && ss_any_expired(r)) {
		rc = ss_ring_recover(r, -ETIMEDOUT);
		return rc < 0 ? rc : got;
	}
	return got;
ring_error:
	rc = ss_ring_recover(r, -EIO);
	return rc < 0 ? rc : got;
}

int ss_ring_irq_enable(struct ss_ring *r, u32 mask)
{
	if (r->dead)
		return -ENODEV;
	if (r->version < 3)
		return -EOPNOTSUPP;
	r->irq_mask = mask & (u32)(SSDMA_IRQ_C2H | SSDMA_IRQ_HALT);
	ss_wr(r, SSDMA_OFF_R_IRQ_PEND, SSDMA_IRQ_C2H | SSDMA_IRQ_HALT);
	ss_wr(r, SSDMA_OFF_R_IRQ_EN, r->irq_mask);
	return 0;
}

int ss_ring_irq_hold(struct ss_ring *r, u32 us)
{
	if (r->dead)
		return -ENODEV;
	if (r->version < 4)
		return -EOPNOTSUPP;
	if (us > SS_RING_HOLD_MAX)
		return -EINVAL;
	r->irq_hold_us = us;
	ss_wr(r, SSDMA_OFF_R_IRQ_HOLD, us);
	return 0;
}

int ss_ring_dbg_eng(struct ss_ring *r, int mask, u32 reset, u64 v[SS_RING_ENG_WORDS])
{
	u32 i;

	if (r->dead)
		return -ENODEV;
	v[0] = ss_rd(r, SSDMA_OFF_R_ENG_COUNT);
	if (v[0] == ~0ull)
		return ss_ring_lost(r, -ENODEV);
	if (v[0] == 0 || v[0] > 8)
		return -EOPNOTSUPP;
	if (mask >= 0)
		ss_wr(r, SSDMA_OFF_R_ENG_EN, (u32)mask & 0xffu);
	if (reset)
		ss_wr(r, SSDMA_OFF_R_ENG_RESET, reset & 0xffu);
	v[1] = ss_rd(r, SSDMA_OFF_R_ENG_EN);
	v[2] = ss_rd(r, SSDMA_OFF_R_ENG_STATUS);
	v[3] = ss_rd(r, SSDMA_OFF_R_ENG_FAULTS);
	for (i = 0; i < 8; i++)
		v[4 + i] = ss_rd(r, SSDMA_OFF_R_ENG_JOBS + 8 * i);
	return 0;
}

int ss_ring_irq(struct ss_ring *r)
{
	u64 resets = r->st.resets, pend;
	int got, rc;

	if (r->dead)
		return -ENODEV;
	ss_wr(r, SSDMA_OFF_R_IRQ_PEND, SSDMA_IRQ_C2H);
	pend = ss_rd(r, SSDMA_OFF_R_IRQ_PEND);
	if (pend == ~0ull)	/* the link is down or the card was reprogrammed */
		return ss_ring_lost(r, -ENODEV);
	got = ss_ring_reap(r);
	if (got < 0)
		return got;
	if ((pend & SSDMA_IRQ_HALT) && r->st.resets == resets) {
		rc = ss_ring_recover(r, -EIO);	/* its soft reset clears the bit */
		if (rc < 0)
			return rc;
	}
	return got;
}

int ss_ring_probe_image(struct ss_ring *r)
{
	u64 end;
	u8 *b;
	int rc;

	b = ss_ring_reserve(r);
	if (!b)
		return r->dead ? -ENODEV : -EBUSY;
	/*
	 * An 8-byte job with op 0, which no image takes as work: the engine answers BAD_OP with
	 * "SR", a loopback image echoes the "SJ" packet (design 1738, "Job format").
	 */
	memset(b, 0, 8);
	ss_put32(b, SSMLKEM_REQ_MAGIC | SSMLKEM_VERSION << 16);
	rc = ss_ring_commit(r, r, NULL, 8);
	if (rc)
		return rc;
	ss_ring_doorbell(r);
	r->probe_kind = -1;
	end = ss_now(r) + (u64)SS_RING_PROBE_US * 1000;
	while (r->probe_kind < 0) {
		rc = ss_ring_reap(r);
		if (rc < 0)
			return rc;
		if (r->probe_kind >= 0)
			break;
		if (ss_now(r) > end)
			return -ETIMEDOUT;
		r->p->delay_us(r->p->ctx, 10);
	}
	return r->probe_kind;
}

int ss_ring_shutdown(struct ss_ring *r, int err)
{
	if (!r->dead)
		ss_ring_quiesce(r);	/* a failure is in stop_rc */
	/* a card that never finished its reset can still write: end that before the wipe */
	r->p->dma_off(r->p->ctx);
	ss_fail_all(r, err);
	ss_wipe_all(r);
	r->dead = 1;
	return r->stop_rc;
}

void ss_ring_dbg_hold(struct ss_ring *r)
{
	r->hold = 1;
}

int ss_ring_dbg_reset(struct ss_ring *r)
{
	if (r->dead)
		return -ENODEV;
	return ss_ring_recover(r, -EIO);
}
