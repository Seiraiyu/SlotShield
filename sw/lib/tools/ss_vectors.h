/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_vectors.h: ss 1's NIST ACVP ML-KEM-768 vectors (verif/kat/vectors, SSKV v1, written by
   verif/kat/tools/acvp2hex.py). Record layouts, from the start of a record:
     keygen  [0,4) tcId, d at 8, z at 40, ek at 72, dk at 72+1184
     encaps  ek at 8, m at 8+1184, c at 8+1216, K at 8+1216+1088
     decaps  dk at 72, c at 72+2400, K at 72+2400+1088
     ekcheck ek at 8, byte 7 = 1 if valid;  dkcheck dk at 8, byte 7 = 1 if valid */
#ifndef SS_VECTORS_H
#define SS_VECTORS_H

#include <stdint.h>

struct ss_vecs {
  uint8_t *buf;
  const uint8_t *rec;
  unsigned count, len;
};

/* code: 1 keygen, 2 encaps, 3 decaps, 4 ekcheck, 5 dkcheck. 0, or -1 with a message on stdout. */
int ss_vecs_load(struct ss_vecs *v, const char *dir, const char *name, unsigned code);
void ss_vecs_free(struct ss_vecs *v);
const uint8_t *ss_vec(const struct ss_vecs *v, unsigned i);
uint32_t ss_le32(const uint8_t *b);

#endif
