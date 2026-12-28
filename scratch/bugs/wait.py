import re,sys,hashlib,statistics as S,json
for n,p,hi in (('wait-pcie-irq',100,60),('wait-dma-plain-reset',10,400),('wait-dma-regs',10,3)):
    try: b=open(n+'/log.txt','rb').read()
    except OSError: print(n,'no log'); continue
    t=b.decode(errors='replace'); w=[int(x)/p for x in re.findall(r'WAIT \w+ (\d+)',t)]
    print(n,json.load(open(n+'/submit.json'))['item']['id'],hashlib.sha256(b).hexdigest(),re.findall(r'TB_RESULT.*',t)[-1:], re.findall(r'random: \d+ pulses.*',t)[:3])
    if w: print('  n',len(w),'mean %.2f'%S.mean(w),'median',S.median(w),'max',max(w),'intended mean',hi/2,'max',hi,'above half',sum(x>hi/2 for x in w), {k:w.count(k) for k in range(4)} if hi==3 else '')
