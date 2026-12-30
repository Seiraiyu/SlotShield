#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
"""bad_share.py <port>: X25519MLKEM768 key shares that a real client would never send.

It writes a TLS 1.3 ClientHello by hand (RFC 8446 4.1.2; group 0x11EC, whose share is the ML-KEM-768
key and then the X25519 key) and reads the server's first record: a ServerHello or an alert. No
handshake is finished, so no cryptography is needed here. One line per case:
  SHARE case=<name> answer=serverhello|alert:<number>|closed
"""
import os
import random
import socket
import struct
import sys

Q = 3329
EK, X = 1184, 32
R = random.Random(8)


def ek(first=None):
    """An encapsulation key: 768 numbers below q in 12 bits each, then 32 random bytes."""
    c = [R.randrange(Q) for _ in range(768)]
    if first is not None:
        c[0] = first
    out = bytearray()
    for a, b in zip(c[::2], c[1::2]):
        out += bytes((a & 255, a >> 8 | (b & 15) << 4, b >> 4))
    return bytes(out) + R.randbytes(32)


def x25519():
    return R.randbytes(31) + b"\x09"


def ext(kind, body):
    return struct.pack("!HH", kind, len(body)) + body


def vec(body, n=2):
    return len(body).to_bytes(n, "big") + body


def hello(share, group=0x11EC):
    exts = (
        ext(0, vec(b"\0" + vec(b"localhost")))
        + ext(10, vec(struct.pack("!H", group)))
        + ext(13, vec(struct.pack("!H", 0x0503)))  # ecdsa_secp384r1_sha384
        + ext(43, vec(b"\x03\x04", 1))
        + ext(51, vec(struct.pack("!H", group) + vec(share)))
    )
    body = b"\x03\x03" + os.urandom(32) + vec(os.urandom(32), 1) + vec(b"\x13\x02\x13\x01") + vec(b"\0", 1) + vec(exts)
    msg = b"\x01" + vec(body, 3)
    return b"\x16\x03\x01" + vec(msg)


def ask(port, record):
    with socket.create_connection(("127.0.0.1", port), 10) as s:
        s.sendall(record)
        head = b""
        while len(head) < 7:
            got = s.recv(7 - len(head))
            if not got:
                return "closed"
            head += got
    if head[0] == 21:
        return f"alert:{head[6]}"
    if head[0] == 22 and head[5] == 2:
        return "serverhello"
    return f"record:{head.hex()}"


good = ek() + x25519()
CASES = {
    "good": hello(good),
    "coefficient_q": hello(ek(Q) + x25519()),
    "all_ones": hello(b"\xff" * EK + x25519()),
    "one_short": hello(good[:-1]),
    "one_long": hello(good + b"\0"),
    "mlkem_only": hello(good[:EK]),
    "x25519_only": hello(good[EK:]),
    "empty": hello(b""),
    "x25519_zero": hello(ek() + bytes(32)),
    "other_group": hello(x25519(), 0x001D),
}

port = int(sys.argv[1])
for name in sys.argv[2:] or CASES:
    print(f"SHARE case={name} answer={ask(port, CASES[name])}", flush=True)
