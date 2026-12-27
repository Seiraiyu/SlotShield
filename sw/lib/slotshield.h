/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* slotshield.h: libslotshield, the userspace side of the SlotShield card (design 1765, "The
   library"). Layer 1 moves job packets through /dev/slotshield<N> or any backend. Layer 2 is
   ML-KEM-768 in ss 5's job format (design 1738). A context is one open file: use one per thread.
   The caller supplies every seed (d, z, m); the library draws no randomness (ss 8's provider does,
   from getrandom()). After any negative return from layer 2's transport, close the context:
   every call but ss_close then returns -EIO. */
#ifndef SLOTSHIELD_H
#define SLOTSHIELD_H

#include <stddef.h>
#include <stdint.h>

#include "uapi/slotshield.h"

#define SS_DEFAULT_DEV "/dev/slotshield0"

#define SS_EK_BYTES 1184
#define SS_DK_BYTES 2400
#define SS_CT_BYTES 1088
#define SS_KEY_BYTES 32
#define SS_SEED_BYTES 32

typedef struct ss_ctx ss_ctx;

/* How a context reaches a card. The kernel backend is built in; tests and the tool add a fake. */
struct ss_backend {
  int (*info)(void *b, struct ss_info *out);                              /* 0 or -errno */
  int (*submit)(void *b, const struct ss_job *jobs, unsigned n);          /* accepted, or -errno */
  int (*reap)(void *b, struct ss_cpl *out, unsigned max, unsigned min, uint64_t timeout_ns);
  int (*fd)(void *b);                                                     /* for poll(), or -1 */
  void (*close)(void *b);
};

/* Layer 1 */
ss_ctx *ss_open(const char *path); /* NULL: SS_DEFAULT_DEV. Returns NULL with errno on failure */
ss_ctx *ss_open_backend(const struct ss_backend *ops, void *b);
void ss_close(ss_ctx *ctx);
int ss_info(ss_ctx *ctx, struct ss_info *out);
int ss_submit(ss_ctx *ctx, const struct ss_job *jobs, unsigned n); /* accepted (0..n) or -errno */
int ss_reap(ss_ctx *ctx, struct ss_cpl *out, unsigned max, unsigned min, uint64_t timeout_ns);
int ss_fd(ss_ctx *ctx);

/* Layer 2. Each returns SS_OK, SS_EK_INVALID, SS_DK_INVALID, or a negative errno: -EPROTO when the
   card's answer isn't a valid engine response (a loopback image, a framing status), -ETIMEDOUT,
   -EIO or -ENODEV from the driver, -EBUSY when the rings stayed full. A tampered ciphertext gives
   SS_OK and FIPS 203's implicit-rejection key, exactly as the card does. */
enum { SS_OK = 0, SS_EK_INVALID = 1, SS_DK_INVALID = 2 };
enum { SS_OP_KEYGEN = 1, SS_OP_ENCAPS = 2, SS_OP_DECAPS = 3, SS_OP_CHECK_EK = 4, SS_OP_CHECK_DK = 5 };

int ss_mlkem768_keygen(ss_ctx *ctx, const uint8_t d[32], const uint8_t z[32], uint8_t ek[1184],
                       uint8_t dk[2400]);
int ss_mlkem768_encaps(ss_ctx *ctx, const uint8_t ek[1184], const uint8_t m[32], uint8_t c[1088],
                       uint8_t k[32]);
int ss_mlkem768_decaps(ss_ctx *ctx, const uint8_t dk[2400], const uint8_t c[1088], uint8_t k[32]);
int ss_mlkem768_check_ek(ss_ctx *ctx, const uint8_t ek[1184]);
int ss_mlkem768_check_dk(ss_ctx *ctx, const uint8_t dk[2400]);

/* Many operations at once, in windows of up to 64 on the card. a/b are the inputs and x/y the
   outputs, in the single calls' order: keygen d, z -> ek, dk; encaps ek, m -> c, k; decaps dk,
   c -> k; check_ek ek; check_dk dk. Every op's result is set. Returns 0, or -errno if the
   transport failed (then close the context). */
struct ss_mlkem768_op {
  unsigned op; /* SS_OP_* */
  const uint8_t *a, *b;
  uint8_t *x, *y;
  int result;
};
int ss_mlkem768_batch(ss_ctx *ctx, struct ss_mlkem768_op *ops, size_t n);

#endif
