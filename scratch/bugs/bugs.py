import re,os,sys,collections
root='/tmp/au'
def strip(s): return re.compile(r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*.*?\*/',re.S).sub(lambda m:re.sub(r'[^\n]',' ',m.group()),s)
def blk(s,i):
    d=0;p=0
    for k in re.finditer(r'\b(begin|end|case|casez|casex|endcase|fork|join|join_any|join_none)\b|[;()]',s[i:]):
        w=k.group()
        if w=='(':p+=1
        elif w==')':p-=1
        elif w==';':
            if d==0 and p==0:
                j=i+k.end(); m=re.match(r'\s*else\b',s[j:])
                if m: continue
                return j
        elif w in('end','endcase','join','join_any','join_none'):
            d-=1
            if d==0:
                j=i+k.end(); m=re.match(r'\s*(:\s*\w+)?\s*else\b',s[j:])
                if m: continue
                return j
        else:d+=1
    return len(s)
seen=set()
def rep(k,r,L,t):
    key=(k,r.split('/',1)[1],t)
    if key in seen: return
    seen.add(key); out[k].append(f'{r}:{L}: {t}')
out=collections.defaultdict(list)
for b in('main','5b','5c'):
    for d,_,fs in os.walk(f'{root}/{b}'):
        if 'third_party' in d: continue
        for f in sorted(fs):
            if not f.endswith(('.sv','.svh')): continue
            p=os.path.join(d,f); s=strip(open(p,errors='replace').read()); r=p[len(root)+1:]
            L=lambda i:s.count('\n',0,i)+1
            line=lambda i:' '.join(s[s.rfind('\n',0,i)+1:s.find('\n',i)].split())[:170]
            ids=set(re.findall(r'\b[A-Za-z_]\w*\b',s))
            for x in sorted(ids):
                if x.endswith('_') and len(x)>1: rep('930 name ending _ (partner in file: %s)'%(x[:-1] in ids),r,L(re.search(r'\b'+x+r'\b',s).start()),x)
            for m in re.finditer(r'\brepeat\s*\(',s):
                e=s.find(')',m.end()); a=s[m.end():e]
                if not re.fullmatch(r'\s*\d+\s*',a): rep('934 repeat',r,L(m.start()),line(m.start()))
            signed=set(re.findall(r'\b(?:int|byte|shortint|longint|integer)\s+(?!unsigned)(\w+)',s))|set(re.findall(r'\bsigned\s*(?:\[[^\]]*\])?\s*(\w+)',s))
            for m in re.finditer(r'\b(?:int|integer)\s+(?!unsigned)\w+[^;()]*;',s):
                signed|=set(re.findall(r',\s*(\w+)',m.group()))
            for m in re.finditer(r"\[([^\[\]]*)\]",s):
                g=m.group(1)
                if re.search(r"\w+'\s*\(",g):
                    if any(re.search(r'\b'+v+r'\b',g) for v in signed): rep('932 sized cast of a signed var in an index',r,L(m.start()),line(m.start()))
                elif any(re.search(r'\b'+v+r'\b',g) for v in signed) and re.search(r'-(?!:)',g) and not re.search(r'^\s*[\w:]+\s*-\s*1\s*:\s*0',g): rep('932 signed var minus something in an index',r,L(m.start()),line(m.start()))
            for m in re.finditer(r"'[zZ]\b|'[bhdBHD][0-9a-fA-F_xX]*[zZ?]|\btri\b",s): rep('933 z literal',r,L(m.start()),line(m.start()))
            for m in re.finditer(r"\bfunction\b([^;]*?);(.*?)\bendfunction\b",s,re.S):
                h=' '.join(m.group(1).split())
                if re.search(r'\bvoid\b|\bnew\b',h) or re.search(r'import|extern|pure',line(m.start())): continue
                nm=re.search(r'([\w:]+)\s*(?:\(|$)',h).group(1).split('::')[-1]
                if not re.search(r'\breturn\b|\b'+nm+r'\b\s*(\[[^=]*\]\s*)?(<?=)',m.group(2)): rep('985 function without result',r,L(m.start()),h[:140])
            fn=set(re.findall(r'\bfunction\b[^;(]*?(\w+)\s*\(',s))
            for m in re.finditer(r'\bassign\b([^;]*);',s):
                c=[x for x in re.findall(r'\b(\w+)\s*\(',m.group(1)) if not x.isdigit()]
                if c: rep('1001 assign calling a function',r,L(m.start()),' '.join(m.group().split())[:150])
            for m in re.finditer(r'\balways(?:_ff)?\s*@\s*\(([^)]*)\)',s):
                if 'edge' not in m.group(1): rep('level list',r,L(m.start()),line(m.start())); continue
                body=s[m.end():blk(s,m.end())]; body2=re.sub(r'\bfor\s*\([^;]*;[^;]*;[^)]*\)','',body)
                loc=set(re.findall(r'\b(?:automatic\s+)?(?:int|bit|logic|string|int unsigned|longint unsigned)\s*(?:unsigned)?\s*(?:\[[^\]]*\])*\s*(\w+)\s*(?:=|;|,)',body2))
                bw=set(re.findall(r'(?:^|[;\n)]|\bbegin\b|\belse\b)\s*([A-Za-z_][\w.]*)\s*(?:\[[^\]]*\]\s*)*(?:=(?!=)|\+=|\+\+|-=)',body2))-loc-{'else','begin'}
                if bw: rep('939/971 blocking write in a clocked block',r,L(m.start()),' '.join(sorted(bw)))
            for m in re.finditer(r'\balways_comb\b',s):
                body=s[m.end():blk(s,m.end())]
                w=[(x.group(1),' '.join(x.group(2).split())) for x in re.finditer(r'\b([A-Za-z_]\w*)((?:\s*\[[^\]]*\]|\.\w+)+)\s*=(?!=)',body)]
                for nm,sel in sorted(set(w)):
                    allr=re.findall(r'\b'+nm+r'\b((?:\s*\[[^\]]*\]|\.\w+)*)\s*(<?=(?!=))?',body)
                    reads=[x for x,op in allr if op!='=' ]
                    if reads: rep('979 comb writes part and reads same var',r,L(m.start()),f'{nm} W{sel} R{reads[:5]}')
                if re.search(r'\$(display|error|fatal|write)|\+\+|\+=|push_back',re.sub(r'\bfor\s*\([^;]*;[^;]*;[^)]*\)','',body)): rep('978/905 comb with a side effect or accumulation',r,L(m.start()),' '.join(re.findall(r'\$\w+\b|\w+\s*\+=|\w+\+\+',body))[:120])
for k in sorted(out):
    print('==',k,len(out[k])); [print('   ',x) for x in out[k]]
