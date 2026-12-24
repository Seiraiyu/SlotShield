// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
/* ss_mlkem.h: ML-KEM-768 (FIPS 203, August 2024), one function per algorithm.
 * SlotShield golden model (design 1595). VERIFICATION ONLY: not constant-time,
 * not hardened, never shipped in the driver, library or provider.
 * Written from FIPS 203; not copied from any implementation.
 * */
#ifndef SS_MLKEM_H
#define SS_MLKEM_H

#include <stddef.h>
#include <stdint.h>

#define SS_MLKEM_N 256
#define SS_MLKEM_Q 3329
#define SS_MLKEM_K 3 /* ML-KEM-768 (FIPS 203 Table 2): eta1 = eta2 = 2, du = 10, dv = 4 */
#define SS_MLKEM768_EK_BYTES 1184
#define SS_MLKEM768_DK_BYTES 2400
#define SS_MLKEM768_CT_BYTES 1088

/* A polynomial in R_q or T_q; every coefficient is kept in [0, q). */
typedef struct { uint16_t c[SS_MLKEM_N]; } ss_poly;

/* Building blocks. ss 2 / ss 3 add DPI wrappers for these as they need them. */
void     ss_mlkem_byte_encode(uint8_t *b, const ss_poly *f, unsigned d);  /* Algorithm 5, 32*d bytes */
void     ss_mlkem_byte_decode(ss_poly *f, const uint8_t *b, unsigned d);  /* Algorithm 6 */
uint16_t ss_mlkem_compress(uint16_t x, unsigned d);                       /* §4.2.1, (4.7) */
uint16_t ss_mlkem_decompress(uint16_t y, unsigned d);                     /* §4.2.1, (4.8) */
void     ss_mlkem_sample_ntt(ss_poly *a, const uint8_t b[34]);            /* Algorithm 7 */
size_t   ss_mlkem_sample_ntt_stream(ss_poly *a, const uint8_t *b, size_t n); /* Algorithm 7's loop on b[0..n) */
void     ss_mlkem_sample_cbd2(ss_poly *f, const uint8_t b[128]);          /* Algorithm 8, eta = 2 */
void     ss_mlkem_ntt(ss_poly *f);                                        /* Algorithm 9 */
void     ss_mlkem_ntt_inv(ss_poly *f);                                    /* Algorithm 10 */
void     ss_mlkem_multiply_ntts(ss_poly *h, const ss_poly *f, const ss_poly *g); /* Algorithms 11, 12 */

/* ML-KEM-768. The host supplies d, z and m (the 2026-12-17 pivot), so these are
 * FIPS 203's deterministic _internal functions, exactly what ACVP tests. */
void ss_mlkem768_keygen_internal(uint8_t ek[1184], uint8_t dk[2400],
                                 const uint8_t d[32], const uint8_t z[32]);   /* Algorithm 16 */
void ss_mlkem768_encaps_internal(uint8_t k[32], uint8_t c[1088],
                                 const uint8_t ek[1184], const uint8_t m[32]); /* Algorithm 17 */
void ss_mlkem768_decaps_internal(uint8_t k[32], const uint8_t dk[2400],
                                 const uint8_t c[1088]);                       /* Algorithm 18 */
int  ss_mlkem768_ek_check(const uint8_t ek[1184]); /* §7.2 modulus check: 1 pass, 0 fail */
int  ss_mlkem768_dk_check(const uint8_t dk[2400]); /* §7.3 hash check: 1 pass, 0 fail */

/* The polynomial trace (design 1629 "UVM KAT-green"; plan ss 3.C). While armed, every
 * building-block call the ML-KEM functions make is one record: its kind, d, inputs and
 * output. A unit's op and a record's kind match one to one, so a record replays into the RTL
 * unchanged. Off, it costs one test per call and changes no output. */
#define SS_SAMPLE_NTT_MAX (24u * 168u) /* the most bytes ss_mlkem_sample_ntt squeezes */
#define SS_PTRACE_MAX 128              /* decaps makes 88 */
enum {
  SS_PT_NTT = 0, SS_PT_INTT, SS_PT_BASEMUL, SS_PT_BASEMUL_ACC, SS_PT_ADD, SS_PT_SUB,
  SS_PT_COMPRESS, SS_PT_DECOMPRESS, SS_PT_CBD, SS_PT_SAMPLE_NTT, SS_PT_KINDS
};
typedef struct {
  int kind;                            /* SS_PT_* */
  unsigned d;                          /* COMPRESS, DECOMPRESS: d; 0 otherwise */
  ss_poly f, g, a;                     /* inputs; a is BASEMUL_ACC's accumulator before */
  ss_poly out;                         /* the golden output */
  unsigned nbytes;                     /* CBD: 128; SAMPLE_NTT: bytes squeezed */
  unsigned used;                       /* SAMPLE_NTT: bytes consumed */
  uint8_t bytes[SS_SAMPLE_NTT_MAX];
} ss_ptrace_rec;

void ss_ptrace_begin(void);                 /* arm, and forget earlier records */
int ss_ptrace_end(void);                    /* disarm: records kept, or -1 on overflow */
const ss_ptrace_rec *ss_ptrace_get(int i);  /* NULL when i is out of range */

#endif
