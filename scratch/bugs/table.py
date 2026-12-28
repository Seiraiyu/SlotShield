import json
B={b['number']:b['title'] for b in json.load(open('/tmp/ry/bugs.json'))}
T={}
def g(v,why,*n):
    for x in n:
        assert x not in T,x; T[x]=(v,why)
D='dropped'; N='not exposed'
g(D,'--threads only; no run passes it',1012,1010,1008,1007,1000,999,984,981,941)
g(D,'llvm kernel only; not in v2.4.2 or v2.4.3',992)
g(D,'--2state only; no run passes it',960)
g(D,'IEEE 1735 protected text; we have none',1011,1002,879)
g(D,'compile-time or crash, so loud',1003,989,983,969,957,943,942,938,936,925,915,913,912,877,870,806,773)
g(D,'speed, memory or cache size, no wrong value',972,940,916,831)
g(D,'a diagnostic only, the value is right',922,1005)
g(D,"RyuSim's own tests and scripts",902,876,872,871)
g(D,'needs a VPI or cocotb client that registers callbacks or drives signals; we have none',1006,995,994,990,988,980,958,955,954,945)
g(D,'toggle coverage; not used',977)
g(D,'trace file on a full disk; no verdict reads a trace',987)
g('backdoor probe only','uvm_hdl_* is used only by ss_backdoor_probe_test; it deposits at time 100, a falling clock edge; the DUT uses rising edges. 22970 stands',973)
g('backdoor probe only','the probe deposits on o_data; o_data is a flop and the bench reads it; the bug needs a combinational variable nobody reads. 22970 stands',975)
g('backdoor probe only','string reads by VPI; the probe reads no string. 22970 stands',974)
g(N,'no force, release, assign/deassign statement anywhere',1004,968,947,904)
g(N,'no tran, inout, supply, pull or undriven-net reader',1009)
g(N,'only two always @(list) blocks, both on wipe-check variables that change; no always @*',997,993,905)
g(N,'8 assigns call a function; all 8 functions are pure',1001)
g(N,'no combinational-cycle warning in the logs read',996)
g(N,'no wait condition calls a function',991)
g(N,'no nonblocking write in an initial block',986)
g(N,'every non-void function of ours assigns its result. uvm-core: only DPI wrappers, strings and class handles',985)
g(N,'no edge list has a term without an edge keyword',982)
g(N,'no always_comb writes one part of a variable and reads another part',979)
g(N,'no always_comb has a side effect, so an extra run changes nothing',978)
g(N,'6 indexed member writes, all in range, on class objects, or unused (first audit)',967)
g(N,'no wait on a design or checker register; wipe-check shape measured with 1 and 2 instances (28181, 28182, 28209)',965)
g(N,'no wait on a pulse of a child output; every wait is on a clock, a reset or the wipe-check nets',964,935)
g(N,'no bench waits on a derived clock',953)
g(N,'no nonblocking bench write to a design variable, no #0',951)
g(N,'every @(edge X) in a process is on a 1-bit clock',950)
g(N,'no edge event on one bit of a vector',949)
g(N,'no ascending packed range in our code',948)
g(N,'every always edge term is a plain 1-bit name; vif.clk edges are all inside processes, which #946 says are right; measured 10 of 10 (28572)',946)
g(N,'no clock or reset is written by a blocking write in a clocked block; benches use always #5 clk = ~clk or an initial loop',939)
g(N,'no >>>',937)
g(N,'14 repeat counts are not literals; all are positive parameters or unsigned',934)
g(N,'no z in our code',933)
g(N,'no sized cast of a signed variable in an index; i-1 and k-1 start at 1; -1 "not found" values are tested before use',932)
g(N,'no bare multi-bit operand of || or &&',931)
g(N,'no identifier of ours ends in _. Class fields are affected too (28600), which the issue does not say. In uvm-core only process_container_c has the shape, and it is compiled only for Xcelium/INCA',930)
g(N,'no ref port',903)
g('open for the 8 engine modules until 2.4.3','the 0 appears for registers fed only by constants (28572); our unreset pipelines read x there. RTL whose registers might be read unwritten: our plain benches stay green with --all-four-state, where every such register is x. Not covered with valid jobs: SsMlkemTop, Engine, Seq, Frame, HashIo, PolyFile, Seeds, Words (ss-5b); their UVM benches do not build on 2.4.2 (28655: #921, #920)',900)
g('cannot be audited','its cause is unknown: VeeR EL2 Dhrystone takes more cycles with x-init than two-state; no code shape to look for',919)
g(N,'no enum next() or prev()',893)
g(N,'no nested module',878)
miss=set(B)-set(T); extra=set(T)-set(B); print('missing',sorted(miss),'extra',sorted(extra))
json.dump({k:v for k,v in T.items()},open('/tmp/auscan/table.json','w'))
import collections; print(collections.Counter(v[0] for v in T.values()),len(T))

o=['# Every open `bug` on Seiraiyu/RyuSimAlt against our code (ss 2W.B; scratch, never merged)','',
'Read 2026-12-28 at main 19772d8, ss-5b 3ff202a, ss-5c 0fe072c and the vendored uvm-core 2020.3.1. RyuSim 2.4.2-9b1369c.','']
C=collections.Counter(v[0] for v in T.values()); o+=[f'{len(T)} issues: '+', '.join(f'{n} {k}' for k,n in C.most_common())+'.','','| Issue | Verdict | Why |','|---|---|---|']
R=['cannot be audited','open for the 8 engine modules until 2.4.3','backdoor probe only','not exposed','dropped']
for k,v in sorted(T.items(),key=lambda x:(R.index(x[1][0]),-x[0])): o.append(f'| #{k} {B[k].replace("|",chr(92)+"|")[:110]} | {v[0]} | {v[1].replace("||",chr(92)+"|"+chr(92)+"|")} |')
o+=['','Three open issues without the bug label describe orders the standard leaves open: #966 (no process waits on a design register), #970 (no `iff`), #971 (no clocked block reads a value another module writes with a blocking assignment on the same edge). Not exposed.','']
open('/tmp/s965/scratch/bugs/TABLE.md','w').write(chr(10).join(o))
