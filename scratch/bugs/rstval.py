# every edge-triggered block with an async reset: reset-branch RHS (and condition) that isn't built from literals/params
import re,os
root='/tmp/au'
def strip(s): return re.compile(r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*.*?\*/',re.S).sub(lambda m:re.sub(r'[^\n]',' ',m.group()),s)
def stmt_end(s,i):
    d=0;p=0
    for k in re.finditer(r'\b(begin|end|case|casez|casex|endcase)\b|[;()]',s[i:]):
        w=k.group()
        if w=='(':p+=1
        elif w==')':p-=1
        elif w==';':
            if d==0 and p==0:return i+k.end()
        elif w in('end','endcase'):
            d-=1
            if d==0:return i+k.end()
        else:d+=1
    return len(s)
for b in('main','5b','5c'):
    n=0;odd=[];byedge={}
    for d,_,fs in os.walk(f'{root}/{b}'):
        if 'third_party' in d: continue
        for f in fs:
            if not f.endswith(('.sv','.svh','.v')): continue
            s=strip(open(os.path.join(d,f),errors='replace').read()); r=os.path.join(d,f)[len(root)+1:]
            for m in re.finditer(r'\balways(?:_ff)?\s*@\s*\(\s*posedge\s+\w+\s*(?:,|or)\s*(?:neg|pos)edge\s+(\w+)\s*\)',s):
                n+=1; c=re.compile(r'\s*(begin(?:\s*:\s*\w+)?)?\s*if\s*\(\s*!\s*'+m.group(1)+r'\s*\)').match(s,m.end())
                L=s.count('\n',0,m.start())+1
                if not c: odd.append((r,L,'NO PLAIN if(!rst)',s[m.end():m.end()+80].split('\n')[0:3])); continue
                body=s[c.end():stmt_end(s,c.end())]
                for a in re.finditer(r'([\w.\[\]:+\- ]+?)\s*(<=|(?<![=!<>])=(?!=))\s*([^;]+);',body):
                    v=re.sub(r"\d*'s?[bdhoBDHO][0-9a-fA-F_xXzZ]+|'[01xz]|\b\d+\b",'',a.group(3))
                    ids=[x for x in re.findall(r"[A-Za-z_]\w*(?:::\w+)?",v)]
                    lhs=a.group(1).strip().split('\n')[-1]
                    if ids: odd.append((r,L,lhs+' '+a.group(2)+' '+' '.join(a.group(3).split())))
                rest=re.sub(r'[^;]*?(<=|=)[^;]*;','',body)
                if re.search(r'\b(if|case|for)\b',body): odd.append((r,L,'control flow in reset branch'))
                if re.search(r'\$?\w+\s*\([^;]*\)\s*;',rest): odd.append((r,L,'call: '+' '.join(rest.split())[:90]))
    print('=====',b,'async-reset blocks:',n)
    for o in sorted(odd): print('  ',*o)
