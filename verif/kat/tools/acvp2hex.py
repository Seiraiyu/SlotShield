#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
"""acvp2hex: NIST ACVP-Server vectors -> SlotShield hex files.

Design 1595 ("Vector files"): ML-KEM-768 cases, fixed-length SSKV records.
Design 1630 ("FIPS 202 vectors"): byte-aligned SHA3-256/512 and SHAKE128/256
AFT and VOT cases, variable-length SSKH records. Standard library only.

usage: python3 -I verif/kat/tools/acvp2hex.py <json-files-dir> <out-dir>

<json-files-dir> holds <ACVP dir>/internalProjection.json for every
directory in SOURCES, fetched from ACVP-Server at PIN. Each file's sha256 must
match SOURCES, or nothing is written.

ML-KEM output: one file per ACVP function, read by $readmemh (IEEE 1800-2017 21.4):
  header   16 bytes: "SSKV", version 1, function code, 0, 0,
                     case count (u32 LE), record length (u32 LE)
  records  count x record length bytes, each preceded by a // comment
  trailer  "END!"
  record   tcId (u32 LE), tgId (u16 LE), revision (0 FIPS203, 1 FIPS203-tr1),
           flag (decaps: 1 = seed key format; ek/dk checks: 1 = expected to pass),
           then the fields in FIELDS order, FIPS 203 byte order.

FIPS 202 output: fips202_<mode>.hex, one 64-bit word per line, read by $readmemh
into a bit [63:0] memory. Byte j of a word is bits [8j+7:8j] (FIPS 202 B.1 lane
order, and the Keccak core's port order), so a line prints the bytes reversed.
  header   word 0: "SSKH", version 1, mode (0 SHA3-256, 1 SHA3-512, 2 SHAKE128,
                   3 SHAKE256), 0, 0
           word 1: case count (u32 LE), total words in the file (u32 LE)
  records  each preceded by a // comment
           word 0: tcId (u32 LE), tgId (u16 LE), revision (0 = 1.0/2.0, 1 = FIPS202),
                   test type (0 AFT, 1 VOT)
           word 1: message bytes (u32 LE), output bytes (u32 LE)
           then the message, then NIST's digest, each zero-padded to whole words
  trailer  "END!", 0, 0, 0, 0
Only cases whose message and output lengths are whole bytes are kept (FIPS 203
hashes only byte arrays); MCT and LDT groups are skipped.
"""
import hashlib
import json
import os
import struct
import sys

PIN = "3adf0837732eab0f801b387692b2db2166687208"
SOURCES = {
    "ML-KEM-keyGen-FIPS203": "1708c2d54d17a53577cd56694c002ef7a6687baaf05d567a077fee770a56d713",
    "ML-KEM-encapDecap-FIPS203": "42d4cf0816c9998fd43259ffd28773944be096a94dff2140346fa3f6de75f055",
    "ML-KEM-encapDecap-FIPS203-tr1": "3458d9c7418d450bda9a739453c3d2cfcb420998892d35dde1777ddcf2febbcd",
    "SHA3-256-2.0": "dba4689436c7e440e61dc517210def3e8e09e50c0e9eff29ea66d89bdd0f2c63",
    "SHA3-512-2.0": "b0521468a178f7fd362d63319aa69b708885d08f0c71cee99ac70729f5bdf64b",
    "SHAKE-128-FIPS202": "1cbebb33db1f7e86ca265f89705dfac95cf90e8e0807b378e088af42cd0ae5db",
    "SHAKE-128-1.0": "ec2f9da6b146ae58fde2b73e552d3b29753fdfce7e05fbbb66329a075fa5d103",
    "SHAKE-256-FIPS202": "a9348d17e009cad62a2baa70160353f5bca936a27116f60dd5811f39b91c6991",
    "SHAKE-256-1.0": "94d0992ed2acbebe45f359cb1ffaceaf881a170339935ba9d2d36c8388005d26",
}
MLKEM_SOURCES = [n for n in SOURCES if n.startswith("ML-KEM-")]
# FIPS 202 mode -> (code, ACVP algorithm, source directories); codes match ssKeccakPkg::mode_e
MODES = {
    "sha3_256": (0, "SHA3-256", ["SHA3-256-2.0"]),
    "sha3_512": (1, "SHA3-512", ["SHA3-512-2.0"]),
    "shake128": (2, "SHAKE-128", ["SHAKE-128-FIPS202", "SHAKE-128-1.0"]),
    "shake256": (3, "SHAKE-256", ["SHAKE-256-FIPS202", "SHAKE-256-1.0"]),
}
REVISION202 = {"1.0": 0, "2.0": 0, "FIPS202": 1}
TESTTYPE202 = {"AFT": 0, "VOT": 1}
PARAM = "ML-KEM-768"
REVISION = {"FIPS203": 0, "FIPS203-tr1": 1}
SEED, EK, DK, CT, SS = 32, 1184, 2400, 1088, 32
# function -> (code, ACVP function name, fields as (json key, bytes))
FUNCS = {
    "keygen":  (1, None, [("d", SEED), ("z", SEED), ("ek", EK), ("dk", DK)]),
    "encaps":  (2, "encapsulation", [("ek", EK), ("m", SEED), ("c", CT), ("k", SS)]),
    "decaps":  (3, "decapsulation", [("d", SEED), ("z", SEED), ("dk", DK), ("c", CT), ("k", SS)]),
    "ekcheck": (4, "encapsulationKeyCheck", [("ek", EK)]),
    "dkcheck": (5, "decapsulationKeyCheck", [("dk", DK)]),
}


def die(msg):
    sys.exit("acvp2hex: " + msg)


def load(src_dir, name):
    path = os.path.join(src_dir, name, "internalProjection.json")
    with open(path, "rb") as f:
        raw = f.read()
    got = hashlib.sha256(raw).hexdigest()
    if got != SOURCES[name]:
        die(f"{path}: sha256 {got}, expected {SOURCES[name]} (ACVP-Server {PIN})")
    j = json.loads(raw)
    if not name.startswith("ML-KEM-"):
        if j.get("revision") not in REVISION202:
            die(f"{path}: unknown revision {j.get('revision')!r}")
        return j
    if j.get("revision") not in REVISION:
        die(f"{path}: unknown revision {j.get('revision')!r}")
    return j


def field(test, key, n, optional):
    if key not in test:
        if optional:
            return bytes(n)
        die(f"tcId {test['tcId']}: no field {key!r}")
    b = bytes.fromhex(test[key])
    if len(b) != n:
        die(f"tcId {test['tcId']}: {key} is {len(b)} bytes, expected {n}")
    return b


def records(docs, fn):
    code, acvp_fn, fields = FUNCS[fn]
    for j in docs:
        if (fn == "keygen") != (j["mode"] == "keyGen"):
            continue
        rev = REVISION[j["revision"]]
        for g in j["testGroups"]:
            if g["parameterSet"] != PARAM or g.get("function") != acvp_fn:
                continue
            fmt = g.get("keyFormat", "none")
            for t in g["tests"]:
                if t.get("deferred"):
                    die(f"tcId {t['tcId']}: deferred test, no expected values")
                if fn == "decaps":
                    flag = 1 if fmt == "seed" else 0
                elif fn in ("ekcheck", "dkcheck"):
                    flag = 1 if t["testPassed"] else 0
                else:
                    flag = 0
                body = struct.pack("<IHBB", t["tcId"], g["tgId"], rev, flag)
                for key, n in fields:
                    # d and z exist only for tr1 decaps; FIPS203 decaps uses the expanded key
                    body += field(t, key, n, optional=(fn == "decaps" and key in ("d", "z") and flag == 0))
                note = (f"tcId={t['tcId']} tgId={g['tgId']} rev={j['revision']} {g['testType']} "
                        f"{acvp_fn or 'keyGen'} keyFormat={fmt} reason={t.get('reason', '-')}")
                yield (j["revision"], g["tgId"], fmt), t["tcId"], note, body


def hexlines(b):
    return [" ".join(f"{x:02x}" for x in b[i:i + 32]) for i in range(0, len(b), 32)]


def words(b):
    """b zero-padded to whole 64-bit words, each little-endian (byte 0 lowest)."""
    b = b + bytes(-len(b) % 8)
    return [int.from_bytes(b[i:i + 8], "little") for i in range(0, len(b), 8)]


def fips202_records(docs, mode):
    code, alg, dirs = MODES[mode]
    for name in dirs:
        j = docs[name]
        if j.get("algorithm") != alg:
            die(f"{name}: algorithm {j.get('algorithm')!r}, expected {alg!r}")
        rev = REVISION202[j["revision"]]
        for g in j["testGroups"]:
            tt = g["testType"]
            if tt not in TESTTYPE202:
                continue  # MCT and LDT: out of scope (design 1630, "FIPS 202 vectors")
            for t in g["tests"]:
                outbits = t.get("outLen", 256 if mode == "sha3_256" else 512 if mode == "sha3_512" else None)
                if outbits is None:
                    die(f"{name} tcId {t['tcId']}: no outLen")
                if t["len"] % 8 or outbits % 8:
                    continue  # bit-oriented: out of scope
                msg = bytes.fromhex(t["msg"])
                md = bytes.fromhex(t["md"])
                if len(msg) != t["len"] // 8 or len(md) != outbits // 8:
                    die(f"{name} tcId {t['tcId']}: msg or md length disagrees with len/outLen")
                body = [t["tcId"] | g["tgId"] << 32 | rev << 48 | TESTTYPE202[tt] << 56,
                        len(msg) | len(md) << 32] + words(msg) + words(md)
                note = (f"tcId={t['tcId']} tgId={g['tgId']} {name} {tt} "
                        f"msg={len(msg)}B out={len(md)}B")
                yield (name, g["tgId"], tt), t["tcId"], note, body


def write_fips202(docs, out_dir):
    for mode, (code, alg, dirs) in MODES.items():
        recs = list(fips202_records(docs, mode))
        if not recs:
            die(f"{mode}: no byte-aligned cases")
        keys = [(grp[0], tc) for grp, tc, _, _ in recs]
        if len(set(keys)) != len(keys):
            die(f"{mode}: duplicate tcId within a source")
        total = 2 + sum(len(body) for _, _, _, body in recs) + 1
        lines = [f"// SlotShield FIPS 202 vectors: {alg} (design 1630). Generated by",
                 f"// verif/kat/tools/acvp2hex.py from NIST ACVP-Server {PIN}; see VENDOR.md.",
                 "// header",
                 f"{int.from_bytes(b'SSKH' + bytes([1, code, 0, 0]), 'little'):016x}",
                 f"{len(recs) | total << 32:016x}"]
        groups = {}
        for grp, _, note, body in recs:
            groups[grp] = groups.get(grp, 0) + 1
            lines.append("// " + note)
            lines += [f"{w:016x}" for w in body]
        lines.append("// trailer")
        lines.append(f"{int.from_bytes(b'END!' + bytes(4), 'little'):016x}")
        assert len([x for x in lines if not x.startswith("//")]) == total
        path = os.path.join(out_dir, f"fips202_{mode}.hex")
        with open(path, "w") as f:
            f.write("\n".join(lines) + "\n")
        print(f"{path}: {len(recs)} cases, {total} words")
        for (name, tg, tt), n in groups.items():
            print(f"  {name} tgId={tg} {tt}: {n}")


def main():
    if len(sys.argv) != 3:
        die("usage: acvp2hex.py <json-files-dir> <out-dir>")
    src_dir, out_dir = sys.argv[1], sys.argv[2]
    loaded = {name: load(src_dir, name) for name in SOURCES}
    docs = [loaded[name] for name in MLKEM_SOURCES]
    os.makedirs(out_dir, exist_ok=True)
    for fn, (code, _, fields) in FUNCS.items():
        reclen = 8 + sum(n for _, n in fields)
        recs = list(records(docs, fn))
        ids = [tc for _, tc, _, _ in recs]
        if len(set(ids)) != len(ids):
            die(f"{fn}: duplicate tcId")
        if not recs:
            die(f"{fn}: no {PARAM} cases")
        lines = [f"// SlotShield ML-KEM-768 vectors: {fn} (design 1595). Generated by",
                 f"// verif/kat/tools/acvp2hex.py from NIST ACVP-Server {PIN}; see VENDOR.md.",
                 "// header"]
        lines += hexlines(b"SSKV" + struct.pack("<BBxxII", 1, code, len(recs), reclen))
        groups = {}
        for grp, _, note, body in recs:
            assert len(body) == reclen
            groups[grp] = groups.get(grp, 0) + 1
            lines.append("// " + note)
            lines += hexlines(body)
        lines.append("// trailer")
        lines += hexlines(b"END!")
        path = os.path.join(out_dir, f"mlkem768_{fn}.hex")
        with open(path, "w") as f:
            f.write("\n".join(lines) + "\n")
        print(f"{path}: {len(recs)} cases, {reclen}-byte records")
        for (rev, tg, fmt), n in groups.items():
            print(f"  {rev} tgId={tg} keyFormat={fmt}: {n}")
    write_fips202(loaded, out_dir)


if __name__ == "__main__":
    main()
