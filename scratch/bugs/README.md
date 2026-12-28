# Open RyuSim bugs against our code (scratch, never merged; ss 2W.B)

Written before the first run. bugs_probe prints, on the default options:
- 948: 00001110 proves the cpp route (right is 01110000; the other route is right).
- 900: 0000 (right xxxx) before the first clock; the same question asked of our own unreset SsModMul
  and SsPolyDelay. With --all-four-state (RyuSim's IEEE reference build) all must be x.
- 946: 10 posedges and 10 negedges of vif.clk, with the neighbouring interface members toggling.

a4s.py reruns our own benches with --all-four-state. #900 hides an x behind a 0, so if any of our RTL or
benches used a register before writing it, the default run would pass and this one would go red. All must stay green.

bugs_uvmshapes asks #930 and #985 of the shapes uvm-core uses. By the standard: p=7 n=3, sum=16, s2b=61626364. Its first two lines are the
issues' own cases, which should show the bugs (05 and 0000).
