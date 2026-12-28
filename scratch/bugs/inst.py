import re,os,tomllib,collections
R='/tmp/au/'
def strip(s): return re.compile(r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*.*?\*/',re.S).sub(' ',s)
ran='poly-ntt-roundtrip poly-basemul poly-cbd-rand poly-sample-ntt-seed poly-elem-add poly-compress poly-bank2 keccak-rand dma-plain-smoke dma-plain-errors dma-plain-reset mlkem-codec-encode mlkem-codec-decode mlkem-cmp bringup-echo pcie-irq pcie-status apb-probe'.split()
for b in('main','5b','5c'):
    M={};
    for d,_,fs in os.walk(R+b):
        if 'third_party' in d: continue
        for f in fs:
            if f.endswith('.sv'):
                p=os.path.join(d,f)
                for m in re.finditer(r'^\s*(?:module|interface)\s+(\w+)(.*?)^\s*end(?:module|interface)',strip(open(p).read()),re.S|re.M): M[m.group(1)]=(p[len(R)+len(b)+1:],m.group(2))
    G={k:{x for x in re.findall(r'\b(\w+)\s*(?:#\s*\(|\s\w+\s*(?:\[[^\]]*\]\s*)?\()',v[1]) if x in M and x!=k} for k,v in M.items()}
    def reach(t):
        o=set(); q=[t]
        while q:
            x=q.pop()
            if x in o or x not in G: continue
            o.add(x); q+=G[x]
        return o
    J=tomllib.load(open(R+b+'/ci/jobs.toml','rb'))['job']
    cov=set().union(*(reach(J[j]['top']) for j in ran if j in J))
    rtl=sorted(k for k,v in M.items() if v[0].startswith(('rtl/','fpga/')))
    miss=[k for k in rtl if k not in cov]
    print('==',b,len(rtl),'RTL modules;',len(miss),'not in the plain benches run'+('' if b=='5b' else ' (by the same job names)'))
    for k in miss:
        js=[j for j,v in J.items() if v.get('top') in G and k in reach(v['top'])]
        print('  ',k,M[k][0],'| sim jobs that reach it:',js[:12],len(js))
