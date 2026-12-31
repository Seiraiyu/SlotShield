/* SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0 */
/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/*
 * ss_ring.h: the ring core (design 1765, "The ring core"). It owns the H2C and C2H rings of ss 4's
 * DMA (design 1670): which slot a job goes into, its descriptor, the tag that finds it again,
 * completion checks, wiping, deadlines and recovery by soft reset. It never allocates and never
 * locks: the caller holds one lock around every call, gives it the memory, and gets each finished
 * job back through plat->done(). The same file runs in the kernel module and in the userspace
 * fake backend (sw/lib/test/ss_fake.c).
 *
 * A job is one H2C packet in one bounce buffer (EOP). The C2H ring always holds 2^log2 empty
 * buffers, so a response never waits for one. The core rewrites the request's tag (header bytes
 * 4-7) to slot | generation << 16 and puts the caller's tag back into the response.
 */
#ifndef SS_RING_H
#define SS_RING_H

#include "ss_ring_os.h"

#define SS_RING_BUF_BYTES 4096u	/* a bounce buffer; every request and response fits */
#define SS_RING_MIN_JOB 8u
#define SS_RING_RESET_US 100000u	/* the longest a soft reset may take */
#define SS_RING_DRAIN_US 1000u	/* after a soft reset: PF_PCIE sends what it still holds */
#define SS_RING_PROBE_US 100000u	/* the longest the image probe waits */

/* What ss_ring_probe_image() found: the same numbers as SS_IMAGE_* in uapi/slotshield.h */
#define SS_RING_IMAGE_UNKNOWN 0
#define SS_RING_IMAGE_LOOPBACK 1
#define SS_RING_IMAGE_ENGINE 2

/* A job's state bits; its H2C slot stays its own until SENT and ANSWERED are both set */
#define SS_JOB_POSTED 1u	/* committed to its H2C slot */
#define SS_JOB_SENT 2u		/* the card has read it (H2C DONE); its buffer is wiped */
#define SS_JOB_ANSWERED 4u	/* its completion came back and went to done() */

struct ss_ring_job {
	void *owner;		/* who submitted it, for done() */
	void *priv;		/* the caller's per-job data, for done() */
	u64 deadline_ns;
	u32 hdr_tag;		/* the request's own tag, put back into the response */
	u16 gen;		/* bumped at each commit; the high half of the core's tag */
	u16 len;		/* the request's bytes: what its buffer's wipe must cover */
	u8 state;		/* SS_JOB_* */
};

struct ss_ring_plat {
	void *ctx;
	u64 (*rd)(void *ctx, u32 off);			/* one 64-bit BAR0 read */
	void (*wr)(void *ctx, u32 off, u64 val);	/* one 64-bit BAR0 write */
	u64 (*now_ns)(void *ctx);			/* a monotonic clock */
	void (*delay_us)(void *ctx, unsigned int us);	/* sleep or spin about us */
	/*
	 * A job finished. err is 0 with the response (len bytes, the caller's tag restored), or a
	 * negative errno (-ETIMEDOUT, -EIO, -ENODEV) with rsp NULL and len 0. rsp is wiped as soon
	 * as done() returns. done() must not call back into the core.
	 */
	void (*done)(void *ctx, void *owner, void *priv, int err, const u8 *rsp, u32 len);
	/*
	 * Ends the card's DMA for good, whatever state it is in: when it returns, nothing the card
	 * sent can still reach memory. May sleep. ss_ring_shutdown() calls it before it wipes.
	 */
	void (*dma_off)(void *ctx);
	/*
	 * Lets the card do DMA. ss_ring_init() calls it once, when the soft reset has finished and
	 * before it enables the channels. The caller must not allow DMA earlier: a card an earlier
	 * load left stuck may still hold a write to that load's memory, which is long freed.
	 */
	void (*dma_on)(void *ctx);
};

/* [0] H2C, [1] C2H. desc: 2^log2 descriptors of 32 bytes, 4 KiB aligned; buf: 2^log2 buffers of
 * SS_RING_BUF_BYTES; the *_bus values are the card's addresses for them (below 4 GiB).
 */
struct ss_ring_mem {
	u8 *desc[2];
	u64 desc_bus[2];
	u8 **buf[2];
	u64 *buf_bus[2];
};

struct ss_ring_stats {
	u64 submitted;
	u64 completed;
	u64 timeouts;
	u64 resets;
	u64 ring_errors;
	u64 mid_answer;		/* resets that found (part of) an answer without its status */
};

struct ss_ring {
	const struct ss_ring_plat *p;
	struct ss_ring_mem m;
	struct ss_ring_job *jobs;	/* 2^log2, indexed by H2C slot */
	unsigned int log2;
	u32 n;
	u16 h_tail;			/* the next H2C slot to fill */
	u16 h_head;			/* the next H2C slot to see DONE */
	u16 c_tail;			/* C2H slots posted */
	u16 c_head;			/* the next C2H slot to see DONE */
	u32 inflight;			/* committed, not yet handed to done() */
	u64 timeout_ns;
	u64 scan_ns;			/* no deadline scan before this (one a millisecond) */
	int version;			/* the register map's: 2, 3 or 4 */
	u32 irq_mask;			/* IRQ_EN while interrupts are on (v3), else 0 */
	u32 irq_hold_us;		/* IRQ_HOLD while interrupts are on (v4) */
	int dead;			/* no MMIO from now on */
	int stop_rc;			/* -ETIMEDOUT or -ENODEV once the card was lost, else 0 */
	int probe_kind;			/* ss_ring_probe_image()'s answer, -1 while waiting */
	int hold;			/* debug hold: no C2H TAIL writes until the next reset */
	struct ss_ring_stats st;
};

/* 2, 3 or 4 for a SlotShield BAR0 ID ("SSPC" and a version we know), -1 for anything else */
int ss_ring_id_version(u64 id);

/* What ss_ring_id_check() read and did, for the caller's log */
struct ss_id_check {
	u64 first;		/* the first read of the ID */
	u64 second;		/* the read after the reset; first when there was no reset */
	int reset_tried;	/* 1 when the first read was all ones */
	int reset_rc;		/* reset()'s return when tried */
};

/*
 * Reads BAR0's ID through rd(ctx, SSDMA_OFF_R_ID). Only when that reads all ones (bench run 351:
 * the endpoint's MMIO after vfio-pci released it) does it call reset(ctx), once, and on 0 read the
 * ID again. Returns ss_ring_id_version() of the last read, or -1 when reset() failed.
 */
int ss_ring_id_check(u64 (*rd)(void *ctx, u32 off), int (*reset)(void *ctx), void *ctx,
		     struct ss_id_check *c);

/*
 * Checks the ID, soft-resets the card, turns its DMA on (dma_on), sets up both rings and enables
 * both channels. If the reset doesn't finish it fails, and DMA was never on.
 */
int ss_ring_init(struct ss_ring *r, const struct ss_ring_plat *p,
		 const struct ss_ring_mem *m, struct ss_ring_job *jobs,
		 unsigned int log2, u64 timeout_ns);

/*
 * Submitting is three calls, so the caller can fill the buffer from wherever its data is
 * (copy_from_user in the kernel): reserve gives the next free bounce buffer or NULL (full or dead);
 * commit posts it (len bytes) or returns -EINVAL and wipes it; unreserve wipes it unposted.
 * One doorbell covers every commit before it.
 */
u8 *ss_ring_reserve(struct ss_ring *r);

/*
 * The other way in (ss 7.C), so the caller can copy without its lock: it fills a spare buffer of
 * its own, then posts it. ss_ring_post swaps the spare for the slot's empty buffer, so *buf and
 * *bus come back as the next (wiped) spare, and nothing is copied. On an error the caller still
 * owns what *buf names and wipes it. ss_ring_room says how many posts in a row would fit, at
 * most max.
 */
u32 ss_ring_room(const struct ss_ring *r, u32 max);
int ss_ring_post(struct ss_ring *r, void *owner, void *priv, u32 len, u8 **buf, u64 *bus);

/*
 * The per-file cap (PR #72 review): one file may hold at most a ring's worth of jobs, counting
 * those on the card (inflight) and those finished but not yet reaped (queued). A finished job
 * frees its ring slot, so without the cap a process that submits and never reaps would grow
 * kernel memory without bound. Returns how many more the file may submit; at 0 SUBMIT accepts
 * nothing more (it returns 0, "REAP, then retry").
 */
static inline u32 ss_ring_file_room(const struct ss_ring *r, u32 inflight, u32 queued)
{
	return inflight + queued >= r->n ? 0 : r->n - inflight - queued;
}

/*
 * Nothing is left to collect: every job was handed to done(), and every request's slot was seen
 * DONE and its buffer wiped. An answer can be here before its own request's status, so a caller
 * that stops reaping while only inflight is 0 would leave that request in the buffer.
 */
static inline int ss_ring_idle(const struct ss_ring *r)
{
	return !r->inflight && r->h_head == r->h_tail;
}

void ss_ring_unreserve(struct ss_ring *r);
int ss_ring_commit(struct ss_ring *r, void *owner, void *priv, u32 len);
void ss_ring_doorbell(struct ss_ring *r);

/*
 * Collects what the card finished and hands it to done(). On a ring error or a passed deadline it
 * fails every job in flight, soft-resets the card and starts the rings again. Returns how many
 * completions it delivered, or -ENODEV / -ETIMEDOUT once the card is dead.
 */
int ss_ring_reap(struct ss_ring *r);

/* Sends one op-0 job and waits: SS_RING_IMAGE_* or a negative errno. Call once, after init. */
int ss_ring_probe_image(struct ss_ring *r);

/* Stops the card (soft reset), ends its DMA (dma_off), fails every job in flight with err, wipes
 * every buffer, and marks the ring dead. After it, the memory may be freed. May sleep.
 * Returns 0 if the soft reset finished, now or before. Otherwise -ETIMEDOUT (it never did) or
 * -ENODEV (the card read all ones): the card must be reprogrammed before the next load.
 */
int ss_ring_shutdown(struct ss_ring *r, int err);

/*
 * Interrupts (register map v3, plan 6.B). irq_enable clears IRQ_PEND and writes IRQ_EN = mask
 * (SSDMA_IRQ_C2H, SSDMA_IRQ_HALT; 0 turns it off); every restart after a recovery writes it again,
 * since a soft reset clears IRQ_EN. -EOPNOTSUPP on a v2 card.
 *
 * ss_ring_irq is an MSI's work: clear IRQ_PEND's completion bit, read IRQ_PEND, reap. The read does
 * three things. It carries the clear to the card before the reap looks at memory; its answer
 * pushes every status that is already on the link into memory; and it shows a halt, whose bit the
 * clear leaves alone. So a completion after the clear makes a fresh edge, because the card lets a
 * clear win over a set in the same cycle (SsDmaRegs), and one before it is found by the reap, with
 * one gap: PF_PCIE answers a status write before it sends it, and sends a register read's
 * completion before writes it holds (DS50003188K, 1.4.2 and 1.4.2.1). A status still in there when
 * the read is answered is missed, and its job waits for the next interrupt or the caller's
 * watchdog reap. ss 6's handler, with two reads and a reap before them, had the same gap. A debug
 * driver counts it (wd_missed in SS_IOC_DBG_TIMES). One slow read an interrupt now (ss 7.C). A
 * halt the reap didn't already
 * recover from (a descriptor fetch error leaves no status to find) recovers here. Returns the
 * completions delivered, or a negative errno once the card is dead.
 *
 * ss_ring_irq_hold sets the card's hold-off (register map v4): after an interrupt, at least us
 * microseconds to the next, so completions share one. 0 turns it off. Kept across recoveries.
 * -EOPNOTSUPP before v4, -EINVAL above SS_RING_HOLD_MAX.
 */
#define SS_RING_HOLD_MAX 1023u
int ss_ring_irq_hold(struct ss_ring *r, u32 us);
int ss_ring_irq_enable(struct ss_ring *r, u32 mask);
int ss_ring_irq(struct ss_ring *r);

/*
 * The recovery test's wedged card (plan 6.C; reached only through debug builds' SS_IOC_DBG_HOLD).
 * From now until the next reset, finished C2H buffers are reposted in memory but the card isn't
 * told (no C2H TAIL write), so it runs out of them, jobs pass their deadline and the ring recovers
 * as it does from a wedged card. The reset clears the hold.
 */
void ss_ring_dbg_hold(struct ss_ring *r);

/*
 * A ring error on demand (plan 6.D; reached only through debug builds' SS_IOC_DBG_RESET): the ring
 * recovers now, exactly as from a real one, so a test can land the soft reset while the engine is
 * working. Every job in flight fails EIO. 0, or a negative errno once the card is dead.
 */
int ss_ring_dbg_reset(struct ss_ring *r);

/*
 * The ML-KEM engines' registers (ss 7.D; reached only through debug builds' SS_IOC_DBG_ENG).
 * mask < 0 and reset 0 write nothing; otherwise mask goes to ENG_EN and reset to ENG_RESET. v
 * takes ENG_COUNT, ENG_EN, ENG_STATUS, ENG_FAULTS and the eight ENG_JOBS words. -EOPNOTSUPP
 * without engines, before anything is written. ENG_EN outlives a soft reset, so a recovery
 * keeps it. ss_ring_init() switches every engine on again: a mask lasts until the driver reloads.
 */
#define SS_RING_ENG_WORDS 12
int ss_ring_dbg_eng(struct ss_ring *r, int mask, u32 reset, u64 v[SS_RING_ENG_WORDS]);

#endif
