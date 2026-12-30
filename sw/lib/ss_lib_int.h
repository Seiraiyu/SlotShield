/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_lib_int.h: libslotshield's private context; not installed. */
#ifndef SS_LIB_INT_H
#define SS_LIB_INT_H

#include "slotshield.h"

struct ss_ctx {
  const struct ss_backend *ops;
  void *b;
  uint32_t next_tag; /* layer 2's job tags */
  int broken;        /* a layer-2 transport error left jobs unreaped: only ss_close is safe */
  uint64_t slot_wait_ns, answer_wait_ns; /* layer 2's limits (ss_set_wait) */
};

#endif
