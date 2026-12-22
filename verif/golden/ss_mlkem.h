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

#endif
