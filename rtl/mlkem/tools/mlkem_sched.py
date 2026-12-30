# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
"""mlkem_sched.py: from the program in FIPS 203 order to the order the engine runs it in (design 1828,
"The overlapped engine"; plan 7.B). mlkem_prog.py calls it; it writes no file.

The engine has six units. Its sequencer starts micro-ops in ROM order, one at a time, and doesn't wait
for the last one to finish: a micro-op starts when every unit in its WAIT MASK is idle. A unit's own bit
is always in its mask, so a unit holds one micro-op at a time.

This file does four things:
  resolve()   gives every polynomial result a name of its own, and finds what depends on what
  allocate()  walks a given order: a physical slot for each result, a wait mask for each micro-op
  prove()     checks that the masks cover every hazard WHATEVER the units' times are
  replay()    the sequencer's clock: exact start cycles for given unit times
and search() looks for a good order (slow, run by hand: the order it finds is committed as ORDER in
mlkem_prog.py, so no build depends on the search).

prove()'s argument. Let k be a micro-op whose mask has unit U. When k starts, U is idle, so everything
started on U before k has finished. So i has finished when j starts if some k at or before j in the
order, and after i, has i's unit in its mask. No cycle count appears in that, so it holds for any
sampling time.
"""
import random

UNITS = ("NTT", "BM", "EL", "HIO", "COD", "MOV")     # bit 0 .. 5 of the wait mask (ssMlkemPkg::unit_e)
ISSUE = 2                                             # FETCH and ISSUE: two starts are at least 2 cycles apart
NOT_RUN = ("U_RESPOND", "U_WIPE", "U_END")


class SchedError(Exception):
    """An order that isn't legal, or masks that leave a hazard open."""


def unit_of(u, pname):
    k = u["kind"]
    if k == "U_POLY":
        n = pname[u["op"]]
        return "NTT" if n in ("NTT", "INTT") else "BM" if n in ("BM", "BMACC") else "EL"
    return {"U_CBD": "HIO", "U_SAMPLE": "HIO", "U_HASH": "HIO", "U_ENCODE": "COD", "U_DECODE": "COD"}.get(k, "MOV")


def resolve(uops, effects, pname, latency):
    """uops in source order, slots as the program names them. Returns one record a micro-op:
    unit, lat (cycles from start to done), smp, rd and wr (values, words and flags), new (the value it
    creates or None), vals (every value it touches), ports (word-memory ports), dep (indexes)."""
    cur, n, ops = {}, 0, []
    for u in uops:
        if u["kind"] in NOT_RUN:
            continue
        r, w, clob = effects(u)
        un = unit_of(u, pname)
        name = pname[u["op"]] if u["kind"] == "U_POLY" else ""
        operand = {f: ("v", cur[u[f]]) for f in "ab" if u[f][0] == "SP_SLOT" and u[f] in cur}
        rd = {("v", cur[x]) if x[0] == "SP_SLOT" else x for x in r}
        wr = {("v", cur[x]) for x in clob} | {x for x in w if x[0] != "SP_SLOT"}
        new = None
        for x in w:
            if x[0] == "SP_SLOT":
                if name != "BMACC":
                    new = ("v", n)
                    cur[x] = n
                    n += 1
                wr.add(("v", cur[x]))
                operand["d"] = ("v", cur[x])
        ports = {"R" + s for s, _ in r if s != "SP_SLOT"} | {"W" + s for s, _ in w if s != "SP_SLOT"}
        if un == "HIO":
            ports.discard("RSP_SEED")                 # SsMlkemHashIo has a seed read port of its own
        if u["flag"] != "FL_NONE":                     # CMP and DECODE set a flag, SELECT and MASK read it
            (wr if u["kind"] in ("U_CMP", "U_DECODE") else rd).add(("flag", u["flag"]))
        ops.append({"unit": un, "lat": latency(u), "smp": u["kind"] == "U_SAMPLE", "rd": rd, "wr": wr, "new": new,
                    "vals": {x for x in rd | wr if x[0] == "v"}, "ports": ports, "operand": operand})
    lw, lr = {}, {}
    for i, o in enumerate(ops):
        o["dep"] = ({lw[x] for x in o["rd"] | o["wr"] if x in lw} | {j for x in o["wr"] for j in lr.get(x, ())}) - {i}
        for x in o["rd"]:
            lr.setdefault(x, set()).add(i)
        for x in o["wr"]:
            lw[x], lr[x] = i, set()
    return ops


def allocate(ops, order, nslots):
    """For one order: slot (value -> physical slot) and mask (micro-op -> set of units)."""
    if sorted(order) != list(range(len(ops))):
        raise SchedError("the order doesn't have every micro-op once")
    pos = {i: k for k, i in enumerate(order)}
    uses, slot, held, mask, last_on, end, t = {}, {}, {}, {}, {}, {}, 0
    for i in order:
        for v in ops[i]["vals"]:
            uses.setdefault(v, []).append(i)
    for i in order:
        o = ops[i]
        late = [j for j in o["dep"] if pos[j] > pos[i]]
        if late:
            raise SchedError(f"micro-op {i} is ordered before {late[0]}, which it needs")
        need = set(o["dep"]) | {last_on[u] for u in last_on if ops[last_on[u]]["ports"] & o["ports"]}
        for v in o["vals"]:
            need |= {j for j in uses[v] if pos[j] < pos[i]}
        if o["new"]:
            dead = [s for s in range(nslots) if s not in held or all(pos[j] < pos[i] for j in uses[held[s]])]
            if not dead:
                raise SchedError(f"micro-op {i} needs a slot and all {nslots} are in use")
            s = min(dead, key=lambda x: max(end[j] for j in uses[held[x]]) if x in held else -1)
            need |= set(uses[held[s]]) if s in held else set()
            held[s], slot[o["new"]] = o["new"], s
        mask[i] = {ops[j]["unit"] for j in need if last_on.get(ops[j]["unit"]) == j} | {o["unit"]}
        t = max([t + ISSUE] + [end[last_on[u]] for u in mask[i] if u in last_on])
        end[i] = t + o["lat"] + 2
        last_on[o["unit"]] = i
    return slot, mask


def prove(ops, order, slot, mask):
    """Every hazard, from the order and the masks alone. Raises SchedError naming the first one open."""
    done = set()                                      # finished whenever the micro-op at hand starts
    before = []
    for j in order:
        a = ops[j]
        done |= {i for i in before if ops[i]["unit"] in mask[j]}
        for i in before:
            if i in done:
                continue
            b = ops[i]
            if a["unit"] == b["unit"]:
                raise SchedError(f"{j} can start while {i} runs on the same unit, {a['unit']}")
            if i in a["dep"]:
                raise SchedError(f"{j} can start before {i}, which it needs, has finished")
            if a["ports"] & b["ports"]:
                raise SchedError(f"{j} and {i} can use {sorted(a['ports'] & b['ports'])[0]} together")
            if {slot[v] for v in a["vals"]} & {slot[v] for v in b["vals"]}:
                raise SchedError(f"{j} and {i} can use one slot together")
        before.append(j)
    for i in range(len(ops)):
        for v in ops[i]["dep"]:
            if order.index(v) > order.index(i):
                raise SchedError(f"{i} is ordered before {v}, which it needs")


def replay(ops, order, mask, sample):
    """The sequencer, cycle for cycle. sample(i) is SAMPLE i's unit time. Cycle 0 is the job's first
    FETCH; the first start is at 2. Returns (job_cycles, {i: (start, done)})."""
    t, idle, span = 0, {}, {}
    for i in order:
        o = ops[i]
        t = max([t + ISSUE] + [idle.get(u, 0) for u in mask[i]])
        done = t + (sample(i) if o["smp"] else o["lat"])
        span[i], idle[o["unit"]] = (t, done), done + 2     # done, busy bit clear, ISSUE: start two later
    return max([t + ISSUE] + list(idle.values())), span


# ---- The search (by hand: mlkem_prog.py --search) ----
def greedy(ops, prio, nslots, window, sample):
    """List scheduling with priorities. Returns (cycles, order), or None if the slots run out."""
    left = {}
    for i, o in enumerate(ops):
        for v in o["vals"]:
            left.setdefault(v, set()).add(i)
    pend, run, done, live, order = set(range(len(ops))), {}, set(), set(), []
    t = t_issue = ISSUE
    fin = 0
    while pend or run:
        for i in [i for i, e in run.items() if e <= t]:
            del run[i]
            done.add(i)
            for v in ops[i]["vals"]:
                left[v].discard(i)
                if not left[v]:
                    live.discard(v)
        if t >= t_issue and pend:
            units = {ops[i]["unit"] for i in run}
            ports = {p for i in run for p in ops[i]["ports"]}
            vals = {v for i in run for v in ops[i]["vals"]}
            lo = min(pend)
            can = [i for i in pend if i <= lo + window and ops[i]["dep"] <= done and ops[i]["unit"] not in units
                   and not ops[i]["ports"] & ports and not ops[i]["vals"] & vals
                   and (not ops[i]["new"] or len(live) < nslots)]
            if can:
                i = max(can, key=lambda k: prio[k])
                pend.discard(i)
                run[i] = t + (sample if ops[i]["smp"] else ops[i]["lat"]) + 2
                fin = max(fin, run[i])
                order.append(i)
                if ops[i]["new"]:
                    live.add(ops[i]["new"])
                t_issue = t + ISSUE
            elif not run:
                return None
        nxt = list(run.values()) + ([t_issue] if t_issue > t else [])
        t = min(nxt) if nxt else t
    return fin, order


def search(ops, nslots, sample, iters, seed=1):
    path = [0] * len(ops)
    for i in reversed(range(len(ops))):
        path[i] += sample if ops[i]["smp"] else ops[i]["lat"]
        for j in ops[i]["dep"]:
            path[j] = max(path[j], path[i])
    rnd = random.Random(seed)
    best, base, bw = (10 ** 9, None), path, 12
    for k in range(iters):
        w = (8, 12, 16, 24, 40, 999)[k] if k < 6 else rnd.choice((bw, bw, 8, 12, 16, 20, 24, 32, 48))
        s = 0 if k < 6 else rnd.choice((30, 150, 500, 1500))
        p = [x + rnd.gauss(0, s) * (rnd.random() < 0.4) for x in (base if k % 3 else path)]
        r = greedy(ops, p, nslots, w, sample)
        if r and r[0] < best[0]:
            best, base, bw = r, p, w
    return best
