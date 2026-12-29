#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
"""What can a soft reset of the engine still disturb? Answered from the netlist after place and route.

    python3 fpga/mlkem-image/flow/clr_trace.py <SsPcieTop_ba.v from mlkem-image-async's artifact>

A soft reset clears the engine's flops through their reset pins, and what comes out of them then changes late
(rtl/mlkem/README.md, "The soft reset and the DMA"). SmartTime lists at most 2,000 such paths. This walks all
of them: from the Q of every flop cleared by rst_e_n_q, through the logic, to the next flop, RAM or multiplier.

  1. Outside the engine, with both outputs of SsMlkemClrGate held at 0, as they are while the reset is low:
     only C2H's payload (data and last) may still be reached. Anything else fails.
  2. Inside the engine: the registers without a reset, and the RAM pins, that can be reached. Printed, not
     judged: read it against the README's list.

It also fails if a uSRAM is left anywhere but in the seed file and the polynomial slots: nothing else may rely
on reading one a cycle after a write (README, "Reading a word just written").

It is built to err towards reporting too much:

  - A net counts as fixed only through a cell whose function is written down here from Microchip's simulation
    model: the lookup tables in LUT, INV_BA, SLE_IP_EN and CFG4_IP_ABCD's inverters.
  - Carry chains pass everything on. So does a multiplier, registered or not: some of ours have no register
    between inputs and output.
  - It stops with an error at what it doesn't know: a table (.INIT) on any other type of cell, a statement it
    can't read, a flop used as a latch, or a cell inside the engine that isn't listed in OUT.

So it can report a path that isn't there. It misses one only if a cell's function or outputs are written down
wrong here, or if the netlist isn't the one that was programmed."""
import collections
import re
import sys

PAYLOAD = re.compile(r'^u_dma/u_c2h/u_infifo/(byp_(sec|last)_q\S* D|mem_(sec|last)\S* [AB]_DIN)$')
USRAM = re.compile(r'^u_user/u_mlkem/u_eng/(u_words/u_seeds|u_pf)/')    # where a uSRAM may be
GATES = ('u_user/u_mlkem/u_gate/tvalid_g', 'u_user/u_mlkem/u_gate/tready_g')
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
    """Holds nets0 at 0 and works out what else is fixed by that."""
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


def reset_of(n):
    """The flop or net at the root of flop n's reset, or None if it has no reset."""
    x = cells[n][1]['ALn'][0]
    if value(x) is not None:
        return None
    while x in drive and cells[drive[x]][0] in ('GB', 'RGB', 'INV_BA', 'CFG1'):
        x = cells[drive[x]][1]['A'][0]
    return drive.get(x, x)


def show(title, pins):
    print(f'\n{title}: {len(pins)}')
    short = collections.Counter(re.sub(r'\[\d+\]', '[]', re.sub(r'_\d+(?=_|/|$)', '_#', n)) + ' ' + k for n, k in pins)
    for s, c in sorted(short.items()):
        print(f'{c:6} {s}')


for g in GATES:
    if g not in cells or init[g] != 8 or not re.search('rst_e_n_q', cells[g][1]['B'][0]):
        fail(f'{g} is not an AND with rst_e_n_q in this netlist')
rams = [n for n, (t, _) in cells.items() if t == 'RAM64x12_IP']
if any(not USRAM.match(n) for n in rams):
    fail(f'uSRAMs outside the seed file and the slots: {[n for n in rams if not USRAM.match(n)]}')
lsrams = sum(t == 'RAM1K20_IP' for t, _ in cells.values())
print(f'{len(rams)} uSRAMs, all in the seed file and the slots; {lsrams} LSRAMs')
flops = [n for n, (t, _) in cells.items() if t == 'SLE']
if any(value(cells[n][1]['LAT'][0]) != 0 for n in flops):
    fail('a flop is used as a latch')
reset = {n: reset_of(n) for n in flops}
cleared = [n for n in flops if reset[n] and 'rst_e_n_q' in reset[n]]
start = {cells[n][1]['Q'][0] for n in cleared}
print(f'{len(cells)} cells, {len(flops)} flops, {len(cleared)} of them cleared by rst_e_n_q')
inside = {e for e in walk(start) if e[0].startswith('u_user/u_mlkem/')}
odd = sorted({f'{n} ({cells[n][0]})' for n, _ in inside if cells[n][0] not in OUT})
if odd:
    fail(f'cells inside the engine that this script does not know: {odd}')
is_flop = {e for e in inside if cells[e[0]][0] == 'SLE'}
show('Inside the engine, flops without a reset', {e for e in is_flop if not reset[e[0]]})
show('Inside the engine, RAM pins', {e for e in inside if cells[e[0]][0].startswith('RAM')})
show('Inside the engine, multiplier pins (the paths go on through them)',
     {e for e in inside if cells[e[0]][0] == 'MACC_IP'})
settle(cells[g][1]['Y'][0] for g in GATES)
outside = {e for e in walk(start) if not e[0].startswith('u_user/u_mlkem/')}
show('Outside the engine, with the gate closed', outside)
bad = sorted(f'{n} {k}' for n, k in outside if not PAYLOAD.match(f'{n} {k}'))
print('\nCLR_TRACE', f'FAIL: not payload: {bad}' if bad else f'pass: {len(outside)} pins outside, all payload', f'({len(cleared)} cleared flops)')
sys.exit(bool(bad))
