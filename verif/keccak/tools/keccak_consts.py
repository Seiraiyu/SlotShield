#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
"""keccak_consts.py: derive Keccak-f[1600]'s round constants and rho offsets from FIPS 202
(design 1630, "Datapath and control"; plan ss 2.B Task 2) and print them as the SystemVerilog
localparam tables of rtl/keccak/ssKeccakPkg.sv.

  python3 -I verif/keccak/tools/keccak_consts.py verif/kat/vectors/fips202_shake128.hex

Before printing, it checks itself: the tables drive a direct transcription of FIPS 202 section 3
(theta, rho, pi, chi, iota, Algorithm 7), and SHAKE128 of the empty message must equal NIST's
answer in our pinned ACVP file (the SSKH record with a 0-byte message). Derivation aid only:
it is not shipped and no CI job runs it; the Subaya benches prove the committed tables."""
import sys

MASK = (1 << 64) - 1


def rc_bit(t):
    """FIPS 202 Algorithm 5: rc(t), the output of the degree-8 LFSR x^8 + x^6 + x^5 + x^4 + 1."""
    if t % 255 == 0:
        return 1
    r = [1, 0, 0, 0, 0, 0, 0, 0]
    for _ in range(t % 255):
        r = [0] + r
        r[0] ^= r[8]
        r[4] ^= r[8]
        r[5] ^= r[8]
        r[6] ^= r[8]
        r = r[:8]
    return r[0]


def round_constant(ir):
    """FIPS 202 Algorithm 6, step 3: RC[2^j - 1] = rc(j + 7 ir) for j = 0..6 (l = 6, w = 64)."""
    rc = 0
    for j in range(7):
        rc |= rc_bit(j + 7 * ir) << ((1 << j) - 1)
    return rc


def rho_offsets():
    """FIPS 202 Algorithm 2: lane (x, y) rotates by (t + 1)(t + 2)/2 mod 64; lane (0, 0) by 0."""
    off = [0] * 25
    x, y = 1, 0
    for t in range(24):
        off[x + 5 * y] = ((t + 1) * (t + 2) // 2) % 64
        x, y = y, (2 * x + 3 * y) % 5
    return off


RC = [round_constant(i) for i in range(24)]
RHO = rho_offsets()


def rol(v, n):
    return ((v << n) | (v >> (64 - n))) & MASK if n else v


def keccak_f(a):
    """FIPS 202 Algorithm 7 on 25 lanes, lane (x, y) at index x + 5y, using the derived tables."""
    for ir in range(24):
        c = [a[x] ^ a[x + 5] ^ a[x + 10] ^ a[x + 15] ^ a[x + 20] for x in range(5)]
        d = [c[(x - 1) % 5] ^ rol(c[(x + 1) % 5], 1) for x in range(5)]
        a = [a[i] ^ d[i % 5] for i in range(25)]                          # theta
        a = [rol(a[i], RHO[i]) for i in range(25)]                         # rho
        a = [a[((x + 3 * y) % 5) + 5 * x] for y in range(5) for x in range(5)]  # pi
        a = [a[i] ^ (~a[(i % 5 + 1) % 5 + 5 * (i // 5)] & a[(i % 5 + 2) % 5 + 5 * (i // 5)])
             for i in range(25)]                                           # chi
        a[0] ^= RC[ir]                                                     # iota
    return a


def shake128_empty_first_word():
    a = [0] * 25
    a[0] ^= 0x1F                 # SHAKE domain bits 1111 and pad10*1's first 1, at byte 0
    a[20] ^= 1 << 63             # pad10*1's last 1, the last byte of the 168-byte rate
    return keccak_f(a)[:2]


def nist_shake128_empty(path):
    """The first two output words of the SSKH record with a 0-byte message (SHAKE-128-1.0 tcId 1392)."""
    w = [int(line, 16) for line in open(path) if line.strip() and not line.startswith("//")]
    if (w[0] & 0xFFFFFFFF) != 0x484B5353 or (w[0] >> 40) & 0xFF != 2:
        sys.exit(f"{path}: not an SSKH SHAKE128 file")
    p = 2
    for _ in range(w[1] & 0xFFFFFFFF):
        mb, ob = w[p + 1] & 0xFFFFFFFF, w[p + 1] >> 32
        mw, ow = (mb + 7) // 8, (ob + 7) // 8
        if mb == 0 and ob >= 16:
            return w[p + 2 + mw:p + 2 + mw + 2], w[p] & 0xFFFFFFFF
        p += 2 + mw + ow
    sys.exit(f"{path}: no 0-byte message with at least 16 output bytes")


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    want, tcid = nist_shake128_empty(sys.argv[1])
    got = shake128_empty_first_word()
    if got != want:
        sys.exit(f"self-check FAILED: SHAKE128('') = {got[0]:016x} {got[1]:016x}, NIST tcId {tcid} says "
                 f"{want[0]:016x} {want[1]:016x}")
    print(f"// keccak_consts.py: self-check passed (SHAKE128 of the empty message = NIST tcId {tcid}).")
    print("  // Round constants RC[ir], FIPS 202 Algorithms 5 and 6.")
    print("  localparam bit [63:0] RC [24] = '{")
    for i in range(24):
        print(f"    64'h{RC[i] >> 32:08X}_{RC[i] & 0xFFFFFFFF:08X}{',' if i < 23 else ' '}  // ir = {i}")
    print("  };")
    print("  // rho offsets, FIPS 202 Algorithm 2, by lane x + 5y.")
    print("  localparam int unsigned RHO [25] = '{")
    for y in range(5):
        row = "".join(f"{RHO[x + 5 * y]},".ljust(4) for x in range(5)).rstrip()   # left-aligned: svlint style_indent
        print(f"    {(row if y < 4 else row[:-1] + ' ').ljust(19)}  // y = {y}, x = 0..4")
    print("  };")


if __name__ == "__main__":
    main()
