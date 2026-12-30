/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_ghz.h: the core's clock, for ss-kemcost and ss-kemraw. */
#ifndef SS_GHZ_H
#define SS_GHZ_H
#include <stdint.h>
#include <time.h>

static uint64_t ns_of(clockid_t c) {
  struct timespec t;
  clock_gettime(c, &t);
  return (uint64_t)t.tv_sec * 1000000000u + (uint64_t)t.tv_nsec;
}

/* Each of these multiplications needs the one before it, and one takes 3 cycles, so 30 million take 90
   million cycles. 3 is uops.info's measurement for "IMUL R64, R64" with the same register twice, on Intel's
   performance cores (Arrow Lake-P included, where two different registers take 4) and on AMD's Zen.
   Efficiency cores need 4 or 5, so pin the process to a performance core. CPU time, not wall time: a
   neighbour that takes the core for a while doesn't count. */
static double ghz(void) {
  uint64_t x = 3, t = ns_of(CLOCK_THREAD_CPUTIME_ID);
  for (int i = 0; i < 3000000; i++)
    __asm__ volatile("imul %0,%0\n imul %0,%0\n imul %0,%0\n imul %0,%0\n imul %0,%0\n"
                     "imul %0,%0\n imul %0,%0\n imul %0,%0\n imul %0,%0\n imul %0,%0\n" : "+r"(x) : : "cc");
  return 90e6 / (double)(ns_of(CLOCK_THREAD_CPUTIME_ID) - t);
}
#endif
