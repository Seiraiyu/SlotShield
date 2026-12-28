# #1013 and #1014: functions with an effect the constant evaluator ignores, all-constant calls, and repeat counts
import re,os,sys,collections
R='/tmp/au/'
def strip(s,keep=False):
    f=lambda m: re.sub(r'[^\n]',' ',m.group()) if m.group()[0]!='"' or not keep else '"'+re.sub(r'[^\n]','s',m.group()[1:-1])+'"'
    return re.compile(r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*.*?\*/',re.S).sub(f,s)
EFF=re.compile(r'\$(f?display[bho]?|f?write[bho]?|f?strobe|monitor|info|warning|swrite[bho]?|sformat|fflush|fclose|fopen|fgets|fgetc|fscanf|fread|feof|readmem[hb]|fseek|rewind|cast|sscanf|value\$plusargs|test\$plusargs|system)\b(?!f)')
MAC=re.compile(r'`uvm_(info|warning|error|fatal)\w*|`SS_CHECK\w*')
def par(s,i):
    d=0
    for j in range(i,len(s)):
        if s[j] in '([{': d+=1
        elif s[j] in ')]}':
            d-=1
            if d==0: return j
    return len(s)
def split(a):
    o=[];d=0;c=''
    for ch in a:
        if ch in '([{':d+=1
        if ch in ')]}':d-=1
        if ch==',' and d==0:o.append(c);c=''
        else:c+=ch
    if c.strip() or o:o.append(c)
    return [x.strip() for x in o]
def load(sel):
    S={}
    for b,v in sel:
        for d,_,fs in os.walk(R+b):
            if ('third_party' in d)!=v: continue
            for f in fs:
                if f.endswith(('.sv','.svh','.v')): S[os.path.join(d,f)[len(R):]]=strip(open(os.path.join(d,f),errors='replace').read(),True)
    return S
KW=set('if else for foreach while repeat return begin end case endcase inside signed unsigned int bit logic string byte automatic static void function new this super default and or not posedge negedge'.split())
def run(name,sel):
    S=load(sel); F={}; consts=set()
    for r,s in S.items():
        for m in re.finditer(r'\b(?:localparam|parameter)\b([^;]*?)(?=;|\)\s*\()',s,re.S):
            consts|=set(re.findall(r'(\w+)\s*(?:\[[^\]]*\]\s*)*=(?!=)',m.group(1)))
        for m in re.finditer(r'\benum\b[^{]*\{([^}]*)\}',s): consts|=set(re.findall(r'(\w+)\s*(?:=[^,]*)?(?:,|$)',m.group(1).strip()))
        for m in re.finditer(r'\bgenvar\s+(\w+)',s): consts.add(m.group(1))
        for m in re.finditer(r'(?<![\w.])function\b([^;]*?);(.*?)\bendfunction\b',s,re.S):
            pre=s[max(0,m.start()-60):m.start()]
            if re.search(r'\b(import|extern|pure)\b[^;]*$',pre): continue
            h=' '.join(m.group(1).split()); q=h.split('(')[0].split()
            if not q: continue
            nm=q[-1].split('::')[-1]; void='void' in q or nm=='new'
            F.setdefault(nm,[]).append(dict(r=r,l=s.count('\n',0,m.start())+1,h=h,b=m.group(2),void=void,span=(r,m.start(),m.end()),virt='virtual' in pre.split(';')[-1]))
    # transitive ignored effects, for non-void functions
    own={};calls={}
    for nm in F:
        o=set();c=set()
        for f in F[nm]:
            o|={x.group() for x in EFF.finditer(f['b'])}|{x.group() for x in MAC.finditer(f['b'])}
            if re.search(r'\bstatic\b',f['b']): o.add('static local')
            c|={x for x in re.findall(r'\b(\w+)\s*\(',f['b']) if x in F and x!=nm}
        own[nm]=o;calls[nm]=c
    dirty={n for n in F if own[n]}
    while True:
        add={n for n in F if n not in dirty and calls[n]&dirty}
        if not add: break
        dirty|=add
    def eff(nm): return (own[nm]|{'via '+c for c in calls[nm]&dirty}) if nm in dirty else set()
    print('=====',name,len(S),'files,',sum(len(v) for v in F.values()),'function bodies,',sum(1 for v in F.values() for f in v if not f['void']),'non-void')
    risky={}
    for nm in sorted(F):
        if all(f['void'] for f in F[nm]): continue
        e=eff(nm)
        if e: risky[nm]=e
    print(' non-void functions with an effect the evaluator may ignore:',len(risky))
    if '-q' not in sys.argv or 'uvm' not in name:
        for nm,e in risky.items():
            for f in F[nm]:
                if not f['void']: print('   ',f['r'].split('uvm-core/src/')[-1]+':'+str(f['l']),f['h'][:100],'|',' '.join(sorted(e))[:170])
    def isconst(a):
        if a=='' : return False
        a=re.sub(r'"[^"]*"','0',a); a=re.sub(r"\d*'s?[bdhoBDHO][0-9a-fA-F_xXzZ?]+|'[01xz]|\b\d+(\.\d+)?\b",'0',a); a=re.sub(r'`__(FILE|LINE)__','0',a)
        ids=[x for x in re.findall(r'\$?[`A-Za-z_][\w.]*(?:::\w+)*',a)]
        return all(x.split('::')[-1] in consts or x in('int','unsigned','longint','signed','bit','logic','string','byte','$clog2','$bits') for x in ids)
    print(' calls of those with no variable argument (or none):')
    n=0;tot=0
    for r,s in sorted(S.items()):
        for m in re.finditer(r'(?<![\w`$])((?:\w+(?:\s*#\([^()]*\))?(?:::|\.))*)(\w+)\s*(\()?',s):
            nm=m.group(2)
            if nm not in risky: continue
            if any(f['r']==r and re.search(r'\bfunction\b[^;]*$',s[s.rfind(';',0,m.start())+1:m.start()]) for f in F[nm]): continue
            if m.group(3): e=par(s,m.end()-1); a=split(s[m.end():e])
            else:
                if not re.match(r'\s*[;,)=<>!&|?:+\-*\]]',s[m.end():m.end()+3]) or re.match(r'\s*(=(?!=)|<=)',s[m.end():m.end()+4]): continue
                a=[]
            a=[x for x in a if x]
            tot+=1
            if all(isconst(re.sub(r'^\.\w+\s*\((.*)\)$',r'\1',x,flags=re.S)) for x in a):
                n+=1; L=s.count('\n',0,m.start())
                print('   ',r.split('uvm-core/src/')[-1]+':'+str(L+1),' '.join(s.split('\n')[L].split())[:150])
    print('  ',n,'of',tot,'call sites')
    print(' repeat counts that are not literal:')
    for r,s in sorted(S.items()):
        for m in re.finditer(r'\brepeat\s*\(',s):
            e=par(s,m.end()-1); c=' '.join(s[m.end():e].split())
            if re.fullmatch(r'[\d_]+',c): continue
            j=e+1; b=re.match(r'\s*begin\b',s[j:])
            if b:
                d=0
                for k in re.finditer(r'\b(begin|end|case|endcase|fork|join\w*)\b',s[j:]):
                    d+=1 if k.group() in('begin','case','fork') else -1
                    if d==0: body=s[j:j+k.end()]; break
            else: body=s[j:s.find(';',j)+1]
            print('   ',r.split('uvm-core/src/')[-1]+':'+str(s.count('\n',0,m.start())+1),'repeat',c,'| const' if isconst(c) else '| VAR','|',' '.join(body.split())[:230])
g=sys.argv[1]
run(g,[('main',True)] if g=='uvm-core' else [(g,False)])
