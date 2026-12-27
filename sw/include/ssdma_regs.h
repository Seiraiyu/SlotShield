/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0 */
/* ssdma_regs.h: generated from rtl/dma/ssDmaPkg.sv by sw/include/gen_regs.py. Do not edit:
   bench-build fails when it differs from a fresh run. */
#ifndef SSDMA_REGS_H
#define SSDMA_REGS_H

#define SSDMA_BEAT_BYTES 0x8ULL
#define SSDMA_DESC_BYTES 0x20ULL
#define SSDMA_MAX_LEN 0x10000ULL
#define SSDMA_MAX_BURST_BEATS 0x20ULL
#define SSDMA_ID_H2C_DESC 0x0ULL
#define SSDMA_ID_H2C_DATA 0x1ULL
#define SSDMA_ID_C2H_DESC 0x2ULL
#define SSDMA_WID_H2C 0x0ULL
#define SSDMA_WID_C2H 0x1ULL
#define SSDMA_ST_DONE 0x80000000ULL
#define SSDMA_ST_ERR 0x40000000ULL
#define SSDMA_ST_EOP 0x20000000ULL
#define SSDMA_ERR_NONE 0x0ULL
#define SSDMA_ERR_LEN 0x1ULL
#define SSDMA_ERR_ADDR 0x2ULL
#define SSDMA_ERR_FETCH 0x3ULL
#define SSDMA_ERR_DATA 0x4ULL
#define SSDMA_ERR_STATUS 0x5ULL
#define SSDMA_R_ID 0x0ULL
#define SSDMA_OFF_R_ID 0x000u
#define SSDMA_R_SCRATCH 0x1ULL
#define SSDMA_OFF_R_SCRATCH 0x008u
#define SSDMA_R_LINK 0x2ULL
#define SSDMA_OFF_R_LINK 0x010u
#define SSDMA_R_CTRL 0x4ULL
#define SSDMA_OFF_R_CTRL 0x020u
#define SSDMA_R_STATUS 0x5ULL
#define SSDMA_OFF_R_STATUS 0x028u
#define SSDMA_R_CYCLES 0x6ULL
#define SSDMA_OFF_R_CYCLES 0x030u
#define SSDMA_R_H2C_BLK 0x4ULL
#define SSDMA_OFF_R_H2C_BLK 0x100u
#define SSDMA_R_C2H_BLK 0x8ULL
#define SSDMA_OFF_R_C2H_BLK 0x200u
#define SSDMA_C_BASE 0x0ULL
#define SSDMA_OFF_C_BASE 0x000u
#define SSDMA_C_LOG2 0x1ULL
#define SSDMA_OFF_C_LOG2 0x008u
#define SSDMA_C_TAIL 0x2ULL
#define SSDMA_OFF_C_TAIL 0x010u
#define SSDMA_C_HEAD 0x3ULL
#define SSDMA_OFF_C_HEAD 0x018u
#define SSDMA_C_BYTES 0x4ULL
#define SSDMA_OFF_C_BYTES 0x020u
#define SSDMA_C_BUSY 0x5ULL
#define SSDMA_OFF_C_BUSY 0x028u
#define SSDMA_C_ERR 0x6ULL
#define SSDMA_OFF_C_ERR 0x030u
#define SSDMA_ID_VALUE 0x5353504300000002ULL

#endif
