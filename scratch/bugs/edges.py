import re,os,collections
root='/tmp/au'
def strip(s): return re.compile(r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*.*?\*/',re.S).sub(lambda m:re.sub(r'[^\n]',' ',m.group()),s)
for b in('main','5b','5c'):
    edge=collections.defaultdict(list); asc=[]; nopk=[]
    for d,_,fs in os.walk(f'{root}/{b}'):
        tp='third_party' in d
        for f in sorted(fs):
            if not f.endswith(('.sv','.svh','.v','.vh')): continue
            p=os.path.join(d,f); s=strip(open(p,errors='replace').read()); r=p[len(root)+1:]
            L=lambda i:s.count('\n',0,i)+1
            for m in re.finditer(r'\b(posedge|negedge|edge)\s+([^\s,);]+(?:\s*\[[^\]]*\])*)',s):
                edge[('UVM ' if tp else '')+m.group(1)+' '+m.group(2)].append(f'{r}:{L(m.start())}')
            # every packed range: [a:b] straight after a type keyword/packed/another range or before an identifier in a decl
            for m in re.finditer(r'\b(logic|bit|reg|wire|input|output|inout|signed|unsigned|var|packed|tri|localparam|parameter|typedef|enum)\s*((?:\[[^\]]*\]\s*)+)',s):
                for g in re.findall(r'\[([^\]]*)\]',m.group(2)):
                    if ':' in g and not re.search(r'[-+]:',g):
                        lo=g.rsplit(':',1)[1].strip()
                        if lo!='0': asc.append((tp,r,L(m.start()),' '.join(m.group().split())))
                    elif ':' not in g: nopk.append((tp,r,L(m.start()),' '.join(m.group().split())))
    print('=====',b)
    for k,v in sorted(edge.items()): print('  ',k,len(v),v[0] if len(v)==1 else '')
    print(' packed ranges not ending in 0:'); [print('   ',*x) for x in asc]
    print(' [N] without colon after a type:'); [print('   ',*x) for x in nopk[:40]]
