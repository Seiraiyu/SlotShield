#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
"""What a cluster-probe build measured, from its unpacked artifact.

    python3 fpga/cluster-probe/flow/probe_report.py <directory with the reports> <engines expected>

  PROBE_ENGINE  cells of each SsMlkemTop in the synthesis netlist
  PROBE_AREA    the number of engines, the cells outside them, and all cells
  PROBE_USED    a line of Libero's resource table after its netlist compile (interface LUTs included)
  PROBE_TIMING  the card's clock: verdict, constraint, worst slack, Fmax, setup checks without a constraint
  PROBE_PATH    its five worst register-to-register paths
  PROBE_PART_CYCLE  a path with less than a full cycle, and the Fmax it allows
  PROBE_FMAX    the result: the lowest of all these

Exits 1, "not a measurement", when the engine count is wrong, an engine has lost cells (Synplify removed or
merged something, so the build doesn't stand for a full cluster), or a setup check has no constraint.
Missing timing (a synthesis-only build, or place and route that didn't finish) is printed as "none"; it
isn't an error here. Never read a line of this as "the image meets timing": see the README."""
import collections
import pathlib
import re
import sys
import xml.etree.ElementTree as ET

CLOCK = 'clk_axi_100m'
# 95% of the one engine in build 1049's netlist (fa2bea0): 21,524 LUTs, 6,666 flops, 46, 4, 52.
FLOOR = {'lut': 20447, 'dff': 6332, 'math': 46, 'lsram': 4, 'usram': 52}
KIND = {**{c: 'lut' for c in ('CFG1', 'CFG2', 'CFG3', 'CFG4', 'ARI1')}, 'SLE': 'dff', 'MACC_PA': 'math',
        'MACC_PA_BC_ROM': 'math', 'RAM1K20': 'lsram', 'RAM64x12': 'usram'}
MOD = re.compile(r'^module\s+(\\?\S+?)\s*(\(|$)')
CELL = re.compile(r'^\s*([A-Za-z_]\w*)\s+(.*)$')
NAME = re.compile(r'(\\\S+|[A-Za-z_]\w*)\s*\(\s*(\.|$)')    # the instance name: before the port list
bad, fmax = [], []


def netlist(path):
    """Each module's instances as (cell or module, instance name). An instance starts a line."""
    lines = path.read_text(encoding='utf-8', errors='replace').splitlines()
    names = {m[1] for m in map(MOD.match, lines) if m}
    mods, cur = {}, None
    for i, line in enumerate(lines):
        m = MOD.match(line)
        if m:
            cur = mods.setdefault(m[1], [])
        elif line.startswith('endmodule'):
            cur = None
        elif cur is not None:
            m = CELL.match(line)
            if m and m[1] in names:
                n = NAME.search(' '.join([m[2]] + lines[i + 1:i + 3]))
                cur.append((m[1], n[1].lstrip('\\') if n else '?'))
            elif m and m[1] in KIND:
                cur.append((m[1], ''))
    return mods


def area(path, want):
    mods, memo = netlist(path), {}

    def total(mod):
        if mod not in memo:
            c = collections.Counter()
            for kind, _ in mods[mod]:
                c.update(total(kind) if kind in mods else {KIND[kind]: 1})
            memo[mod] = c
        return memo[mod]

    def engines(mod, at):
        for kind, name in mods[mod]:
            if kind not in mods:
                continue
            if re.match(r'SsMlkemTop(_|$)', kind):
                yield at + name, total(kind)
            else:
                yield from engines(kind, at + name + '/')

    def show(c):
        return ' '.join(f'{k}={c[k]}' for k in FLOOR)

    found = list(engines('SsPcieTop', ''))
    rest = collections.Counter(total('SsPcieTop'))
    for at, c in found:
        print(f'PROBE_ENGINE {at} {show(c)}')
        rest.subtract(c)
        bad.extend(f'{at} has {c[k]} {k}, under {v}' for k, v in FLOOR.items() if c[k] < v)
    print(f"PROBE_AREA engines={len(found)} rest: {show(rest)} all: {show(total('SsPcieTop'))}")
    if len(found) != want:
        bad.append(f'{len(found)} engines in the netlist, expected {want}')


def rows(node):
    return [[(c.text or '').strip() for c in r.findall('cell')] for r in node.iter('row')]


def timing(xml, cover):
    root, worst = ET.parse(xml).getroot(), None
    for s in root.findall('section'):
        if s.findtext('name') == 'Summary':
            worst = next((r for r in rows(s) if r and r[0] == CLOCK), None)
        if s.findtext('name') == f'Clock Domain {CLOCK}':
            paths = [r for q in s.findall('section') if q.findtext('name') == 'SET Register to Register'
                     for t in q.findall('table')[:1] for r in rows(t)]
    if not worst or not worst[3]:
        bad.append(f'no slack for {CLOCK}')
        return None
    period, slack = float(worst[1]), float(worst[3])
    free = next(int(r[2]) for r in rows(ET.parse(cover).getroot()) if r and r[0] == 'Total Setup')
    verdict = 'unknown' if free else 'met' if slack >= 0 else 'failed'
    print(f'PROBE_TIMING {verdict} period={period} slack={slack} fmax={1000 / (period - slack):.1f} MHz '
          f'corner={worst[4]} unconstrained={free}')
    if free:
        bad.append(f'{free} setup checks have no constraint')
    for r in paths:
        print(f'PROBE_PATH slack={r[4]} {r[1]} -> {r[2]}')
        part_cycle(r[1], r[2], period, float(r[4]), float(r[8]))
    fmax.append(1000 / (period - slack))
    return period


def part_cycle(start, end, period, slack, least):
    """A path that has only half a cycle loses twice as much per MHz, so its Fmax isn't 1 / (period - slack).
    Libero's own minimum period shows one: for a full-cycle path it is period - slack, less the jitter."""
    if least > period - slack + 0.01:
        print(f'PROBE_PART_CYCLE slack={slack} fmax={1000 / least:.1f} MHz {start} -> {end}')
        fmax.append(1000 / least)


def more_paths(rpt, period):
    """The same check over paths100.rpt, for every clock with the card clock's period."""
    text = rpt.read_text(errors='replace')
    if f'Clock Domain {CLOCK}\n' not in text:
        return
    text, n = text.split(f'Clock Domain {CLOCK}\n', 1)[1].split('\nClock Domain ')[0], 0
    for m in re.finditer(r'^Path \d+\n((?: +.*\n)+)', text, re.M):
        f = dict(re.findall(r'^ +(From|To|Slack \(ns\)|Minimum Period \(ns\)): +(\S+)', m[1], re.M))
        if len(f) == 4:
            n += 1
            part_cycle(f['From'], f['To'], period, float(f['Slack (ns)']), float(f['Minimum Period (ns)']))
    print(f'PROBE_PATHS100 {n} paths of {CLOCK} read')


def main():
    d, want = pathlib.Path(sys.argv[1]), int(sys.argv[2])
    nets = sorted(d.glob('SsPcieTop.v')) or sorted(d.glob('SsPcieTop.vm'))
    if nets:
        area(nets[0], want)
    else:
        bad.append('no synthesis netlist')
    for f in sorted(d.glob('*_compile_netlist_resources.rpt')):
        for line in f.read_text().split('Detailed')[0].splitlines():
            if re.match(r'\| (4LUT|DFF|uSRAM|LSRAM|Math) ', line):
                print('PROBE_USED ' + ' '.join(line.replace('|', ' ').split()) + ' %')
    xml, cover = d / 'SsPcieTop_max_timing_multi_corner.xml', d / 'SsPcieTop_timing_constraints_coverage.xml'
    if xml.exists() and cover.exists():
        period = timing(xml, cover)
        if period and (d / 'paths100.rpt').exists():
            more_paths(d / 'paths100.rpt', period)
        if fmax:
            print(f'PROBE_FMAX {min(fmax):.1f} MHz')
    else:
        print('PROBE_TIMING none: this build has no timing report')
    if bad:
        sys.exit('PROBE_RESULT not a measurement: ' + '; '.join(bad))
    print('PROBE_RESULT measured')


main()
