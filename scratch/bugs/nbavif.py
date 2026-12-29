# Every "<=" that is a statement (not a comparison) inside a class, interface or package, plus clocking blocks,
# virtual interface declarations and event controls with iff. Per tree.
import subprocess,re,sys
def sh(*a): return subprocess.run(a,capture_output=True,text=True).stdout
def strip(t):
    t=re.sub(r'"(?:\\.|[^"\\\n])*"','""',t)
    t=re.sub(r'/\*.*?\*/',lambda m:'\n'*m.group(0).count('\n'),t,flags=re.S)
    return re.sub(r'//[^\n]*','',t)
for ref in sys.argv[1:]:
    fs=[f for f in sh('git','ls-tree','-r','--name-only',ref).split('\n') if re.search(r'\.(sv|svh|v|vh)$',f)]
    n=0; print('=====',ref,len(fs),'files')
    for f in fs:
        t=strip(sh('git','show',f'{ref}:{f}'))
        for m in re.finditer(r'\bvirtual\s+(?:interface\s+)?(?!class\b|function\b|task\b|protected\b|local\b|static\b|pure\b)(\w+)\s*(?:#\([^;]*?\))?\s*(?:\.\w+\s*)?(\w+)\s*[;,=)]',t):
            print('VIF ',f,m.group(1),m.group(2))
        if re.search(r'\bclocking\b',t): print('CLK ',f,'clocking')
        # scopes: walk tokens
        st=[]; 
        for m in re.finditer(r'\b(endclass|endinterface|endmodule|endpackage|endprogram|class|interface|module|package|program)\b|<=|@\s*\([^)]*\biff\b[^)]*\)|\bassert\s+property|\bdisable\s+iff',t):
            k=m.group(0); line=t.count('\n',0,m.start())+1
            pre=t[max(0,m.start()-40):m.start()]
            if k in('class','interface','module','package','program'):
                if k=='class' and re.search(r'typedef\s+$',pre): continue
                if k=='interface' and re.search(r'virtual\s+$',pre): continue
                if k=='class' and re.search(r'interface\s+$',pre): st.pop()
                st.append(k)
            elif k.startswith('end'):
                if st: st.pop()
            elif k=='<=':
                # statement if text since last ; begin end else ) : is a plain lvalue at paren depth 0
                s=max(t.rfind(c,0,m.start()) for c in ';'); seg=t[s+1:m.start()]
                depth=seg.count('(')-seg.count(')')
                last=re.split(r'\b(?:begin|end|else|do|fork|forever|join|default|initial|always_ff|always)\b|\)\s|:\s',seg)[-1].strip()
                lv=re.fullmatch(r'(?:\{[^{}]*\}|[\w$.]+(?:\s*\[[^\]]*\])*(?:\.[\w$]+(?:\s*\[[^\]]*\])*)*)',last)
                scope='/'.join(st)
                incls = 'class' in st or f.endswith('.svh') or not st
                if incls: print('NBA?' if depth==0 and lv else 'cmp ',f'{f}:{line}',scope or '-',' '.join(t[max(s+1,m.start()-60):m.start()+30].split())[-95:])
                elif 'interface' in st: print('IFNB',f'{f}:{line}',last)
            elif '@' in k: print('IFF ',f'{f}:{line}',' '.join(k.split()),'/'.join(st))
