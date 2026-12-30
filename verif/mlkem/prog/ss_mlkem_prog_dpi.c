// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
/* ss_mlkem_prog_dpi.c: the program interpreter as a DPI-C job model for the engine's UVM bench
 * (plan 5.B Task 2; design 1738, "The dynamic backstop"). One call runs one job packet through
 * ss_mlkem_prog_job and returns the response packet, whose word 1 carries the cycle model's
 * job_cycles and sample_cycles. Those come from the golden model's building blocks and the rho-only
 * SampleNTT stream, never from the engine, so a leaky engine can't hide its leak by misreporting.
 * Packed vectors, byte i at bits [8i+7:8i] (ss_golden_dpi.c's convention). Includes are relative
 * because a job's DPI files compile with no -I. VERIFICATION ONLY. */
#include <stddef.h>
#include <stdint.h>
#include "svdpi.h"
#include "ss_mlkem_prog_exec.h"

#define REQ_MAX (8u * SSMLKEM_REQ_WORDS_DECAPS)  /* 3496: ss_mlkem_model_pkg::SS_MODEL_REQ_BYTES */
#define RSP_MAX (8u * SSMLKEM_RSP_WORDS_KEYGEN)  /* 3600: ss_mlkem_model_pkg::SS_MODEL_RSP_BYTES */

/* Returns the response length in bytes, or 0 if req_bytes is out of range. */
int ss_mlkem_model_job(const svBitVecVal *req, int req_bytes, svBitVecVal *rsp) {
  static uint8_t q[REQ_MAX], r[RSP_MAX];
  size_t n;
  for (size_t w = 0; w < RSP_MAX / 4; w++) rsp[w] = 0;
  if (req_bytes < 0 || (unsigned)req_bytes > REQ_MAX) return 0;
  for (size_t i = 0; i < (size_t)req_bytes; i++) q[i] = (uint8_t)(req[i / 4] >> (8 * (i % 4)));
  n = ss_mlkem_prog_job(q, (size_t)req_bytes, r);
  for (size_t i = 0; i < n; i++) rsp[i / 4] |= (svBitVecVal)r[i] << (8 * (i % 4));
  return (int)n;
}

/* For ss_mlkem_seq_tb: micro-op pc's unit cycles, and the counters a job of op must report, for rho. */
static void get_rho(const svBitVecVal *v, uint8_t rho[32]) {
  for (unsigned i = 0; i < 32; i++) rho[i] = (uint8_t)(v[i / 4] >> (8 * (i % 4)));
}

int ss_mlkem_model_unit(int pc, const svBitVecVal *rho) {
  uint8_t r[32];
  get_rho(rho, r);
  return (int)ss_mlkem_prog_unit(pc, r);
}

int ss_mlkem_model_cycles(int op, const svBitVecVal *rho, int *sample_cycles, int *job_cycles) {
  uint8_t r[32];
  uint32_t s = 0, j = 0;
  int rc;
  get_rho(rho, r);
  rc = ss_mlkem_prog_cycles((unsigned)op, r, &s, &j);
  *sample_cycles = (int)s;
  *job_cycles = (int)j;
  return rc;
}

/* Program faults seen so far (an operand outside its memory, an empty slot read, ...): must stay 0. */
int ss_mlkem_model_faults(void) { return (int)ss_prog_faults; }
