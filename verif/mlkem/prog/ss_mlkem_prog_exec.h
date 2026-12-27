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

/* The index of the first micro-op of this kind (SSMLKEM_U_*) in op's program, or -1. */
int ss_mlkem_prog_find(unsigned kind, unsigned op);

/* Test hooks: the index of a micro-op whose tail0 is flipped each time it runs (-1: none), and the
 * number of program faults seen (an operand outside its memory, a read of an empty slot, ...). */
extern int ss_prog_corrupt;
extern unsigned long ss_prog_faults;

#endif
