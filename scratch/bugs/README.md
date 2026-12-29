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

## Results (2.4.2-9b1369c; rtl/, verif/ and ci/ as at ss-5b 3ff202a)

| Sim | Bench | Options | Result | Log sha256 |
|---|---|---|---|---|
| 28572 | bugs-probe | default | checks=2 errors=0 | 95ac8e8eb22197ec68910fb2a308e288d23f3d1b32ec5fe3b65ef02175fb5daf |
| 28577 | poly-ntt-roundtrip | --all-four-state | checks=1402 errors=0 | 8ba8277a3aeeac50f82e57c49f8abb5f87cced05849868b7c6405634f629b154 |
| 28578 | bugs-probe | --all-four-state | checks=2 errors=0 | 1ced692c8c3744107eaa8d556adc105cc03181f35b0267b518430873638c84f8 |
| 28579 | r965-port | --all-four-state | checks=42 errors=0 | d60d57aefeffe9fbf132c37cd3899d860216d7377799bc7bd5529a609b11618a |
| 28580 | bugs-uvmshapes | default | checks=3 errors=2 | 50a623c4334096e49b007595f3cf299ce864ba2d147a8b8b1f1e15d093ff630f |
| 28589 | poly-basemul | --all-four-state | checks=1218 errors=0 | 0f6552708266e70e9ea7fb7289cbdd134a5d973f806f10b725b5461c6bd22eb0 |
| 28592 | poly-cbd-rand | --all-four-state | checks=1502 errors=0 | e6be49942c3187b47f5283fb7c9aebeb1f1779028f21c280a8dd19d543883209 |
| 28596 | poly-sample-ntt-seed | --all-four-state | checks=1802 errors=0 | 3b8092ede3662d875c068f75869d71d29323fe8f89aba4ec321e670f0bd4b101 |
| 28597 | poly-elem-add | --all-four-state | checks=422 errors=0 | f79972b5eac34e9b1f3042f60b059f62950a53eb33d84d7c3f90440a87b0b1e3 |
| 28599 | poly-compress | --all-four-state | checks=170 errors=0 | b015d876d30bbef441b756fc765d0675146d4d505d49344fafce82c58d0912f9 |
| 28600 | bugs-shapes2 | default | checks=2 errors=1 | 545ec62005cad3858edbf52a51e696001b880c9ef01395746f11c7f80dd87435 |
| 28603 | poly-bank2 | --all-four-state | checks=65 errors=0 | 0494c83cc09959167b495c2cbddbf6517456325829b89a221bb3c2f6b67f155e |
| 28605 | keccak-rand | --all-four-state | checks=733 errors=0 | 7b06a2db6170e46ce8beb1cb6c551ef18107612afbcce05a8054ae9beaba4bbb |
| 28606 | dma-plain-smoke | --all-four-state | checks=4138 errors=0 | fdead65aa14ab16785f904be5348120f0682e6d6f0cd8c7c63fa1ce36b53e8c7 |
| 28609 | dma-plain-errors | --all-four-state | checks=6550 errors=0 | fc4fdabf1d3958cdf56fcd6d2cb64d063ae883462b35c364613fe8d0860a3d93 |
| 28611 | bugs-shapes3 | default | checks=2 errors=2 | 916bba75de2fa976b969b1555d5e9713a31e052c93433be6340f159a5eebb158 |
| 28615 | dma-plain-reset | --all-four-state | checks=38297 errors=0 | 377766267dbea95f9ba3af0eac740a90fdb1820b9fbb9489581da622dafdb2e0 |
| 28616 | mlkem-codec-encode | --all-four-state | checks=963 errors=0 | 9763a255ae88a27427e4594bcd23df65d068c9bd173f4a50e0eed9eba160c107 |
| 28617 | mlkem-codec-decode | --all-four-state | checks=963 errors=0 | 15b35b77e7872304fb9f9f81fadd9b02e0cc43b9960a6bd341fb77b336fd0423 |
| 28619 | bugs-shapes4 | default | checks=1 errors=0 | ce0b20d76e020774d2149888206cb506243e21844fb38055f2d6d98ca0d951fa |
| 28622 | mlkem-cmp | --all-four-state | checks=1786 errors=0 | 83705714c2cefbb1814c5a9571d130b592f4ad1176b7f1effddd83a37922529d |
| 28624 | bringup-echo | --all-four-state | checks=492 errors=0 | 649db7fd13ee98097680739b927093c27537452abbe186d7c2e68bd668c5a895 |
| 28625 | pcie-irq | --all-four-state | checks=93 errors=0 | 743c842e939e955dda9551adec7dd8ed114b01c444c956b95fe99e5c056d33ae |
| 28626 | pcie-status | --all-four-state | checks=10423 errors=0 | 94b13023cf34f16a25568617ddd8daae34e797a32f35cc6f8ad86bda901be239 |
| 28627 | apb-probe | --all-four-state | checks=89 errors=0 | f672b23c938b0955be7b750f620f77e4745ddfac9e7763e97053031b7488ae92 |

- 28572 prints 00001110 for #948: the cpp route. The --rtl-kernel option is not in the v2.4.2 or v2.4.3 source.
- 28580, 28600, 28611, 28619 are probes that show RyuSim bugs, so their errors are expected findings, not ours:
  - #930 also hits class fields: `class c; node p; function new(node p_); p = p_; endfunction endclass` leaves p null.
  - not in the tracker: a value written to a `logic` or `bit` vector inside a function by `$swrite(r, "%0s", s)` displays right, but converts to 0 in a 2-state use: `bit [31:0] b = f("abcd")` gives 0, and `f("abcd") === 32'h61626364` gives 0. None of our code does this; uvm-core's uvm_string_to_bits does, and only its transaction recorder calls it.

## UVM with --all-four-state (written before the runs)

Of the RTL and fpga modules, the plain benches miss the ML-KEM engine (SsMlkemEngine, Frame, HashIo, PolyFile, Seeds, Seq, Top, Words; ss-5b
only) and the board and synthesis tops, which no simulation instantiates. Only the engine's UVM benches reach those eight with valid jobs. They
don't build on 2.4.2 (RyuSimAlt #921), so mlkem-smoke is expected to fail to build here too. uvm-smoke is the control: it shows whether uvm-core
itself runs in this mode, and must pass.

- 28656 uvm-smoke --all-four-state: checks=64 errors=0 (log ad62b87c20c76349ea7dab8037e2f73ab414bfae15ba07f6566db8bd902a52e5). uvm-core runs in this mode.
- 28655 mlkem-smoke --all-four-state: doesn't build, RyuSimAlt #921 and #920 as on the default options. Once 2.4.3 is pinned: rerun it, plus a UVM KAT job
  each for keygen, encaps and decaps, with --all-four-state on ss-5b's code, beside the gate.
- Filed: RyuSimAlt #1013 ($swrite; sims 28649, 28662) and a comment on #930 (class fields; sim 28650).

## #1013 and #1014 (2026-12-28; RyuSim 2.4.2-9b1369c)

Predicted: `fold_probe.sv` prints ok for every shape (#1013), and the random waits come out short (#1014). Both held.

| Run | What | Result | Log sha256 |
|---|---|---|---|
| 28772 | `fold_probe`: our call shapes and repeat counts | all ok; `repeat ($urandom_range(3, 0))` averages 1.21 (1.5 intended), `(60, 0)` averages 8.41 (30 intended), longest 28 of 4000 | `0797abc5f8653c46ae67b5f25e668d92daf69c7d92271f6ec82388ba9a2a55b2` |
| 28774 | `pcie-irq` with the wait printed (`wait/`) | 93 checks, 0 errors. 1800 waits: mean 8.35 cycles, longest 28; 0 to 60 (mean 30) intended | `b1cb1976daa79eb5e644bcda0093ae5f5636a0da189542c545cbb93871f29fab` |
| 28773 | `dma-plain-reset` with the wait printed | 38297 checks, 0 errors. 60 waits: mean 24.9, longest 60; 0 to 400 (mean 200) intended | `fcdb1083d974007c7b5bcf597b74a15b4592dea2f92ab4c06c69bbca6fda6fa3` |
| 28779 | `dma-regs` with the wait printed | 290 checks, 0 errors. 114 waits: mean 1.23 (1.5 intended); 0, 1, 2, 3 cycles came 26, 43, 38, 7 times | `231a6a386302d3a8f34886cba0135185e8fd18245b92620ab1386ff50b0311e5` |

The check counts equal the cited runs', so the instrumented benches took the same path.

## #900 on 2.4.3 with --all-four-state: the engine modules (2026-12-28)

ss-5b aaebaf6's RTL (this branch differs by one comment). A quarter of each operation's NIST cases.

| Op | Sim | Result | Log sha256 |
|---|---|---|---|
| keygen | 28919 | pass, checks=95 errors=0 | `259158a6649b71f1b9d25195ae9b2839dd4b1bce4f1ea201480a8d61144b6d75` |
| encaps | 28920 | red, checks=173 errors=91: c2 wrong in all 13 jobs | `c1e78c01e1a90031f36d8daecccd184678103b8b4b2750d92824f20fb554e2fc` |
| decaps | 28932 | red, checks=134 errors=28: K wrong in 4 of 13 jobs | `d8bcc28980214ad30747fcd5013eb9403af006458e8617be4413b96ffa17bc27` |
| mlkem-smoke | 28918 | cancelled: the cause was known | |

The cause is our RTL, not RyuSim (ss-5, from 28866's waveform): SsMlkemEngine ORs the NTT's leftover write address and data into a slot a decode is writing. #900 stays open for the 8 engine modules until ss-5's fix is in and encaps and decaps are green here.

Rerun on ss-5's fixed engine (rtl/ and verif/ exactly 40ba6df), --all-four-state, 2.4.3-88c1df4: encaps sim 30149, checks=173 errors=0, `71e90036eea24b68b26b673c6aba61cbc93a19b2e869d2aa01ce0e22bd4cd5a0`. Decaps sim 30160, checks=134 errors=0, `55f7479a3a4e64c4a0a9665dfccff51690673a403d2faf670aa2951cdd82ee08`. Keygen sim 30163, checks=95 errors=0, `83a1f2ab5002bcf56f77f2d8a2c7276b105546f48b494280a1be4b54a781f007`.

So #900 is closed for the 8 engine modules, on a quarter of each operation's NIST cases.
