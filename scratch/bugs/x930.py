# every class with a field X (own or inherited) and a method that has a formal, local or loop key X_ and also uses X
import re,os
def strip(s): return re.compile(r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*.*?\*/',re.S).sub(lambda m:re.sub(r'[^\n]',' ',m.group()),s)
C={}
for d,_,fs in os.walk('/tmp/au/main/verif/third_party/uvm-core/src'):
    for f in fs:
        if not f.endswith(('.sv','.svh')): continue
        s=strip(open(os.path.join(d,f)).read())
        for m in re.finditer(r'^\s*(?:virtual\s+|interface\s+)*class\s+(?:automatic\s+|static\s+)?(\w+)([^;]*);(.*?)^\s*endclass',s,re.S|re.M):
            ex=re.search(r'\bextends\s+([\w]+)',m.group(2)); body=m.group(3)
            fl=re.sub(r'\b(function|task)\b.*?\bend\1\b',lambda k:'\n'*k.group().count('\n'),body,flags=re.S)
            fl=re.sub(r'\bextern\b[^;]*;','',fl)
            fields=set(re.findall(r'(\w+)\s*(?:\[[^\]]*\]\s*)*(?:=[^;]*)?;',fl))|set(re.findall(r'(\w+)\s*,',fl))
            meth=[(k.start(),k.group()) for k in re.finditer(r'\b(?:function|task)\b.*?\bend(?:function|task)\b',body,re.S)]
            C[m.group(1)]=[ex.group(1) if ex else None,fields,[x[1] for x in meth],f]
        for k in re.finditer(r'^\s*(?:function|task)\b[^;]*?\b(\w+)(?:\s*#\([^)]*\))?::\w+.*?\bend(?:function|task)\b',s,re.S|re.M):
            C.setdefault(k.group(1),[None,set(),[],f])[2].append(k.group())
def allf(c):
    o=set(); seen=set()
    while c in C and c not in seen: seen.add(c); o|=C[c][1]; c=C[c][0]
    return o
print(len(C),'classes')
for c,v in sorted(C.items()):
    F=allf(c)
    for m in v[2]:
        for x in set(re.findall(r'\b(\w+_)\b',m)):
            b=x[:-1]
            if b in F: print(v[3],c,'field',b,'with',x,'| field used in the method:',bool(re.search(r'\b'+b+r'\b',m)),'|',' '.join(m.split())[:110])
