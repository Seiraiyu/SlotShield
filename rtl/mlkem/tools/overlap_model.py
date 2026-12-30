#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
"""overlap_model.py: what the ss 5 engine would take if its units ran at the same time (ss 7's design).

A calculation, not a measurement: it reads the committed program and cycle model (mlkem_prog.py),
reorders each program for a sequencer that starts micro-ops in order but doesn't wait for the last one,
and replays the result. Plan 7.B moves the parts that hold into mlkem_prog.py and deletes this file.

The hardware it models: one micro-op per unit at a time; a slot, and each word memory's read and write
port, used by one micro-op at a time; a five-bit wait mask per micro-op, one bit per unit. A micro-op
starts when its own unit and every unit in its mask are idle. The mask is enough: a unit holds at most
one micro-op, so whatever a micro-op depends on has finished unless it is the last one started there.
The replay uses the masks only, then checks every dependence, slot and port against the times it got.

usage: python3 rtl/mlkem/tools/overlap_model.py        (under a minute on six cores)
"""
import random
from concurrent.futures import ProcessPoolExecutor

import mlkem_prog as mp

UNITS = ("NTT", "BM", "EL", "HIO", "COD", "MOV")
OPS = ("KEYGEN", "ENCAPS", "DECAPS")
SAMPLE = 231      # one SAMPLE's unit cycles with the usual three SHAKE128 blocks: (12,477-10,384)/9 - 2
SLOW = 45         # what a fourth block adds: 24 rounds and up to 21 words
ISSUE = 2         # FETCH and START, as in SsMlkemSeq
C, PC, E, _, _ = mp.load()
mp.E_ALL.update(E)
PNAME = {v: k[2:] for k, v in E.items() if k.startswith("P_")}


def unit_of(u):
    k = u["kind"]
    if k == "U_POLY":
        n = PNAME[u["op"]]
        return "NTT" if n in ("NTT", "INTT") else "BM" if n in ("BM", "BMACC") else "EL"
    return {"U_CBD": "HIO", "U_SAMPLE": "HIO", "U_HASH": "HIO", "U_ENCODE": "COD", "U_DECODE": "COD"}.get(k, "MOV")


def load(op, extra):
    """The program with every polynomial result as a new value, so slot reuse isn't a dependence."""
    cur, n, ops = {}, 0, []
    for u in mp.PROGRAMS[op](C, E):
        if u["kind"] in ("U_RESPOND", "U_WIPE", "U_END"):
            continue
        r, w, cl = mp.effects(u, C, PNAME)
        name = PNAME[u["op"]] if u["kind"] == "U_POLY" else ""
        rd = [("v", cur[x]) for x in sorted(r) if x[0] == "SP_SLOT"]
        words_r = {x for x in r if x[0] != "SP_SLOT"}
        words_w = {x for x in w if x[0] != "SP_SLOT"}
        if u["flag"] != "FL_NONE":
            (words_w if u["kind"] in ("U_CMP", "U_DECODE") else words_r).add(("flag", u["flag"]))
        dst, new = None, False
        for x in w:
            if x[0] == "SP_SLOT":
                new = name != "BMACC"
                if new:
                    cur[x] = n
                    n += 1
                dst = ("v", cur[x])
        ports = set()
        if u["kind"] not in ("U_CBD", "U_SAMPLE"):   # those read 4 words from HashIo's own seed copy
            ports = {"R" + s for s, _ in words_r if s != "flag"} | {"W" + s for s, _ in words_w if s != "flag"}
            if unit_of(u) == "HIO":                   # HashIo has its own seed-file read port
                ports.discard("RSP_SEED")
        lat = SAMPLE if u["kind"] == "U_SAMPLE" else mp.latency(u, C, PC, E) - C["LAT_SEQ"]
        un = unit_of(u)
        lat += extra * (7 if un == "NTT" else 1)      # more register stages in the slot path
        ops.append({"unit": un, "lat": lat, "rd": rd, "wr": rd[:1] if cl else [], "dst": dst, "new": new,
                    "wr_words": words_w, "rd_words": words_r, "ports": ports, "smp": u["kind"] == "U_SAMPLE"})
    return ops


def deps(ops):
    d, lw, lr = [], {}, {}
    for i, o in enumerate(ops):
        r = set(o["rd"]) | o["rd_words"]
        w = set(o["wr"]) | o["wr_words"] | ({o["dst"]} if o["dst"] else set())
        d.append({lw[x] for x in r | w if x in lw} | {j for x in w for j in lr.get(x, ())} - {i})
        for x in r:
            lr.setdefault(x, set()).add(i)
        for x in w:
            lw[x], lr[x] = i, set()
    return d


def vals(o):
    return set(o["rd"]) | ({o["dst"]} if o["dst"] else set())


def schedule(ops, dep, prio, nslots, window, done_lat):
    """List scheduling. Returns (cycles, order) or None when the slots run out."""
    left = {}
    for i, o in enumerate(ops):
        for v in vals(o):
            left.setdefault(v, set()).add(i)
    pend, run, done, live = set(range(len(ops))), {}, set(), set()
    t = t_issue = fin = 0
    order = []
    while pend or run:
        for i in [i for i, e in run.items() if e <= t]:
            del run[i]
            done.add(i)
            for v in vals(ops[i]):
                left[v].discard(i)
                if not left[v]:
                    live.discard(v)
        if t >= t_issue and pend:
            ub = {ops[i]["unit"] for i in run}
            pb = set().union(*(ops[i]["ports"] for i in run)) if run else set()
            vb = set().union(*(vals(ops[i]) for i in run)) if run else set()
            lo = min(pend)
            c = [i for i in pend if i <= lo + window and dep[i] <= done and ops[i]["unit"] not in ub
                 and not ops[i]["ports"] & pb and not vals(ops[i]) & vb and (not ops[i]["new"] or len(live) < nslots)]
            if c:
                i = max(c, key=lambda k: prio[k])
                pend.discard(i)
                run[i] = t + ops[i]["lat"] + done_lat
                fin = max(fin, run[i])
                order.append(i)
                if ops[i]["new"]:
                    live.add(ops[i]["dst"])
                t_issue = t + ISSUE
            elif not run:
                return None
        t = min(list(run.values()) + ([t_issue] if t_issue > t else [])) if run or t_issue > t else t
    return fin, order


def search(ops, dep, nslots, done_lat, iters):
    n = len(ops)
    path = [0] * n
    for i in reversed(range(n)):
        path[i] += ops[i]["lat"]
        for j in dep[i]:
            path[j] = max(path[j], path[i])
    rnd = random.Random(1)
    best, base, bw = (10 ** 9, None), path, 12
    for k in range(iters):
        w = (8, 12, 16, 24, 40, 999)[k] if k < 6 else rnd.choice((bw, bw, 8, 12, 16, 20, 24, 32, 48))
        s = 0 if k < 6 else rnd.choice((30, 150, 500, 1500))
        p = [x + rnd.gauss(0, s) * (rnd.random() < 0.4) for x in (base if k % 3 else path)]
        r = schedule(ops, dep, p, nslots, w, done_lat)
        if r and r[0] < best[0]:
            best, base, bw = r, p, w
    return best


def hardware(ops, dep, order, nslots, done_lat):
    """What the generator would emit: a slot for each value and a wait mask for each micro-op."""
    uses, slot, free_after, mask = {}, {}, {s: set() for s in range(nslots)}, {}
    pos = {i: k for k, i in enumerate(order)}
    for i in order:
        for v in vals(ops[i]):
            uses.setdefault(v, []).append(i)
    last_on, end_nom, t = {}, {}, -ISSUE
    held = {}                                         # slot -> value
    for i in order:
        o = ops[i]
        need = set(dep[i])
        for v in vals(o):
            need |= {j for j in uses[v] if pos[j] < pos[i]}
        need |= {last_on[u] for u in last_on if ops[last_on[u]]["ports"] & o["ports"]}
        if o["new"]:
            cand = [s for s in range(nslots) if s not in held or all(pos[j] < pos[i] for j in uses[held[s]])]
            s = min(cand, key=lambda s: max([end_nom[j] for j in uses[held[s]]] + [0]) if s in held else -1)
            need |= set(uses[held[s]]) if s in held else set()
            held[s], slot[o["dst"]] = o["dst"], s
        mask[i] = {ops[j]["unit"] for j in need if last_on.get(ops[j]["unit"]) == j}
        t = max([t + ISSUE] + [end_nom[last_on[u]] for u in mask[i] | {o["unit"]} if u in last_on])
        end_nom[i] = t + o["lat"] + done_lat
        last_on[o["unit"]] = i
    return slot, mask


def replay(ops, dep, order, slot, mask, done_lat, slow):
    """The sequencer, using masks only; then every hazard is checked against the times."""
    t, busy, span = -ISSUE, {}, {}
    for i in order:
        o = ops[i]
        t = max([t + ISSUE] + [busy.get(u, 0) for u in mask[i] | {o["unit"]}])
        busy[o["unit"]] = t + o["lat"] + done_lat + (slow() if o["smp"] else 0)
        span[i] = (t, busy[o["unit"]])
    for i in order:
        assert all(span[j][1] <= span[i][0] for j in dep[i]), "dependence"
    for a in order:
        for b in order:
            if a < b and span[a][0] < span[b][1] and span[b][0] < span[a][1]:
                assert ops[a]["unit"] != ops[b]["unit"] and not ops[a]["ports"] & ops[b]["ports"], "port"
                assert not {slot[v] for v in vals(ops[a])} & {slot[v] for v in vals(ops[b])}, "slot"
    return max(e for _, e in span.values()), span


def case(a):
    op, nslots, extra, done_lat, iters = a
    ops = load(op, extra)
    dep = deps(ops)
    fin, order = search(ops, dep, nslots, done_lat, iters)
    slot, mask = hardware(ops, dep, order, nslots, done_lat)
    rnd = random.Random(2)
    nom, span = replay(ops, dep, order, slot, mask, done_lat, lambda: 0)
    many = [replay(ops, dep, order, slot, mask, done_lat, lambda: SLOW * (rnd.random() < 0.1))[0] for _ in range(100)]
    worst = replay(ops, dep, order, slot, mask, done_lat, lambda: SLOW)[0]
    share = {u: round(100 * sum(e - s for i, (s, e) in span.items() if ops[i]["unit"] == u) / nom) for u in UNITS}
    serial = sum(o["lat"] + C["LAT_SEQ"] for o in ops)
    return serial, nom, min(many), max(many), worst, share


def main():
    cases = [(12, 0, 2), (10, 0, 2), (12, 2, 4), (10, 2, 4)]   # slots, extra slot stages, done-to-start cycles
    jobs = [(op, *k, 900) for k in cases for op in OPS]
    with ProcessPoolExecutor(6) as ex:
        res = list(ex.map(case, jobs))
    for n, k in enumerate(cases):
        r = res[3 * n:3 * n + 3]
        print(f"slots={k[0]} extra_stages={k[1]} done_to_start={k[2]}")
        for op, x in zip(OPS, r):
            print(f"  {op:6} serial={x[0]} overlapped={x[1]} random_4th_blocks={x[2]}..{x[3]} all_slow={x[4]} busy%={x[5]}")
        print(f"  mean   serial={sum(x[0] for x in r) / 3:.0f} overlapped={sum(x[1] for x in r) / 3:.0f}")


if __name__ == "__main__":
    main()
