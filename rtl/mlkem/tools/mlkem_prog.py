#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
"""mlkem_prog.py: the ML-KEM-768 engine's program (designs 1738 and 1828; plans 5.A and 7.B).

The program lives here twice. PROGRAMS has one micro-op per step of FIPS 203 (August 2024), in the
standard's order, each with the algorithm it implements: that is the one to read. ORDER is the order the
engine starts them in, found by --search. mlkem_sched.py joins the two: it gives every polynomial a slot
and every micro-op a wait mask, and proves that the masks cover every hazard whatever the units' times
are. This script checks both, then writes four files:

  rtl/mlkem/ssMlkemProgPkg.sv        the ROM the engine's sequencer steps through (plan 5.B)
  verif/mlkem/prog/ss_mlkem_prog.h   the same table for the C interpreter, with the cycle model
  sw/include/ssmlkem_job.h           every ssMlkemPkg constant for the host (job format, layout)
  verif/mlkem/neg/ssMlkemProgPkg.sv  the ROM with one wait bit missing (neg-mlkem-uvm-mask: must fail)

usage: python3 rtl/mlkem/tools/mlkem_prog.py              write the four files
       python3 rtl/mlkem/tools/mlkem_prog.py --check      change nothing; fail if a file differs
       python3 rtl/mlkem/tools/mlkem_prog.py --selftest   the checks must reject the bad programs
       python3 rtl/mlkem/tools/mlkem_prog.py --search     look for better orders (about 20 s); prints them

The encoding, the layout and the cycle-model constants are read from ssMlkemPkg, ssPolyPkg and
ssKeccakPkg, so this script owns only the program. Before writing anything it checks that every
field fits its width, every address is inside its memory, no micro-op reads a word or slot that
nothing earlier in the same job wrote (NTT and INTT clobber their source slot: ss 3), every program
ends RESPOND, WIPE, END, and RESPOND finds every payload word of the response written. Two rules
come from the engine's memories (plan 5.B): nothing writes IBUF (SsMlkemLoad owns it), and CMP
and SELECT never take both operands from IBUF or both from OBUF (each has one read port). Standard
library only. mlkem-prog (ci/host/mlkem-prog.sh) runs it with --selftest and --check on Subaya.
"""
import difflib
import os
import re
import sys
from concurrent.futures import ProcessPoolExecutor

import mlkem_sched as ms

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
PKG = "rtl/mlkem/ssMlkemPkg.sv"
POLY_PKG = "rtl/poly/ssPolyPkg.sv"
KECCAK_PKG = "rtl/keccak/ssKeccakPkg.sv"
OUT_SV = "rtl/mlkem/ssMlkemProgPkg.sv"
OUT_PROG_H = "verif/mlkem/prog/ss_mlkem_prog.h"
OUT_JOB_H = "sw/include/ssmlkem_job.h"
OUT_NEG_SV = "verif/mlkem/neg/ssMlkemProgPkg.sv"
SAMPLE_NOM = 235   # SAMPLE's usual unit time, for the search only: the median over random rho

K = 3  # ML-KEM-768 (FIPS 203 Table 2): k = 3, du = 10, dv = 4
RATE = {"MODE_SHA3_256": 136, "MODE_SHA3_512": 72, "MODE_SHAKE128": 168, "MODE_SHAKE256": 136}  # FIPS 202
OPS = ["KEYGEN", "ENCAPS", "DECAPS", "EKCHECK", "DKCHECK"]
RSP_WORDS = {"KEYGEN": "RSP_WORDS_KEYGEN", "ENCAPS": "RSP_WORDS_ENCAPS", "DECAPS": "RSP_WORDS_DECAPS",
             "EKCHECK": "RSP_WORDS_CHECK", "DKCHECK": "RSP_WORDS_CHECK"}

LIT = re.compile(r"(\d+)'([hdb])([0-9a-fA-F_]+)")
LOCALPARAM = re.compile(
    r"^\s*localparam\s+(?:int\s+unsigned|bit\s*\[\d+:0\])\s+([A-Z][A-Z0-9_]*)\s*=\s*([^;]+);")
ENUM_START = re.compile(r"^\s*typedef\s+enum\s+logic\s*\[(\d+):0\]\s*\{")
ENUM_ITEM = re.compile(r"^\s*([A-Z][A-Z0-9_]*)\s*=\s*(\d+'[hdb][0-9a-fA-F_]+)\s*,?\s*(//.*)?$")
STRUCT_START = re.compile(r"^\s*typedef\s+struct\s+packed\s*\{")
FIELD = re.compile(r"^\s*([a-z][a-z0-9_]*(?:\s*\[\d+:0\])?)\s+([a-z][a-z0-9_]*)\s*;\s*(//.*)?$")
TYPE_END = re.compile(r"^\s*\}\s*([a-z][a-z0-9_]*)\s*;")


def die(msg):
    sys.exit("mlkem_prog: " + msg)


class ProgError(Exception):
    """A program broke a rule of check_prog (main turns it into die; --selftest expects it)."""


def number(text, names):
    """A localparam's value: sized literals, decimals, + - * / ( ) and names defined above it."""
    base = {"h": 16, "d": 10, "b": 2}
    expr = LIT.sub(lambda m: str(int(m.group(3).replace("_", ""), base[m.group(2)])), text).strip()
    if not re.fullmatch(r"[A-Za-z0-9_+\-*/() ]+", expr):
        die(f"cannot evaluate {text.strip()!r}")
    try:
        return int(eval(expr.replace("/", "//"), {"__builtins__": {}}, dict(names)))  # noqa: S307
    except Exception as e:  # a name not defined yet, or a function call
        die(f"cannot evaluate {text.strip()!r}: {e}")


def read_pkg(path):
    """A package's localparams (name -> int), enums (type -> (width, {item: value})) and packed
    structs (type -> [(field, type text)])."""
    consts, enums, structs = {}, {}, {}
    mode, width, items, fields = None, 0, {}, []
    with open(os.path.join(ROOT, path), encoding="utf-8") as f:
        for line in f:
            blank = not line.strip() or line.strip().startswith("//")
            if mode == "enum":
                m = ENUM_ITEM.match(line)
                if m:
                    items[m.group(1)] = number(m.group(2), {})
                    continue
                m = TYPE_END.match(line)
                if m:
                    enums[m.group(1)] = (width, items)
                    mode = None
                    continue
                if not blank:
                    die(f"{path}: unexpected line in an enum: {line.strip()!r}")
                continue
            if mode == "struct":
                m = FIELD.match(line)
                if m:
                    fields.append((m.group(2), m.group(1)))
                    continue
                m = TYPE_END.match(line)
                if m:
                    structs[m.group(1)] = fields
                    mode = None
                    continue
                if not blank:
                    die(f"{path}: unexpected line in a struct: {line.strip()!r}")
                continue
            m = ENUM_START.match(line)
            if m:
                mode, width, items = "enum", int(m.group(1)) + 1, {}
                continue
            if STRUCT_START.match(line):
                mode, fields = "struct", []
                continue
            m = LOCALPARAM.match(line)
            if m:
                consts[m.group(1)] = number(m.group(2), consts)
    return consts, enums, structs


def load():
    c, en, st = read_pkg(PKG)
    pc, _, _ = read_pkg(POLY_PKG)
    _, ken, _ = read_pkg(KECCAK_PKG)
    E = {}
    for t in ("uop_kind_e", "poly_op_e", "space_e", "flag_e"):
        if t not in en:
            die(f"{PKG}: no enum {t}")
        E.update(en[t][1])
    if "mode_e" not in ken:
        die(f"{KECCAK_PKG}: no enum mode_e")
    E.update(ken["mode_e"][1])
    # The C interpreter uses the golden model's SS_MODE_* (verif/golden/ss_fips202.h): 0, 1, 2, 3.
    if [en["unit_e"][1].get("UN_" + n) for n in ms.UNITS] != list(range(c["N_UNITS"])):
        die(f"{PKG}: unit_e is not mlkem_sched.UNITS in order")
    if [E[m] for m in RATE] != [0, 1, 2, 3]:
        die(f"{KECCAK_PKG}: mode_e is no longer SHA3_256, SHA3_512, SHAKE128, SHAKE256 = 0..3")
    if "uop_t" not in st:
        die(f"{PKG}: no packed struct uop_t")
    layout = []
    for name, typ in st["uop_t"]:
        m = re.fullmatch(r"logic\s*\[(\d+):0\]", typ)
        if m:
            layout.append((name, int(m.group(1)) + 1))
        elif typ in en:
            layout.append((name, en[typ][0]))
        else:
            die(f"{PKG}: uop_t field {name} has a type this script can't size: {typ}")
    if sum(w for _, w in layout) != c["UOP_BITS"]:
        die(f"{PKG}: uop_t is {sum(w for _, w in layout)} bits, UOP_BITS says {c['UOP_BITS']}")
    job_enums = {k: v for t in ("uop_kind_e", "poly_op_e", "space_e", "flag_e") for k, v in en[t][1].items()}
    if c["ENG_RD_LAT"] != pc["RD_LAT"] + 2:
        die(f"{PKG}: ENG_RD_LAT is {c['ENG_RD_LAT']}, but SsMlkemPolyFile's address and data registers "
            f"make it ssPolyPkg::RD_LAT + 2 = {pc['RD_LAT'] + 2}")
    return c, pc, E, layout, job_enums


# ---- Operands ----
def slot(i):
    return ("SP_SLOT", i)


def ib(a):
    return ("SP_IBUF", a)


def ob(a):
    return ("SP_OBUF", a)


def sd(a):
    return ("SP_SEED", a)


# Slot numbers in PROGRAMS are names. The physical slots are mlkem_sched.allocate()'s.
T = (0, 1, 2)    # t-hat (Encrypt); e-hat accumulating into t-hat (KEYGEN)
Y = (3, 4, 5)    # y-hat (Encrypt); s-hat (KEYGEN); u-hat (Decrypt)
ACC, A, E_, P = 6, 7, 8, 9   # accumulator, matrix entry, CBD/decode scratch, transform partner


class Prog:
    """Builds one op's micro-op list. Every helper names the FIPS 203 step it implements."""

    def __init__(self, E):
        self.E = E
        self.uops = []

    def add(self, kind, note, op=0, a=ib(0), b=ib(0), d=ib(0), n=0, tail=(), tail0=0, flag="FL_NONE"):
        tail = list(tail)
        self.uops.append({"kind": kind, "op": op, "a": a, "b": b, "d": d, "n": n,
                          "tail_len": len(tail), "tail0": tail[0] if tail else tail0,
                          "tail1": tail[1] if len(tail) > 1 else 0, "flag": flag, "note": note})

    def poly(self, op, note, f, d, g=None, dval=0):
        if op in ("BM", "BMACC", "ADD", "SUB") and g is None:
            die(f"{op} needs a second operand: {note}")
        self.add("U_POLY", note, op=self.E["P_" + op], a=slot(f), b=slot(f if g is None else g),
                 d=slot(d), tail0=dval)

    def cbd(self, seed, nonce, dst, note):
        self.add("U_CBD", note, a=seed, n=4, tail=(nonce,), d=slot(dst))

    def sample(self, rho, b32, b33, dst, note):
        self.add("U_SAMPLE", note, a=rho, n=4, tail=(b32, b33), d=slot(dst))

    def hash(self, mode, src, n, dst, out_words, note, tail=()):
        self.add("U_HASH", note, op=self.E["MODE_" + mode], a=src, n=n, tail=tail, d=dst,
                 b=("SP_IBUF", out_words))

    def encode(self, dv, src, dst, note):
        self.add("U_ENCODE", note, op=dv, a=slot(src), d=dst)

    def decode(self, dv, src, dst, note, flag="FL_NONE"):
        self.add("U_DECODE", note, op=dv, a=src, d=slot(dst), flag=flag)

    def cmp(self, a, b, n, flag, note):
        self.add("U_CMP", note, a=a, b=b, n=n, flag=flag)

    def select(self, a, b, n, flag, d, note):
        self.add("U_SELECT", note, a=a, b=b, n=n, flag=flag, d=d)

    def mask(self, d, n, flag, note):
        self.add("U_MASK", note, d=d, n=n, flag=flag)

    def copy(self, a, d, n, note):
        self.add("U_COPY", note, a=a, d=d, n=n)

    def finish(self):
        self.add("U_RESPOND", "hand the banks over: the response goes out (SsMlkemSend)")
        self.add("U_WIPE", "zero every memory (design 1738, Wiping)")
        self.add("U_END", "idle")
        return self.uops


# ---- The program (FIPS 203: Alg 13-15 K-PKE, Alg 16-18 ML-KEM internal, 7.2 and 7.3 checks) ----
def encrypt(p, c, rho, c_dst):
    """K-PKE.Encrypt (Alg 14) with t-hat in slots T, m at SD_M and r at SD_R; c written at c_dst."""
    r = sd(c["SD_R"])
    for i in range(K):
        p.cbd(r, i, E_, f"y[{i}] = SamplePolyCBD(PRF(r, {i}))  (Alg 14)")
        p.poly("NTT", f"y-hat[{i}] = NTT(y[{i}])  (Alg 14)", E_, Y[i])
    for i in range(K):
        for j in range(K):
            p.sample(rho, i, j, A, f"A-hat[{j}][{i}] = SampleNTT(rho||{i}||{j})  (Alg 14)")
            p.poly("BM" if j == 0 else "BMACC", f"acc {'=' if j == 0 else '+='} A-hat[{j}][{i}] o y-hat[{j}]"
                   "  (Alg 14)", A, ACC, g=Y[j])
        p.poly("INTT", "NTT^-1(acc)  (Alg 14)", ACC, P)
        p.cbd(r, K + i, E_, f"e1[{i}] = SamplePolyCBD(PRF(r, {K + i}))  (Alg 14)")
        p.poly("ADD", f"u[{i}] = NTT^-1(acc) + e1[{i}]  (Alg 14)", P, ACC, g=E_)
        p.poly("COMP", f"Compress_10(u[{i}])  (Alg 14)", ACC, P, dval=10)
        p.encode(10, P, (c_dst[0], c_dst[1] + 40 * i), f"c1 part {i} = ByteEncode_10  (Alg 14)")
    for j in range(K):
        p.poly("BM" if j == 0 else "BMACC", f"acc {'=' if j == 0 else '+='} t-hat[{j}] o y-hat[{j}]  (Alg 14)",
               T[j], ACC, g=Y[j])
    p.poly("INTT", "NTT^-1(acc)  (Alg 14)", ACC, P)
    p.cbd(r, 2 * K, E_, f"e2 = SamplePolyCBD(PRF(r, {2 * K}))  (Alg 14)")
    p.poly("ADD", "v = NTT^-1(acc) + e2  (Alg 14)", P, ACC, g=E_)
    p.decode(1, sd(c["SD_M"]), E_, "ByteDecode_1(m)  (Alg 14)")
    p.poly("DECOMP", "mu = Decompress_1(ByteDecode_1(m))  (Alg 14)", E_, P, dval=1)
    p.poly("ADD", "v = v + mu  (Alg 14)", ACC, E_, g=P)
    p.poly("COMP", "Compress_4(v)  (Alg 14)", E_, P, dval=4)
    p.encode(4, P, (c_dst[0], c_dst[1] + 40 * K), "c2 = ByteEncode_4(Compress_4(v))  (Alg 14)")


def keygen(c, E):
    p = Prog(E)
    p.hash("SHA3_512", ib(c["IB_KG_D"]), 4, sd(c["SD_RHO"]), 8, "(rho, sigma) = G(d || k)  (Alg 13)", tail=(K,))
    sigma, rho = sd(c["SD_SIGMA"]), sd(c["SD_RHO"])
    for i in range(K):
        p.cbd(sigma, i, E_, f"s[{i}] = SamplePolyCBD(PRF(sigma, {i}))  (Alg 13)")
        p.poly("NTT", f"s-hat[{i}] = NTT(s[{i}])  (Alg 13)", E_, Y[i])
    for i in range(K):
        p.cbd(sigma, K + i, E_, f"e[{i}] = SamplePolyCBD(PRF(sigma, {K + i}))  (Alg 13)")
        p.poly("NTT", f"e-hat[{i}] = NTT(e[{i}])  (Alg 13)", E_, T[i])
    for i in range(K):
        for j in range(K):
            p.sample(rho, j, i, A, f"A-hat[{i}][{j}] = SampleNTT(rho||{j}||{i})  (Alg 13)")
            p.poly("BMACC", f"t-hat[{i}] += A-hat[{i}][{j}] o s-hat[{j}]  (Alg 13)", A, T[i], g=Y[j])
        p.encode(12, T[i], ob(c["OB_KG_EK"] + 48 * i), f"ek part {i} = ByteEncode_12(t-hat[{i}])  (Alg 13)")
    p.copy(rho, ob(c["OB_KG_RHO"]), 4, "ek = ... || rho  (Alg 13)")
    for i in range(K):
        p.encode(12, Y[i], ob(c["OB_KG_DK"] + 48 * i), f"dk_pke part {i} = ByteEncode_12(s-hat[{i}])  (Alg 13)")
    p.copy(ob(c["OB_KG_EK"]), ob(c["OB_KG_DK_EK"]), 148, "dk = dk_pke || ek  (Alg 16)")
    p.hash("SHA3_256", ob(c["OB_KG_EK"]), 148, ob(c["OB_KG_DK_H"]), 4, "dk = ... || H(ek)  (Alg 16)")
    p.copy(ib(c["IB_KG_Z"]), ob(c["OB_KG_DK_Z"]), 4, "dk = ... || z  (Alg 16)")
    return p.finish()


def encaps(c, E):
    p = Prog(E)
    p.copy(ib(c["IB_EK_RHO"]), sd(c["SD_RHO"]), 4, "rho into the seed file, for SAMPLE  (Alg 14)")
    for j in range(K):
        p.decode(12, ib(c["IB_EK"] + 48 * j), T[j], f"t-hat[{j}] = ByteDecode_12, modulus check  (Alg 14; 7.2)",
                 flag="FL_EK")
    p.copy(ib(c["IB_EN_M"]), sd(c["SD_M"]), 4, "m into the seed file, beside h  (Alg 17)")
    p.hash("SHA3_256", ib(c["IB_EK"]), 148, sd(c["SD_H"]), 4, "h = H(ek)  (Alg 17)")
    p.hash("SHA3_512", sd(c["SD_M"]), 8, sd(c["SD_K"]), 8, "(K, r) = G(m || H(ek))  (Alg 17)")
    encrypt(p, c, sd(c["SD_RHO"]), ob(c["OB_EN_C"]))
    p.copy(sd(c["SD_K"]), ob(c["OB_EN_K"]), 4, "K  (Alg 17)")
    p.mask(ob(c["OB_EN_C"]), (1088 + 32) // 8, "FL_EK", "c, K = 0 if ek failed the modulus check  (7.2)")
    return p.finish()


def decaps(c, E):
    p = Prog(E)
    kbar, cin = sd(c["SD_KBAR"]), c["IB_DE_C"]
    p.copy(ib(c["IB_DK_RHO"]), sd(c["SD_RHO"]), 4, "rho into the seed file, for SAMPLE  (Alg 14)")
    p.hash("SHA3_256", ib(c["IB_DK_EK"]), 148, kbar, 4, "H(ek inside dk), for the hash check  (7.3)")
    p.cmp(kbar, ib(c["IB_DK_H"]), 4, "FL_DK", "hash check: H(ek) != h  (7.3)")
    p.copy(ib(c["IB_DK_H"]), sd(c["SD_H"]), 4, "h from dk, beside m'  (Alg 18)")
    for i in range(K):
        p.decode(10, ib(cin + 40 * i), E_, f"ByteDecode_10(c1 part {i})  (Alg 15)")
        p.poly("DECOMP", f"u'[{i}] = Decompress_10  (Alg 15)", E_, P, dval=10)
        p.poly("NTT", f"u-hat[{i}] = NTT(u'[{i}])  (Alg 15)", P, Y[i])
    for i in range(K):
        p.decode(12, ib(c["IB_DK"] + 48 * i), A, f"s-hat[{i}] = ByteDecode_12(dk_pke part {i})  (Alg 15)")
        p.poly("BM" if i == 0 else "BMACC", f"acc {'=' if i == 0 else '+='} s-hat[{i}] o u-hat[{i}]  (Alg 15)",
               A, ACC, g=Y[i])
    p.poly("INTT", "NTT^-1(acc)  (Alg 15)", ACC, P)
    p.decode(4, ib(cin + 40 * K), E_, "ByteDecode_4(c2)  (Alg 15)")
    p.poly("DECOMP", "v' = Decompress_4  (Alg 15)", E_, ACC, dval=4)
    p.poly("SUB", "w = v' - NTT^-1(acc)  (Alg 15)", ACC, E_, g=P)
    p.poly("COMP", "Compress_1(w)  (Alg 15)", E_, P, dval=1)
    p.encode(1, P, sd(c["SD_M"]), "m' = ByteEncode_1(Compress_1(w))  (Alg 15)")
    p.hash("SHA3_512", sd(c["SD_M"]), 8, sd(c["SD_K"]), 8, "(K', r') = G(m' || h)  (Alg 18)")
    p.hash("SHAKE256", ib(c["IB_DK_Z"]), 4 + 136, kbar, 4, "K-bar = J(z || c)  (Alg 18)")
    for j in range(K):
        p.decode(12, ib(c["IB_DK_EK"] + 48 * j), T[j], f"t-hat[{j}] = ByteDecode_12(ek in dk)  (Alg 14)")
    encrypt(p, c, sd(c["SD_RHO"]), ob(c["OB_DE_CP"]))
    p.cmp(ib(cin), ob(c["OB_DE_CP"]), 136, "FL_REJECT", "c' != c, over every word  (Alg 18)")
    p.select(sd(c["SD_K"]), kbar, 4, "FL_REJECT", ob(c["OB_DE_K"]), "K = (c' != c) ? K-bar : K'  (Alg 18)")
    p.mask(ob(c["OB_DE_K"]), 4, "FL_DK", "K = 0 if dk failed the hash check  (7.3)")
    return p.finish()


def ekcheck(c, E):
    p = Prog(E)
    for j in range(K):
        p.decode(12, ib(c["IB_EK"] + 48 * j), T[j], f"ByteDecode_12(ek part {j}), modulus check  (7.2)",
                 flag="FL_EK")
    return p.finish()


def dkcheck(c, E):
    p = Prog(E)
    kbar = sd(c["SD_KBAR"])
    p.hash("SHA3_256", ib(c["IB_DK_EK"]), 148, kbar, 4, "H(ek inside dk)  (7.3)")
    p.cmp(kbar, ib(c["IB_DK_H"]), 4, "FL_DK", "hash check: H(ek) != h  (7.3)")
    return p.finish()


PROGRAMS = {"KEYGEN": keygen, "ENCAPS": encaps, "DECAPS": decaps, "EKCHECK": ekcheck, "DKCHECK": dkcheck}

# The order the sequencer starts them in: positions in PROGRAMS, found by --search. RESPOND, WIPE and END
# follow. Any legal order gives right answers; this one is fast.
ORDER = {
    "KEYGEN": [0, 7, 8, 9, 11, 3, 5, 10, 13, 20, 4, 1, 15, 22, 2, 27, 6, 36, 14, 34, 29, 21, 23, 35, 17, 16,
               12, 40, 37, 24, 18, 19, 25, 31, 26, 28, 30, 32, 33, 39, 38],
    "ENCAPS": [5, 4, 6, 1, 7, 2, 8, 9, 3, 11, 0, 13, 10, 46, 52, 35, 14, 24, 36, 15, 12, 47, 25, 28, 16, 53,
               57, 48, 17, 49, 26, 18, 39, 27, 29, 19, 37, 38, 50, 40, 42, 51, 30, 54, 31, 55, 20, 56, 21, 41,
               32, 33, 22, 34, 23, 43, 44, 45, 58],
    "DECAPS": [4, 5, 7, 13, 6, 8, 15, 20, 17, 9, 14, 3, 10, 11, 0, 1, 21, 12, 16, 2, 36, 27, 28, 38, 29, 26,
               18, 19, 40, 22, 23, 24, 25, 30, 34, 31, 32, 47, 33, 37, 48, 49, 39, 35, 58, 50, 59, 60, 41, 42,
               51, 61, 62, 52, 53, 63, 43, 44, 54, 45, 46, 69, 64, 75, 70, 73, 55, 76, 71, 65, 56, 57, 66, 72,
               67, 68, 74, 77, 78, 79, 80, 81, 82],
    "EKCHECK": [0, 1, 2],
    "DKCHECK": [0, 1],
}


# ---- Checks ----
def buf(ref, n, c):
    sp, a = ref
    size = {"SP_IBUF": c["BUF_WORDS"], "SP_OBUF": c["BUF_WORDS"], "SP_SEED": c["SEED_WORDS"]}.get(sp)
    if size is None:
        raise ValueError(f"{sp} is not a buffer")
    if n < 1 or a < 0 or a + n > size:
        raise ValueError(f"{sp} words {a}..{a + n - 1} are outside it")
    return {(sp, a + i) for i in range(n)}


def slt(ref, c):
    sp, i = ref
    if sp != "SP_SLOT" or not 0 <= i < c["N_SLOTS"]:
        raise ValueError(f"{ref} is not a polynomial slot")
    return {(sp, i)}


def effects(u, c, poly_name):
    """(words or slots read, written, clobbered) by one micro-op; ValueError if it is malformed."""
    k, op, n = u["kind"], u["op"], u["n"]
    if k == "U_POLY":
        name = poly_name.get(op)
        f, g, d = slt(u["a"], c), slt(u["b"], c), slt(u["d"], c)
        if name in ("NTT", "INTT", "COMP", "DECOMP"):
            if f == d:
                raise ValueError("source and result are the same slot")
            if name in ("COMP", "DECOMP") and u["tail0"] not in (1, 4, 10):
                raise ValueError("Compress/Decompress d must be 1, 4 or 10")
            return f, d, (f if name in ("NTT", "INTT") else set())
        if name not in ("BM", "BMACC", "ADD", "SUB"):
            raise ValueError(f"unknown poly op {op}")
        if d & (f | g):
            raise ValueError("the result slot is also an operand")
        return (f | g | d if name == "BMACC" else f | g), d, set()
    if k in ("U_CBD", "U_SAMPLE"):
        if u["tail_len"] != (1 if k == "U_CBD" else 2):
            raise ValueError("wrong number of tail bytes")
        if n != 4:
            raise ValueError("the seed is 4 words (n = 4): SsMlkemHashIo absorbs n words, then the tail")
        return buf(u["a"], 4, c), slt(u["d"], c), set()
    if k == "U_HASH":
        out = u["b"][1]
        want = {"MODE_SHA3_256": 4, "MODE_SHA3_512": 8}
        for mode, w in want.items():
            if op == E_ALL[mode] and out != w:
                raise ValueError(f"{mode} gives {w} words, not {out}")
        return buf(u["a"], n, c), buf(u["d"], out, c), set()
    if k in ("U_ENCODE", "U_DECODE"):
        if op not in (1, 4, 10, 12):
            raise ValueError("d must be 1, 4, 10 or 12")
        if k == "U_ENCODE":
            return slt(u["a"], c), buf(u["d"], 4 * op, c), set()
        return buf(u["a"], 4 * op, c), slt(u["d"], c), set()
    if k == "U_CMP":
        return buf(u["a"], n, c) | buf(u["b"], n, c), set(), set()
    if k == "U_SELECT":
        return buf(u["a"], n, c) | buf(u["b"], n, c), buf(u["d"], n, c), set()
    if k == "U_MASK":
        return buf(u["d"], n, c), buf(u["d"], n, c), set()
    if k == "U_COPY":
        return buf(u["a"], n, c), buf(u["d"], n, c), set()
    if k in ("U_RESPOND", "U_WIPE", "U_END"):
        return set(), set(), set()
    raise ValueError(f"unknown micro-op kind {k}")


def check_prog(name, uops, c, E):
    """Raises ProgError naming the first broken rule."""
    poly_name = {v: k[2:] for k, v in E.items() if k.startswith("P_")}
    live = buf(("SP_IBUF", 0), c["REQ_WORDS_" + name], c)
    kinds = [u["kind"] for u in uops]
    if kinds[-3:] != ["U_RESPOND", "U_WIPE", "U_END"] or kinds.count("U_END") != 1 \
            or kinds.count("U_RESPOND") != 1 or kinds.count("U_WIPE") != 1:
        raise ProgError(f"{name}: a program must end RESPOND, WIPE, END, and have each once")
    for i, u in enumerate(uops):
        where = f"{name} micro-op {i} ({u['note']})"
        try:
            reads, writes, clobbered = effects(u, c, poly_name)
        except ValueError as e:
            raise ProgError(f"{where}: {e}") from None
        if any(sp == "SP_IBUF" for sp, _ in writes):
            raise ProgError(f"{where}: writes IBUF, which only SsMlkemLoad writes")
        if u["kind"] in ("U_CMP", "U_SELECT") and u["a"][0] == u["b"][0] and u["a"][0] in ("SP_IBUF", "SP_OBUF"):
            raise ProgError(f"{where}: both operands are in {u['a'][0]}, which has one read port")
        missing = reads - live
        if missing:
            raise ProgError(f"{where}: reads {sorted(missing)[:4]} before anything wrote them")
        live = (live - clobbered) | writes
        if u["kind"] == "U_RESPOND":
            words = c[RSP_WORDS[name]] - c["OB_PAYLOAD"]
            need = buf(ob(c["OB_PAYLOAD"]), words, c) if words > 0 else set()
            if need - live:
                raise ProgError(f"{name}: RESPOND sends OBUF words nothing wrote: {sorted(need - live)[:4]}")
        if u["kind"] == "U_WIPE":
            live = set()


def selftest(c, pc, E):
    """Each bad program must be refused, for the reason named (5.A review nit 2: the checks are live)."""
    def tiny(build):
        p = Prog(E)
        build(p)
        return p.finish()
    seed = sd(c["SD_RHO"])
    cases = [
        ("a read of a slot nothing wrote", "before anything wrote them", "EKCHECK",
         tiny(lambda p: p.poly("ADD", "slot 0 + slot 1, both empty", 0, 2, g=1))),
        ("NTT clobbers its source, which is then read", "before anything wrote them", "EKCHECK",
         tiny(lambda p: (p.decode(12, ib(c["IB_EK"]), 0, "decode into slot 0"),
                         p.poly("NTT", "NTT slot 0 -> slot 1 (clobbers 0)", 0, 1),
                         p.poly("ADD", "reads the clobbered slot 0", 0, 2, g=1)))),
        ("a micro-op that writes IBUF", "writes IBUF", "DKCHECK",
         tiny(lambda p: p.hash("SHA3_256", ib(c["IB_DK_EK"]), 148, ib(c["IB_DK_H"]), 4, "H(ek) into IBUF"))),
        ("CMP with both operands in IBUF", "one read port", "DKCHECK",
         tiny(lambda p: p.cmp(ib(c["IB_DK_H"]), ib(c["IB_DK_Z"]), 4, "FL_DK", "h against z, both IBUF"))),
        ("CBD with no nonce byte", "wrong number of tail bytes", "KEYGEN",
         tiny(lambda p: p.add("U_CBD", "CBD with no tail", a=seed, d=slot(0)))),
    ]
    bad = 0
    for what, reason, op, uops in cases:
        try:
            check_prog(op, uops, c, E)
            print(f"SELFTEST FAILED {what}: accepted")
            bad += 1
        except ProgError as e:
            if reason in str(e):
                print(f"SELFTEST ok {what}: {e}")
            else:
                print(f"SELFTEST FAILED {what}: refused for another reason: {e}")
                bad += 1
    def sched(build, order=(0, 1), nslots=12, drop=None, same_slot=False):
        """Schedules a tiny program, then breaks it: drop = (micro-op, unit) takes one wait bit away."""
        p, names = Prog(E), pname(E)
        build(p)
        ops = ms.resolve(p.uops, lambda u: effects(u, c, names), names, lambda u: latency(u, c, pc, E))
        slot_of, mask = ms.allocate(ops, list(order), nslots)
        if drop:
            mask[drop[0]] = mask[drop[0]] - {drop[1]}
        if same_slot:
            slot_of = {v: 0 for v in slot_of}
        ms.prove(ops, list(order), slot_of, mask)
    ek, ek1 = ib(c["IB_EK"]), ib(c["IB_EK"] + 48)
    sc = [
        ("a schedule with nothing wrong", None, dict(
            build=lambda p: (p.decode(12, ek, 0, ""), p.poly("NTT", "", 0, 1)))),
        ("NTT doesn't wait for the DECODE that feeds it", "has finished", dict(
            build=lambda p: (p.decode(12, ek, 0, ""), p.poly("NTT", "", 0, 1)), drop=(1, "COD"))),
        ("COPY doesn't wait for a DECODE on IBUF's one read port", "RSP_IBUF together", dict(
            build=lambda p: (p.decode(12, ek, 0, ""), p.copy(ek1, seed, 4, "")), drop=(1, "COD"))),
        ("a unit's own wait bit missing", "same unit", dict(
            build=lambda p: (p.decode(12, ek, 0, ""), p.decode(12, ek1, 1, "")), drop=(1, "COD"))),
        ("two polynomials alive in one slot", "one slot", dict(
            build=lambda p: (p.decode(12, ek, 0, ""), p.cbd(seed, 0, 1, "")), same_slot=True)),
        ("NTT ordered before the DECODE that feeds it", "ordered before", dict(
            build=lambda p: (p.decode(12, ek, 0, ""), p.poly("NTT", "", 0, 1)), order=(1, 0))),
        ("NTT needs a second slot and there is one", "in use", dict(
            build=lambda p: (p.decode(12, ek, 0, ""), p.poly("NTT", "", 0, 1)), nslots=1)),
    ]
    for what, reason, kw in sc:
        try:
            sched(**kw)
            got = None
        except ms.SchedError as e:
            got = str(e)
        ok = got is None if reason is None else got is not None and reason in got
        print(f"SELFTEST {'ok' if ok else 'FAILED'} {what}: {got or 'accepted'}")
        bad += not ok
    print(f"SELFTEST cases={len(cases) + len(sc)} failed={bad}")
    if bad:
        sys.exit(1)


# ---- Cycle model (plan 5.B Task 2: pinned from the RTL) ----
def ceil(a, b):
    return -(-a // b)


def keccak(mode, in_bytes, out_words):
    """ss 2's formula (design 1630, "Datapath and control"): command to the last word taken."""
    rate = RATE[mode]
    w, full = ceil(in_bytes, 8), in_bytes % 8 == 0
    b = ceil(in_bytes + 1, rate)
    s = max(0, ceil(out_words, rate // 8) - 1)
    return 1 + w + (1 if full else 0) + 24 * b + out_words + 24 * s


def sample_first_beat(c):
    """SAMPLE: the unit cycle at which the Keccak core offers its first squeeze beat."""
    return c["LAT_HASH_C"] + keccak("MODE_SHAKE128", 34, 0)


def unit_cycles(name, c, pc):
    """An ss 3 unit's cycles inside the engine: ssPolyPkg's formulas with the engine's read latency
    ENG_RD_LAT (SsMlkemPolyFile registers the read address and the read data around an ss 3 bank)."""
    r = c["ENG_RD_LAT"]
    if name in ("NTT", "INTT"):
        return 7 * (pc["N_WORD"] // 2 + r + pc["BF_LAT"]) + 1
    if name in ("BM", "BMACC"):
        return pc["N_WORD"] + r + pc["BM_LAT"] + 1
    return pc["N_WORD"] + r + pc["ELEM_LAT"] + 1


def latency(u, c, pc, E):
    """The micro-op's fixed cycles: LAT_SEQ plus its unit's. SAMPLE's unit part is rho-dependent and
    simulated in C (sample_unit_cycles in ss_mlkem_prog_exec.c), so its table entry is LAT_SEQ."""
    k, seq = u["kind"], c["LAT_SEQ"]
    mode = {v: m for m, v in E.items() if m in RATE}
    if k == "U_POLY":
        name = {v: n[2:] for n, v in E.items() if n.startswith("P_")}[u["op"]]
        return unit_cycles(name, c, pc) + seq
    if k == "U_CBD":
        return c["LAT_HASH_C"] + keccak("MODE_SHAKE256", 33, 0) + pc["CBD_CYCLES"] + seq
    if k == "U_SAMPLE":
        return seq
    if k == "U_HASH":
        return c["LAT_HASH_C"] + keccak(mode[u["op"]], 8 * u["n"] + u["tail_len"], u["b"][1]) + seq
    if k == "U_ENCODE":
        return pc["N_WORD"] + c["LAT_ENC_C"] + seq
    if k == "U_DECODE":
        return pc["N_WORD"] + c["LAT_DEC_C"] + seq
    if k in ("U_CMP", "U_SELECT", "U_MASK", "U_COPY"):
        return u["n"] + c["LAT_MOVE_C"] + seq
    return 0


# ---- Output ----
def pack(u, layout, E):
    vals = {"wait_on": u["wait_on"], "kind": E[u["kind"]], "op": u["op"], "a_sp": E[u["a"][0]], "a_addr": u["a"][1],
            "b_sp": E[u["b"][0]], "b_addr": u["b"][1], "d_sp": E[u["d"][0]], "d_addr": u["d"][1],
            "n": u["n"], "tail_len": u["tail_len"], "tail0": u["tail0"], "tail1": u["tail1"],
            "flag": E[u["flag"]]}
    if set(vals) != {name for name, _ in layout}:
        die(f"uop_t's fields {[n for n, _ in layout]} are not the ones this script fills")
    x = 0
    for name, w in layout:  # the first field of a packed struct is the most significant
        if not 0 <= vals[name] < 1 << w:
            die(f"{u['note']}: {name} = {vals[name]} does not fit {w} bits")
        x = (x << w) | vals[name]
    return x, vals


# The licence lines below are text the generated files print (REUSE-IgnoreStart)
SV_SPDX = ["// SPDX-FileCopyrightText: 2026 The SlotShield authors",
           "// SPDX-License-Identifier: Apache-2.0"]
C_SPDX = ["/* SPDX-FileCopyrightText: 2026 The SlotShield authors */",
          "/* SPDX-License-Identifier: Apache-2.0 */"]
# ssmlkem_job.h goes into the kernel module too (design 1765, "Shared headers"): dual-licensed
JOB_SPDX = ["/* SPDX-FileCopyrightText: 2026 The SlotShield authors */",
            "/* SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0 */"]
# (REUSE-IgnoreEnd)


NEG_HEAD = ["// VERIFICATION ONLY, NEVER PRODUCT RTL, and wrong on purpose: ENCAPS's first NTT has lost its wait bit",
            "// for SsMlkemHashIo, so it starts while CBD still writes its input (job neg-mlkem-uvm-mask)."]


def emit_sv(flat, starts, c, layout, E, head=()):
    bits = c["UOP_BITS"]
    out = SV_SPDX + list(head) + [
        "// ssMlkemProgPkg: the ML-KEM-768 engine's program ROM (design 1738, \"The program\"). GENERATED by",
        "// rtl/mlkem/tools/mlkem_prog.py from its program and ssMlkemPkg: do not edit. mlkem-prog fails",
        "// when this file differs from a fresh run. One ssMlkemPkg::uop_t a line, with its FIPS 203 step.",
        "`default_nettype none",
        "package ssMlkemProgPkg;",
        f"  localparam int unsigned PROG_LEN = {len(flat)};",
    ]
    out += [f"  localparam int unsigned PROG_START_{op} = {starts[op]};" for op in OPS]
    out.append(f"  localparam bit [{bits - 1}:0] PROG [PROG_LEN] = '{{")
    for i, (op, u) in enumerate(flat):
        x, _ = pack(u, layout, E)
        text = f"    {bits}'h{x:0{ceil(bits, 4)}x}{',' if i < len(flat) - 1 else ''}"
        line = f"{text:<30}// {i:3d} {op}: {u['note']}"
        if len(line) > 120:
            die(f"note too long for svlint's 120 columns: {line}")
        out.append(line)
    out += ["  };", "endpackage", "`default_nettype wire", ""]
    return "\n".join(out)


def emit_prog_h(flat, starts, c, pc, layout, E):
    out = C_SPDX + [
        "/* ss_mlkem_prog.h: the ML-KEM-768 engine's program for the C interpreter (design 1738,",
        "   \"Program-level KAT\"). GENERATED by rtl/mlkem/tools/mlkem_prog.py: do not edit. mlkem-prog",
        "   fails when it differs from a fresh run. Same micro-ops, same order, as ssMlkemProgPkg.sv. */",
        "#ifndef SS_MLKEM_PROG_H",
        "#define SS_MLKEM_PROG_H",
        "",
        "#include <stdint.h>",
        "",
        "typedef struct {",
        "  uint8_t wait_on, unit; /* the wait mask, and its own unit's bit number (6: none) */",
        "  uint8_t kind, op;",
        "  uint8_t a_sp;",
        "  uint16_t a_addr;",
        "  uint8_t b_sp;",
        "  uint16_t b_addr;",
        "  uint8_t d_sp;",
        "  uint16_t d_addr;",
        "  uint16_t n;",
        "  uint8_t tail_len, tail0, tail1, flag;",
        "  uint32_t lat; /* the cycle model's fixed cycles; SAMPLE adds its rho-dependent part */",
        "} ss_uop;",
        "",
        f"#define SS_PROG_LEN {len(flat)}",
        f"#define SS_SAMPLE_FIRST_BEAT {sample_first_beat(c)} /* SAMPLE: the core's first squeeze beat */",
    ]
    out += [f"#define SS_PROG_START_{op} {starts[op]}" for op in OPS]
    out += ["", "static const ss_uop ss_prog[SS_PROG_LEN] = {"]
    for i, (op, u) in enumerate(flat):
        _, v = pack(u, layout, E)
        fields = [v["wait_on"], u["unit"], v["kind"], v["op"], v["a_sp"], v["a_addr"], v["b_sp"], v["b_addr"], v["d_sp"], v["d_addr"],
                  v["n"], v["tail_len"], v["tail0"], v["tail1"], v["flag"], latency(u, c, pc, E)]
        out.append("  {" + ", ".join(str(f) for f in fields) + "}, " + f"/* {i} {op}: {u['note']} */")
    out += ["};", "", "#endif", ""]
    return "\n".join(out)


def emit_job_h(c, job_enums):
    out = JOB_SPDX + [
        "/* ssmlkem_job.h: the ML-KEM-768 engine's job format, layout and micro-op codes, every",
        "   rtl/mlkem/ssMlkemPkg.sv constant as SSMLKEM_<NAME> (design 1738, \"Job format\"). GENERATED by",
        "   rtl/mlkem/tools/mlkem_prog.py: do not edit. mlkem-prog fails when it differs from a fresh run. */",
        "#ifndef SSMLKEM_JOB_H",
        "#define SSMLKEM_JOB_H",
        "",
    ]
    out += [f"#define SSMLKEM_{name} 0x{v:x}u" for name, v in c.items()]
    out.append("")
    out += [f"#define SSMLKEM_{name} 0x{v:x}u" for name, v in job_enums.items()]
    out += ["", "#endif", ""]
    return "\n".join(out)


def pname(E):
    return {v: k[2:] for k, v in E.items() if k.startswith("P_")}


def scheduled(op, uops, order, c, pc, E):
    """uops (FIPS 203 order) as the engine runs them: reordered, physical slots, wait masks. Proven."""
    names = pname(E)
    ops = ms.resolve(uops, lambda u: effects(u, c, names), names,
                     lambda u: 0 if u["kind"] == "U_SAMPLE" else latency(u, c, pc, E) - c["LAT_SEQ"])
    slot_of, mask = ms.allocate(ops, order, c["N_SLOTS"])
    ms.prove(ops, order, slot_of, mask)
    out = []
    for i in order:
        u = dict(uops[i])
        for f, v in ops[i]["operand"].items():
            u[f] = slot(slot_of[v])
        u["unit"] = ms.UNITS.index(ops[i]["unit"])
        u["wait_on"] = sum(1 << ms.UNITS.index(x) for x in mask[i])
        out.append(u)
    for u in uops[len(ops):]:      # RESPOND and WIPE wait for every unit
        out.append(dict(u, unit=6, wait_on=0 if u["kind"] == "U_END" else (1 << c["N_UNITS"]) - 1))
    return out, ops, slot_of, mask


def without_a_bit(uops):
    """The ROM of neg-mlkem-uvm-mask: ENCAPS's first NTT no longer waits for the CBD that feeds it."""
    out = [dict(u) for u in uops]
    bit = 1 << ms.UNITS.index("HIO")
    u = next(u for u in out if u["unit"] == ms.UNITS.index("NTT") and u["wait_on"] & bit)
    u["wait_on"] &= ~bit
    return out


def search_one(a):
    op, seed = a
    c, pc, E, _, _ = load()
    E_ALL.update(E)
    names = pname(E)
    ops = ms.resolve(PROGRAMS[op](c, E), lambda u: effects(u, c, names), names,
                     lambda u: 0 if u["kind"] == "U_SAMPLE" else latency(u, c, pc, E) - c["LAT_SEQ"])
    _, order = ms.search(ops, c["N_SLOTS"], SAMPLE_NOM, 900, seed)
    _, mask = ms.allocate(ops, order, c["N_SLOTS"])
    return ms.replay(ops, order, mask, lambda i: SAMPLE_NOM)[0], op, order


E_ALL = {}


def main(argv):
    if argv[1:] not in ([], ["--check"], ["--selftest"], ["--search"]):
        die("usage: mlkem_prog.py [--check | --selftest | --search]")
    check = argv[1:] == ["--check"]
    c, pc, E, layout, job_enums = load()
    E_ALL.update(E)
    if argv[1:] == ["--selftest"]:
        selftest(c, pc, E)
        return
    if argv[1:] == ["--search"]:
        with ProcessPoolExecutor(6) as ex:
            found = sorted(ex.map(search_one, [(op, s) for op in OPS[:3] for s in range(1, 9)]))
        for op in OPS[:3]:
            cycles, _, order = next(f for f in found if f[1] == op)
            print(f"# {cycles} job_cycles with every SAMPLE at {SAMPLE_NOM}\n    \"{op}\": {order},")
        return
    flat, neg, starts = [], [], {}
    for op in OPS:
        source = PROGRAMS[op](c, E)
        try:
            check_prog(op, source, c, E)                    # as written, in FIPS 203 order
            uops, ops, _, mask = scheduled(op, source, ORDER[op], c, pc, E)
            check_prog(op, uops, c, E)                      # and as the engine runs it
        except (ProgError, ms.SchedError) as e:
            die(f"{op}: {e}")
        starts[op] = len(flat)
        flat += [(op, u) for u in uops]
        neg += [(op, u) for u in (without_a_bit(uops) if op == "ENCAPS" else uops)]
        job, _ = ms.replay(ops, ORDER[op], mask, lambda i: SAMPLE_NOM)
        serial = sum(o["lat"] + (SAMPLE_NOM if o["smp"] else 0) + c["LAT_SEQ"] for o in ops)
        print(f"{op}: {len(uops)} micro-ops, job_cycles {job} with every SAMPLE at {SAMPLE_NOM} (one at a time: {serial})")
    files = {OUT_SV: emit_sv(flat, starts, c, layout, E),
             OUT_PROG_H: emit_prog_h(flat, starts, c, pc, layout, E),
             OUT_JOB_H: emit_job_h(c, job_enums),
             OUT_NEG_SV: emit_sv(neg, starts, c, layout, E, head=NEG_HEAD)}
    stale = 0
    for path, text in files.items():
        full = os.path.join(ROOT, path)
        if check:
            old = open(full, encoding="utf-8").read() if os.path.exists(full) else ""
            if old == text:
                print(f"{path}: up to date")
                continue
            stale += 1
            print(f"mlkem_prog: {path} differs from a fresh run; rerun rtl/mlkem/tools/mlkem_prog.py")
            diff = difflib.unified_diff(old.splitlines(), text.splitlines(), path, "fresh", lineterm="")
            for line in list(diff)[:40]:
                print(line)
        else:
            os.makedirs(os.path.dirname(full), exist_ok=True)
            with open(full, "w", encoding="utf-8") as f:
                f.write(text)
            print(f"wrote {path}")
    if stale:
        sys.exit(1)


if __name__ == "__main__":
    main(sys.argv)
