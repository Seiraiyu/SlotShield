// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
/* ss_mlkem_prog_exec.h: the engine's program, run in C (design 1738, "Program-level KAT"; plan
 * ss 5.A). VERIFICATION ONLY: a reference model of the engine at job level, never shipped. */
#ifndef SS_MLKEM_PROG_EXEC_H
#define SS_MLKEM_PROG_EXEC_H

#include <stddef.h>
#include <stdint.h>

#include "../../../sw/include/ssmlkem_job.h"

/* One job packet (req_len bytes) through the program, as the engine does it. Writes the response
 * packet to rsp, which must hold SSMLKEM_RSP_WORDS_KEYGEN words, and returns its length in bytes. */
size_t ss_mlkem_prog_job(const uint8_t *req, size_t req_len, uint8_t *rsp);

/* The cycles a good job of op takes, from public data alone: op and the matrix seed rho (32 bytes; not
 * read for EKCHECK and DKCHECK). They are the counters the engine must put in its answer. This is the
 * one place that knows them: a later engine whose schedule differs changes what is behind it, not its
 * callers (design 1827). 0, or -1 for an unknown op. */
int ss_mlkem_prog_cycles(unsigned op, const uint8_t rho[32], uint32_t *sample_cycles, uint32_t *job_cycles);

/* op's first micro-op, or -1; and micro-op pc's wait mask, or -1 for one that has no unit (RESPOND, WIPE, END). */
int ss_mlkem_prog_first(unsigned op);
int ss_mlkem_prog_wait(int pc);

/* The cycles micro-op pc's unit takes from start to done; for a SAMPLE they depend on rho. */
uint32_t ss_mlkem_prog_unit(int pc, const uint8_t rho[32]);

/* Runs op's program on the sequencer's clock with these unit times (one per micro-op, in program order) and
 * counts the pairs that run at the same time although they share a unit, a slot, a memory port, a check
 * flag or a word that one of them writes. 0 when the wait masks do their job. The wait bits in drop_mask are
 * left out of micro-op drop_pc (0: none), so a test can see that a missing bit is found. */
unsigned ss_mlkem_prog_hazards(unsigned op, const uint32_t *unit_cycles, unsigned drop_pc, unsigned drop_mask);

/* The index of the first micro-op of this kind (SSMLKEM_U_*) in op's program, or -1. */
int ss_mlkem_prog_find(unsigned kind, unsigned op);

/* Test hooks: the index of a micro-op whose tail0 is flipped each time it runs (-1: none), and the
 * number of program faults seen (an operand outside its memory, a read of an empty slot, ...). */
extern int ss_prog_corrupt;
extern unsigned long ss_prog_faults;

#endif
