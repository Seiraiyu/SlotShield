#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
"""What can a reset in the cluster still disturb? Answered from the netlist after place and route.

    python3 fpga/mlkem-image/flow/clr_trace.py <SsPcieTop_ba.v from mlkem-image-async's artifact> [--open <k>]

A reset clears flops through their reset pins, and what comes out of them then changes late
(rtl/mlkem/README.md, "The soft reset and the DMA"). SmartTime lists at most 2,000 such paths. This walks all
of them: from the Q of every cleared flop, through the logic, to the next flop, RAM or multiplier. Two resets:

  1. The soft reset clears the whole cluster. With both outputs of the cluster's SsMlkemClrGate held at 0, as
     they are while rst_d_n_q is low, only two things outside the cluster may still be reached: C2H's payload
     (data and last), and the register file's read data (a read of an ENG_* register in that very cycle).
  2. Engine k's own reset (rst_e_n_q: a job past its deadline, or ENG_RESET) clears engine k and its Keccak core
     while everything else runs on. With both outputs of its SsMlkemClrGate held at 0, only address and data
     pins of its own banks' RAMs, and the data pins of the answer's word 1, may be reached outside them. So not
     another engine, not the collector, not the DMA, and no state or enable of its own banks. One walk each.

It also fails if the copies of a reset register aren't fed alike (one_reset below), or if a uSRAM is left anywhere but in the seed files and the polynomial slots: nothing else may rely
on reading one a cycle after a write (README, "Reading a word just written").

--open <k> leaves engine k's gate open: the negative. It must fail, or the walk proves nothing.

It is built to err towards reporting too much:

  - A net counts as fixed only through a cell whose function is written down here from Microchip's simulation
    model: the lookup tables in LUT, INV_BA, SLE_IP_EN and CFG4_IP_ABCD's inverters.
  - Carry chains pass everything on. So does a multiplier, registered or not: some of ours have no register
    between inputs and output.
  - It stops with an error at what it doesn't know: a table (.INIT) on any other type of cell, a statement it
    can't read, a flop used as a latch, or a cell inside the cluster that isn't listed in OUT.

So it can report a path that isn't there. It misses one only if a cell's function or outputs are written down
wrong here, or if the netlist isn't the one that was programmed."""
import collections
import re
import sys

CLUSTER = 'u_user/u_cluster/'
WRAP = CLUSTER + 'l_eng[%d].l_on.u_eng/'          # SsClusterEng number k
PAYLOAD = re.compile(r'^u_dma/u_c2h/u_infifo/(byp_(sec|last)_q\S* D|mem_(sec|last)\S* [AB]_DIN)$')
RDATA = re.compile(r'^u_dma/u_regs/rdata_q\S* D$')
BANK = re.compile(r'^u_banks/l_bank\[\d\]\.(u_[io]buf/\S* [AB]_(ADDR|DIN)|out_w1_sec_q\S* D)$')
USRAM = re.compile(r'^u_user/u_cluster/l_eng\[\d\]\.l_on\.u_eng/u_eng/(u_words/u_seeds|u_pf)/')    # where a uSRAM may be
OUT = {'ARI1_CC': ('S', 'Y', 'FCO', 'P', 'Y3', 'Y3A'), 'INV_BA': ('Y',), 'CFG4_IP_ABCD': ('Y', 'IPB', 'IPC', 'IPD'),
       'SLE_IP_EN': ('IPEN',), 'CC_CONFIG': ('CO', 'CC'), 'FCEND_BUFF_CC': ('CO',), 'GB': ('Y',), 'RGB': ('Y',),
       'SLE': ('Q',), 'RAM64x12_IP': ('R_DATA', 'ACCESS_BUSY'), 'RAM1K20_IP': ('A_DOUT', 'B_DOUT', 'ACCESS_BUSY'),
       'MACC_IP': ('P', 'CDOUT', 'OVFL_CARRYOUT', 'BCOUT'), 'VCC': ('Y',), 'GND': ('Y',),
       **{c: ('Y',) for c in ('CFG0', 'CFG1', 'CFG2', 'CFG3', 'CFG4', 'CFG4A')}}
LUT = ('ARI1_CC', 'CFG0', 'CFG1', 'CFG2', 'CFG3', 'CFG4', 'CFG4A', 'CFG4_IP_ABCD')    # the cells table() can evaluate
SEQ = ('SLE', 'RAM1K20_IP')
PASS = {'IPB': 'B', 'IPC': 'C', 'IPD': 'D'}    # CFG4_IP_ABCD hands these inputs on, inverted, to a RAM's pins


def fail(why):
    sys.exit(f'CLR_TRACE FAIL: {why}')


def scan(s, sep):
    """Splits s at sep outside brackets, strings and escaped names."""
    part, depth, i = [], 0, 0
    while i < len(s):
        ch, j = s[i], i + 1
        if ch == '\\':
            while not s[j].isspace():
                j += 1
        elif ch == '"':
            j = s.index('"', j) + 1
        elif ch in '({':
            depth += 1
        elif ch in ')}':
            depth -= 1
        elif ch == sep and depth == 0:
            yield ''.join(part)
            part, i = [], j
            continue
        part.append(s[i:j])
        i = j
    if ''.join(part).strip():
        yield ''.join(part)


def nets(e):
    e = e.strip()
    if e.startswith('{'):
        return [n for x in scan(e[1:-1], ',') for n in nets(x)]
    return [re.sub(r'\s+', '', e).lstrip('\\')] if e else []


def read(path):
    v = open(path, encoding='utf-8').read()
    v = v[v.index(');', v.index('module SsPcieTop')) + 2:]
    cells, init = {}, {}
    for st in scan(v, ';'):
        m = re.match(r'\s*(\w+)\s+(#\s*\(.*?\)\s*\)\s+)?(\\\S+\s|[A-Za-z_]\w*)\s*\((.*)\)\s*$', st, re.S)
        if re.match(r'\s*((input|output|inout|wire|endmodule)\b|assign \w+_(GND|VCC) = \3_power_net1)', st):
            continue
        if not m:
            fail(f"can't read this statement: {' '.join(st.split())[:200]}")
        name, pins = m[3].strip().lstrip('\\'), {}
        for p in scan(m[4], ','):
            q = re.match(r'\s*\.(\w+)\s*\((.*)\)\s*$', p, re.S)
            if q:
                pins[q[1]] = nets(q[2])
        cells[name] = (m[1], pins)
        h = re.search(r"\.INIT\s*\(\s*\d+'h([0-9A-Fa-f]+)\s*\)", m[2] or '')
        if bool(h) != (m[1] in LUT):
            fail(f"{name} is a {m[1]} {'with' if h else 'without'} a table this script can read")
        if h:
            init[name] = int(h[1], 16) & 0xffff      # ARI1_CC: the low 16 bits are Y's table
    return cells, init


cells, init = read(sys.argv[1])
load, drive = collections.defaultdict(list), {}
for n, (t, p) in cells.items():
    for k, ns in p.items():
        for x in ns:
            if k in OUT.get(t, ()):
                drive[x] = n
            else:
                load[x].append((n, k))
val = {p['Y'][0]: int(t == 'VCC') for t, p in cells.values() if t in ('VCC', 'GND')}
ties = dict(val)


def value(x):
    if x in val:
        return val[x]
    m = None if x in drive else re.search(r"(?:^|/|_)(VCC|GND)\w*$|^1'b([01])$", x)
    return None if not m else int(m[1] == 'VCC') if m[1] else int(m[2])


def table(n):
    """Lookup table n: the inputs it still depends on, and its value if that is fixed."""
    p = cells[n][1]
    # Bit 0 of the table's index first, as in Microchip's simulation models: ARI1's order is its own.
    pins = [k for k in ('BCDA' if cells[n][0] == 'ARI1_CC' else 'ABCD') if k in p]
    vs = [value(p[k][0]) if p[k] else 0 for k in pins]
    rows = [r for r in range(1 << len(pins)) if all(x is None or (r >> i) & 1 == x for i, x in enumerate(vs))]
    got = {(init[n] >> r) & 1 for r in rows}
    if len(got) == 1:
        return (), got.pop()
    return [k for i, k in enumerate(pins) if vs[i] is None
            and any((init[n] >> r ^ init[n] >> (r ^ 1 << i)) & 1 for r in rows)], None


def settle(nets0):
    """Holds nets0 at 0 and works out what else is fixed by that. Forgets what the last call fixed."""
    val.clear()
    val.update(ties)
    todo = list(nets0)
    val.update(dict.fromkeys(todo, 0))
    while todo:
        x = todo.pop()
        for n, k in load[x]:
            t, p = cells[n]
            new = {}
            if n in init:
                new = {p['Y'][0]: table(n)[1]} if p['Y'] else {}
                if t == 'CFG4_IP_ABCD':
                    new.update({p[o][0]: 1 - value(p[i][0]) for o, i in PASS.items()
                                if p.get(o) and p[i] and value(p[i][0]) is not None})
            elif t == 'INV_BA':
                new = {p['Y'][0]: 1 - val[x]}
            elif t == 'SLE_IP_EN':
                new = {p['IPEN'][0]: val[x]}
            for y, b in new.items():
                if b is not None and y not in val:
                    val[y] = b
                    todo.append(y)


def walk(start):
    """Every cell pin at the end of a path from the nets in start."""
    seen, todo, end = set(start), list(start), set()
    while todo:
        x = todo.pop()
        if value(x) is not None:
            continue
        for n, k in load[x]:
            t, p = cells[n]
            if t in SEQ or t not in OUT or (t == 'RAM64x12_IP' and k not in ('R_ADDR', 'BLK_EN')):
                end.add((n, k))
                continue
            if t == 'MACC_IP':
                end.add((n, k))
            outs = [o for o in OUT[t] if PASS.get(o, k) == k]
            if n in init and k not in table(n)[0]:
                outs.remove('Y')
            for y in (y for o in outs for y in p.get(o, ())):
                if y not in seen:
                    seen.add(y)
                    todo.append(y)
    return end


def root(x):
    """The cell or net that net x comes from, through clock buffers and inverters."""
    while x in drive and cells[drive[x]][0] in ('GB', 'RGB', 'INV_BA', 'CFG1'):
        x = cells[drive[x]][1]['A'][0]
    return drive.get(x, x)


def reset_of(n):
    """The flop or net at the root of flop n's reset, or None if it has no reset."""
    x = cells[n][1]['ALn'][0]
    return None if value(x) is not None else root(x)


def one_reset(where):
    """Synthesis may copy a reset register, and then one copy clears the flops and another closes the gate. The
    copies in where must be fed alike (D, enable, clock, reset), so that they fall on the same clock edge."""
    regs = [n for n in flops if re.match(re.escape(where) + r'\w*$', n)]
    fed = {tuple(root(p[k][0]) if value(p[k][0]) is None else value(p[k][0]) for k in ('D', 'EN', 'SLn', 'CLK', 'ALn'))
           for p in (cells[n][1] for n in regs)}
    if len(fed) != 1:
        fail(f'the copies of {where} are fed differently, or there are none: {regs} {fed}')
    copies.append(f'{where}: {len(regs)}')


def show(title, pins):
    print(f'\n{title}: {len(pins)}')
    short = collections.Counter(re.sub(r'\[\d+\]', '[]', re.sub(r'_\d+(?=_|/|$)', '_#', n)) + ' ' + k for n, k in pins)
    for s, c in sorted(short.items()):
        print(f'{c:6} {s}')


def gate(where, reset):
    """The two output nets of the SsMlkemClrGate in where, after checking that it is an AND with reset."""
    out = []
    for g in (f'{where}u_gate/tvalid_g', f'{where}u_gate/tready_g'):
        if g not in cells or init[g] != 8 or not any(re.search(reset, cells[g][1][k][0]) for k in 'AB'):
            fail(f'{g} is not an AND with {reset} in this netlist')
        out.append(cells[g][1]['Y'][0])
    return out


def q_of(flops):
    return {cells[n][1]['Q'][0] for n in flops}


opened = int(sys.argv[3]) if sys.argv[2:3] == ['--open'] else None
engines = sorted({int(m[1]) for m in (re.match(re.escape(CLUSTER) + r'l_eng\[(\d)\]\.l_on\.', n) for n in cells) if m})
if not engines or opened not in [None, *engines]:
    fail(f'engines in this netlist: {engines}')
rams = [n for n, (t, _) in cells.items() if t == 'RAM64x12_IP']
if any(not USRAM.match(n) for n in rams):
    fail(f'uSRAMs outside the seed files and the slots: {[n for n in rams if not USRAM.match(n)]}')
lsrams = sum(t == 'RAM1K20_IP' for t, _ in cells.values())
print(f'{len(engines)} engines; {len(rams)} uSRAMs, all in the seed files and the slots; {lsrams} LSRAMs')
flops = [n for n, (t, _) in cells.items() if t == 'SLE']
if any(value(cells[n][1]['LAT'][0]) != 0 for n in flops):
    fail('a flop is used as a latch')
odd = sorted({f'{n} ({t})' for n, (t, _) in cells.items() if n.startswith(CLUSTER) and t not in OUT})
if odd:
    fail(f'cells inside the cluster that this script does not know: {odd}')
reset = {n: reset_of(n) for n in flops}
bad, copies = [], []

# ---- 1. the soft reset: every flop whose reset comes out of the cluster's own reset registers ----
cleared = [n for n in flops if (reset[n] or '').startswith(CLUSTER)]
roots = collections.Counter(re.sub(r'\[\d\]', '[]', reset[n]) for n in cleared)
print(f'{len(cells)} cells, {len(flops)} flops, {len(cleared)} of them cleared by the soft reset, from {dict(roots)}')
stray = sorted({r for r in map(reset.get, cleared) if not re.search(r'/rst_[bde]_n_q\w*$', r)})
if stray:
    fail(f'reset by something else than rst_b, rst_d or rst_e: {stray}')
one_reset(CLUSTER + 'rst_d_n_q')
settle(gate(CLUSTER, 'rst_d_n_q'))
outside = {e for e in walk(q_of(cleared)) if not e[0].startswith(CLUSTER)}
show('Soft reset: outside the cluster, with its gate closed', outside)
bad += [f'soft reset: {n} {k}' for n, k in outside if not PAYLOAD.match(f'{n} {k}') and not RDATA.match(f'{n} {k}')]

# ---- 2. each engine's own reset ----
total = 0
for e in engines:
    here = WRAP % e
    mine = [n for n in cleared if re.match(re.escape(here) + r'rst_e_n_q\w*$', reset[n])]
    if len(mine) < 1000 or not all(n.startswith((here + 'u_eng/', here + 'u_keccak/')) for n in mine):
        fail(f'engine {e}: rst_e_n_q clears {len(mine)} flops, and must clear the engine and its Keccak core only')
    one_reset(here + 'rst_e_n_q')
    one_reset(here + 'rst_b_n_q')
    shut = gate(here, 'rst_e_n_q')
    settle([] if e == opened else shut)
    out = {p for p in walk(q_of(mine)) if not p[0].startswith((here + 'u_eng/', here + 'u_keccak/'))}
    total += len(out)
    if e == engines[0] or e == opened:
        show(f'Engine {e} reset ({len(mine)} flops cleared): outside the engine, gate {"open" if e == opened else "closed"}', out)
    else:
        print(f'\nEngine {e} reset ({len(mine)} flops cleared): {len(out)} pins outside the engine')
    bad += [f'engine {e}: {n} {k}' for n, k in out if not (n.startswith(here) and BANK.match(f'{n[len(here):]} {k}'))]

print('\nReset registers and their copies, each fed alike:', '; '.join(copies))
print('\nCLR_TRACE', f'FAIL: {len(bad)} pins that must not be reached: {sorted(bad)[:20]}' if bad else
      f'pass: {len(engines)} engines, {len(outside)} pins outside the cluster, {total} outside the engines, all allowed')
sys.exit(bool(bad))
