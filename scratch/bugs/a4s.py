#!/usr/bin/env python3
"""Scratch: run ci/jobs.toml sim jobs at HEAD with extra ryusim options (3 at a time) and print each verdict.
usage: a4s.py <tag> <option,option> <job>...   Job sources come from HEAD; nothing in the worktree is used."""
import json, os, re, subprocess, sys, tempfile, time, tomllib, hashlib
from concurrent.futures import ThreadPoolExecutor
os.environ['SUBAYA_PROJECT'] = '360'
sh = lambda *a: subprocess.run(a, capture_output=True, text=True)
tag, opts, jobs = sys.argv[1], [o for o in sys.argv[2].split(',') if o], sys.argv[3:]
J = tomllib.loads(sh('git', 'show', 'HEAD:ci/jobs.toml').stdout)['job']
J['bugs-probe'] = dict(top='bugs_probe', tb='scratch/bugs/bugs_probe.sv', sources=['verif/common', 'rtl/poly'], include=['verif/common'])
J['bugs-uvmshapes'] = dict(top='bugs_uvmshapes', tb='scratch/bugs/bugs_uvmshapes.sv', sources=['verif/common'], include=['verif/common'])
J['bugs-shapes2'] = dict(top='bugs_shapes2', tb='scratch/bugs/bugs_shapes2.sv', sources=['verif/common'], include=['verif/common'])
J['bugs-shapes3'] = dict(top='bugs_shapes3', tb='scratch/bugs/bugs_shapes3.sv', sources=['verif/common'], include=['verif/common'])
J['bugs-shapes4'] = dict(top='bugs_shapes4', tb='scratch/bugs/bugs_shapes4.sv', sources=['verif/common'], include=['verif/common'])
J['min-swrite'] = dict(top='t', tb='scratch/bugs/min_swrite.sv')
J['min-930'] = dict(top='t', tb='scratch/bugs/min_930.sv')
J['min-swrite2'] = dict(top='t', tb='scratch/bugs/min_swrite2.sv')
J['fold-probe'] = dict(top='fold_probe', tb='scratch/bugs/fold_probe.sv', plusargs=['+kinds=5'])
for n, t in (('pcie-irq', 'ss_pcie_irq_tb.sv'), ('dma-plain-reset', 'ss_dma_tb.sv')): J['wait-' + n] = dict(J[n], tb='scratch/bugs/wait/' + t)
J['wait-dma-regs'] = json.loads(json.dumps(J['dma-regs']).replace('verif/dma/uvm', 'scratch/bugs/wait/uvm'))
# #900: the engine modules no plain bench instantiates, one operation per run, a quarter of the NIST cases each
for op, n in (('keygen', 25), ('encaps', 50), ('decaps', 52)):
    J['a4s-nist-' + op] = dict(J['mlkem-uvm-nist-s0'], plusargs=['+UVM_TESTNAME=ss_mlkem_nist_test', f'+kat_vectors=/src/verif/kat/vectors/mlkem768_{op}.hex', f'+kat_cases={n}', '+kat_shards=4', '+kat_shard=0'])
J['r965-port'] = dict(top='r965_port', tb='scratch/r965/r965_port.sv', include=['verif/common', 'scratch/r965'], sources=['verif/common', 'scratch/r965/r965_body.svh', 'rtl/poly', 'rtl/keccak', 'rtl/mlkem', 'verif/mlkem/SsMlkemLeakyWrap.sv', 'verif/mlkem/tb/ss_mlkem_wipe_check.sv', 'verif/mlkem/uvm/ss_mlkem_axis_if.sv'])
def one(n):
    j = J[n]; out = f'scratch/out/{tag}/{n}'; os.makedirs(out, exist_ok=True)
    with tempfile.TemporaryDirectory() as S:
        ar = subprocess.run(['git', 'archive', 'HEAD', *j.get('sources', []), j['tb'], *j.get('dpi', [])], capture_output=True)
        if ar.returncode: return f'== {n}: {ar.stderr.decode()}'
        subprocess.run(['tar', '-x', '-C', S], input=ar.stdout, check=True)
        c = ['suya', 'sim', 'run', '--tool', 'ryusim', '--cluster', 'runner-home1', '--source', S, '--tb', j['tb'], '--top', j['top'], '--no-cache', '--no-trace', '--json']
        for i in j.get('include', []): c += ['--arg', f'-I/src/{i}']
        for d in j.get('dpi', []): c += ['--arg', f'/src/{d}']
        if j.get('uvm_dpi'): c += [f"--arg=--uvm-dpi=/src/{j['uvm_dpi']}"]
        for o in opts: c += [f'--arg={o}']
        for p in j.get('plusargs', []) + ['+seed=1', '+ryusim_seed=1']: c += ['--arg', p]
        r = sh(*c)
    open(f'{out}/submit.json', 'w').write(r.stdout)
    try: i = json.loads(r.stdout)['item']['id']
    except Exception: return f'== {n}: no run: {r.stderr[-300:]}'
    while True:
        q = sh('suya', 'sim', 'report', str(i), '--json')
        try: st = json.loads(q.stdout)['item']['status']
        except Exception: st = '?'
        if st not in ('queued', 'running', 'claimed', 'pending', '', '?'): break
        time.sleep(5)
    sh('suya', 'sim', 'fetch', str(i), '--kind', 'log', '--out', f'{out}/log.txt')
    t = open(f'{out}/log.txt', errors='replace').read()
    inv = re.findall(r'invoke: ryusim compile.*', t)
    keep = [l[:200] for l in t.splitlines() if re.search(r'^(shown|FOLD|to bit|function by|module var|p=|PROBE|TB_RESULT|R965 (sweep|model|history))|CHECK FAILED|error:|^UVM_(ERROR|FATAL)', l)][:14]
    return '\n'.join([f'== {n} sim {i} {st} opts_seen={[o for o in opts if inv and o in inv[0]]} log {hashlib.sha256(t.encode()).hexdigest() if False else hashlib.sha256(open(f"{out}/log.txt","rb").read()).hexdigest()}', *keep])
with ThreadPoolExecutor(3) as ex:
    for r in ex.map(one, jobs): print(r, flush=True)
