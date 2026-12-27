/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_ktypes.h: the kernel's fixed-width type names (u8..u64, s32) for userspace builds of
   sw/driver/ss_ring.c (plan 6.A decision 5). Kernel builds never see this file. */
#ifndef SS_KTYPES_H
#define SS_KTYPES_H

#include <stddef.h>
#include <stdint.h>

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef int32_t s32;

#endif
