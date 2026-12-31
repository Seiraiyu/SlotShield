/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0 */
/*
 * uapi/slotshield.h: the SlotShield driver's interface to userspace (design 1765, "The char device
 * and its UAPI"). /dev/slotshield<N> moves job packets: SUBMIT copies requests onto the card's
 * rings, REAP returns completions, poll() says POLLIN when one is ready. The driver reads nothing
 * in a packet but its tag (header bytes 4-7); the format is the library's (ss 5's job format).
 * SUBMIT returns how many jobs it accepted, in order: 0 means the rings are full, or this file
 * already holds ring_slots jobs on the card or finished and unreaped (REAP, then retry), and a
 * negative errno means the first job couldn't go. REAP writes each response to the
 * out address given at SUBMIT, in the caller's memory, so an open file belongs to one process:
 * don't share it across fork() or SCM_RIGHTS. Bump SS_UAPI_VERSION on any change; the library
 * refuses a mismatch.
 */
#ifndef _UAPI_SLOTSHIELD_H
#define _UAPI_SLOTSHIELD_H

#include <linux/ioctl.h>
#include <linux/types.h>

#define SS_UAPI_VERSION 5
#define SS_MAX_JOB_BYTES 4096 /* one bounce buffer: every request and response fits */
#define SS_MAX_BATCH 256      /* jobs per SUBMIT, completions per REAP */

#define SS_IMAGE_UNKNOWN 0
#define SS_IMAGE_LOOPBACK 1 /* ss 4's loopback: a packet comes back as it went */
#define SS_IMAGE_ENGINE 2   /* ss 5's ML-KEM-768 engine */

#define SS_MODE_POLL 1 /* a kernel thread reaps while jobs are in flight */
#define SS_MODE_IRQ 2  /* the card's MSI wakes the reaper (register map v3, plan 6.B) */

#define SS_INFO_DEAD 1u /* flags: the card was removed or stopped answering MMIO */

struct ss_info {
	__u32 uapi_version;
	__u32 regs_version; /* BAR0 ID's low half: 2 to 4 */
	__u64 bar0_id;
	__u32 image;	    /* SS_IMAGE_* */
	__u32 mode;	    /* SS_MODE_* */
	__u32 ring_slots;   /* jobs the card can hold at once */
	__u32 max_job_bytes;
	__u32 flags;	    /* SS_INFO_* */
	__u32 inflight;
	__u64 submitted;
	__u64 completed;
	__u64 timeouts;
	__u64 resets;
	__u64 ring_errors;
	__u64 irqs;
	__u64 mid_answer; /* resets that found an answer, whole or part, without its status (version 3) */
	__u32 irq_hold_us; /* least time between two interrupts, 0 if none (version 4) */
	__u32 reserved;	   /* 0 */
};

struct ss_job {
	__u64 user_tag; /* returned in the completion */
	__u64 in;	/* the request: in_len bytes, 8 to SS_MAX_JOB_BYTES, a multiple of 8 */
	__u64 out;	/* where REAP writes the response, at most out_len bytes */
	__u32 in_len;
	__u32 out_len;
};

struct ss_submit {
	__u64 jobs; /* n struct ss_job */
	__u32 n;    /* 1 to SS_MAX_BATCH */
	__u32 flags; /* 0 */
};

struct ss_cpl {
	__u64 user_tag;
	__s32 err; /* 0, or EMSGSIZE (truncated to out_len), ETIMEDOUT, EIO, ENODEV, EFAULT */
	__u32 len; /* the response's full length */
};

#define SS_REAP_FOREVER (~(__u64)0)

struct ss_reap {
	__u64 cpls;	  /* room for max struct ss_cpl */
	__u64 timeout_ns; /* how long to wait for min completions; SS_REAP_FOREVER */
	__u32 max;	  /* 1 to SS_MAX_BATCH */
	__u32 min;	  /* 0: don't wait */
};

#define SS_IOC_MAGIC 0xC5
#define SS_IOC_INFO _IOR(SS_IOC_MAGIC, 0, struct ss_info)
#define SS_IOC_SUBMIT _IOW(SS_IOC_MAGIC, 1, struct ss_submit)
#define SS_IOC_REAP _IOW(SS_IOC_MAGIC, 2, struct ss_reap)
/* Debug builds of the driver only (SS_DEBUG; plan 6.C's recovery test); others answer ENOTTY. From
   now until the card's next reset, finished C2H buffers aren't given back to the card, so jobs pass
   their deadline and the driver resets the card as it would a wedged one. Version 2 added it. */
#define SS_IOC_DBG_HOLD _IO(SS_IOC_MAGIC, 3)
/* Debug builds only (plan 6.D): the driver recovers now, as from a ring error. Every job in flight
   fails EIO, the card is soft-reset and the rings start again. Version 3 added it. */
#define SS_IOC_DBG_RESET _IO(SS_IOC_MAGIC, 4)
/* Debug builds only (ss 7.C, version 4). TUNE sets the interrupt hold-off, zeroes the time counters
   and turns them on or off; TIMES reads them. Each is a sum over all threads since that TUNE. */
#define SS_DBG_KEEP (~(__u32)0)
struct ss_dbg_tune {
	__u32 irq_hold_us; /* 0 to 1023, or SS_DBG_KEEP */
	__u32 timing;	   /* 1: count */
};
struct ss_dbg_times {
	__u64 submits;
	__u64 jobs;	   /* accepted by them */
	__u64 submit_ns;   /* in SUBMIT, waiting for its locks included */
	__u64 copy_ns;	   /* of it, copying requests (outside the ring's lock) */
	__u64 irqs;
	__u64 irq_ns;	   /* in the interrupt thread's handler */
	__u64 irq_wait_ns; /* of it, waiting for the ring's lock */
	__u64 mmio_reads;
	__u64 mmio_ns;	   /* in register reads */
	__u64 ticks;	   /* the kernel thread's rounds */
	__u64 wd_jobs;	   /* interrupt mode: finished jobs that thread found before the handler did */
	__u64 wd_missed;   /* of them, with no interrupt on its way (IRQ_PEND's bit clear) */
};
#define SS_IOC_DBG_TUNE _IOW(SS_IOC_MAGIC, 5, struct ss_dbg_tune)
#define SS_IOC_DBG_TIMES _IOR(SS_IOC_MAGIC, 6, struct ss_dbg_times)
/* Debug builds only (ss 7.D, version 5): the card's ENG_* registers. First writes what set names, then
   reads them all back. EOPNOTSUPP on an image without engine registers (count would be 0). */
#define SS_DBG_ENG_EN 1u    /* set: write en */
#define SS_DBG_ENG_RESET 2u /* set: reset the engines in reset; their jobs are answered ENGINE_FAULT */
struct ss_dbg_eng {
	__u32 set;
	__u8 en;	/* bit k: engine k takes new jobs. In and out */
	__u8 reset;	/* in */
	__u8 count;	/* engines in the image */
	__u8 busy;	/* bit k: a job waits or computes in engine k */
	__u8 off;	/* bit k: switched itself off after three deadlines in a row */
	__u8 pad[3];
	__u8 faults[8]; /* deadlines passed, stops at 255 */
	__u32 jobs[8];	/* answers computed since the last soft reset */
};
#define SS_IOC_DBG_ENG _IOWR(SS_IOC_MAGIC, 7, struct ss_dbg_eng)

#endif
