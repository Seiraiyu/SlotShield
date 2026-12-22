/* ss_mlkem.c: PLACEHOLDER (ss 1.A Task 3). Zeroes every output, so the KAT bench
 * fails on the first byte of the first case. Task 5 replaces this file.
 * SPDX-License-Identifier: Apache-2.0 */
#include <string.h>
#include "ss_mlkem.h"

void ss_mlkem768_keygen_internal(uint8_t ek[1184], uint8_t dk[2400], const uint8_t d[32], const uint8_t z[32]) {
  (void)d; (void)z;
  memset(ek, 0, 1184);
  memset(dk, 0, 2400);
}
void ss_mlkem768_encaps_internal(uint8_t k[32], uint8_t c[1088], const uint8_t ek[1184], const uint8_t m[32]) {
  (void)ek; (void)m;
  memset(k, 0, 32);
  memset(c, 0, 1088);
}
void ss_mlkem768_decaps_internal(uint8_t k[32], const uint8_t dk[2400], const uint8_t c[1088]) {
  (void)dk; (void)c;
  memset(k, 0, 32);
}
int ss_mlkem768_ek_check(const uint8_t ek[1184]) { (void)ek; return -1; }
int ss_mlkem768_dk_check(const uint8_t dk[2400]) { (void)dk; return -1; }
