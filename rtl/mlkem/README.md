# rtl/mlkem

ss 5's ML-KEM-768 engine (design 1738): our own SystemVerilog, written from FIPS 203 (August 2024). No third-party RTL.

**Status: plan 5.B, the engine, KAT-green in UVM on RyuSim 2.4.3-88c1df4.** All 167 NIST ML-KEM-768 cases pass through `SsMlkemTop`, and the constant-time greps show only D1 and D2. It measures 175.2 MHz against a 5.0 ns constraint (Libero build 1018), so 200 MHz isn't met. Results and run ids: `ci/README.md`, "ss 5.B results". Plan 5.C put the engine behind ss 4's DMA: every NIST case passes through the rings in simulation, and the image (`fpga/mlkem-image`, build 1035) meets timing at 100 MHz (`ci/README.md`, "ss 5.C results"). Plan 5.D runs it on the kit.

**The role contract:** `SsMlkemPolyFile` ORs every role that selects a slot, so a role the running micro-op doesn't use must drive zero on its address and data, not only on its write enable. Breaking this once corrupted ciphertexts (`ci/README.md`, "The role fault"). When you add a unit or a micro-op, mask its role ports by the micro-op's kind; `ss_mlkem_role_check` fails every engine bench otherwise.

| File | What it is |
|------|------------|
| `ssMlkemPkg.sv` | The job format, the buffer layout, the micro-op `uop_t` and the cycle model (pinned to this RTL by plan 5.B) |
| `ssMlkemProgPkg.sv` | **Generated.** The program ROM |
| `tools/mlkem_prog.py` | The program's one source, its checks (`--check`, `--selftest`) and the three generated files |
| `SsMlkemTop.sv` | The engine as ss 4's user logic: `SsDmaLoop`'s ports, one `SsMlkemEngine` and its `SsKeccakCore`; the soft reset |
| `SsMlkemClrGate.sv` | Holds the engine's `o_tvalid` and `o_tready` low while its reset is low (below) |
| `SsMlkemEngine.sv` | The units and memories, wired by role: the running micro-op's unit drives each role, every other unit is masked off |
| `SsMlkemSeq.sv` | The sequencer: no data inputs; FETCH, START, WAIT per micro-op; the wipe; `job_cycles` and `sample_cycles` |
| `SsMlkemFrame.sv` | Job framing in (D1, errors) and the response stream out |
| `SsMlkemWords.sv`, `SsMlkemBuf.sv`, `SsMlkemSeeds.sv` | IBUF, OBUF and the seed file, roles A, B, D and the frame's ports |
| `SsMlkemPolyFile.sv` | Ten `SsPolyBank2` slots behind roles F, G, D; read addresses and read data registered (units at `ENG_RD_LAT` = 4) |
| `SsMlkemHashIo.sv` | The Keccak client: HASH, CBD, SAMPLE (D2) |
| `SsMlkemCodec.sv`, `SsMlkemCodecCtrl.sv` | ByteEncode_d and ByteDecode_d, d = 1, 4, 10, 12, with the 7.2 modulus flag |
| `SsMlkemCmp.sv` | CMP, SELECT, MASK, COPY and the ek, dk and reject flags |

## The soft reset and the DMA

**The fault this prevents** (PR #84 review, finding 1). The DMA's soft reset, `o_clr`, is high in one cycle, N. At the end of N the DMA clears synchronously, and `rst_e_n_q` falls, which clears the engine through its flops' asynchronous reset pins. `rst_e_n_q` is low for **exactly one cycle**, N+1. In that cycle the DMA is already running again and samples `o_tvalid`. The engine's `o_tvalid` is `f_cnt_q != 0`, so it fell only through a path that goes in at the counter's reset pin and out at its output. Libero's timing reports end paths at reset pins, so nothing checked that this one arrives in time. If it were late, the DMA would take a beat of the dropped answer. That beat becomes the first word of the next answer. Worse, two DMA flops could disagree about it, and `SsDmaC2h` could wait for ever for data that isn't there. A soft reset waits for C2H to go quiet, so it would never finish either, and only programming the card again would help.

**The fix:** `SsMlkemClrGate` ANDs both stream controls with `rst_e_n_q` itself. The path from that flop to the DMA is an ordinary register-to-register path, timed on every build. No cycle count changes, and both inputs are public. By logic alone the gate is redundant, so its attributes stop synthesis from removing it, and the netlist after place and route is checked for it.

**Every register cleared by a reset made in logic, and who samples it.** The design has three such resets:

| Reset | Falls when | What leaves its domain | Why it's safe |
|---|---|---|---|
| `rst_e_n_q` (`SsMlkemTop`) | a soft reset, for one cycle | `o_tvalid`, `o_tready` | gated, as above |
| | | `o_tdata_sec`, `o_tlast` | C2H uses them only with `tvalid` |
| | | nothing else | the engine's interrupt, status and wipe request don't exist outside it: the completion interrupt is the DMA's own, from the status write |
| `axi_rst_n` (`SsPcieTop`) | the device's initialisation-done drops or the PLL loses lock; never on a soft reset | the DMA's and `SsPcieIrq`'s outputs to PF_PCIE | the AXI clock itself is gone or not ready then, and PF_PCIE is told so (`AXI_CLK_STABLE`). The card is starting up again |
| `trst_n` (`SsPcieIrq`) | with `axi_rst_n` | `o_interrupt`, and `ack_q` into a two-flop synchroniser | the same; and `ack_q` crosses clocks through a synchroniser anyway |

**Inside the engine, a late clear can still reach whatever samples at the end of N+1 and isn't in reset.** That is two kinds of thing:

- **Memory write enables** (IBUF, OBUF, the seed file, the ten polynomial slots, the two small FIFOs). One wrong word could be written. After a reset the sequencer starts in its wipe state and zeroes every word of IBUF, OBUF, the seed file and the slots before it reports idle, so no job can read it. The two FIFOs aren't wiped, but their counts reset to 0 and a word is always written before it is read.
- **Registers without a reset**: read data and addresses in `SsMlkemBuf`, `SsMlkemPolyFile` and `SsPolyBank2`; the pipelines of `SsModMul`, `SsNttBf`, `SsPolyBasemul`, `SsPolyElem`, `SsPolyCbd` and `SsPolyDelay`; the ROM outputs; `SsMlkemCodec`'s accumulator, `SsMlkemCmp`'s data, `SsMlkemHashIo`'s write data. All of them carry data. Every valid, enable, count and state is in a flop with the reset, so whatever these hold is not used until a new job has overwritten it.

**What shows it:** `mlkem-clr` runs the real frame, gate and C2H with the engine's reset deliberately late, and `neg-mlkem-clr-nogate` fails without the gate. An ordinary simulation has no delays and can't show the fault: `mlkem-sys-reset` only shows that a reset during an answer is right in logic. The delay itself is a timing question, answered by `mlkem-image-async`'s report.

**What the timing report will show.** With SmartTime's "break at asynchronous pins" switched off, the old path (in at `f_cnt_q`'s reset pin, out at its output, on into the DMA) is still listed, and may be listed as late. With the gate that is harmless: in the only cycle where it matters, `rst_e_n_q` itself holds the gate closed, whatever `f_cnt_q` does. The proof is the ordinary path `rst_e_n_q` → gate → DMA being met. The report also lists paths in at a reset pin and out at Q inside the engine, as a control: without any, the option did nothing and the report proves nothing.

## Reading a word just written

Synplify warns (FX107) that the inferred RAMs have no read-during-write check. Two cases have to be kept apart. (An earlier version of this table covered only the first; PR #84's reviewer pointed out the second.)

**1. A read on the same edge as the write.** Simulation returns the old word; Microchip says the block's output is unknown. So no result may depend on it:

| RAM | Why such a read is never used |
|---|---|
| `SsDmaFifo` data and last (four: 128 and 64 deep) | a push into the slot being read comes through a bypass register (`fresh_q`) |
| `SsDmaC2h` `lq_mem`; `SsMlkemFrame` `f_data_sec`; `SsMlkemHashIo` `f_data_sec`, and `f_last` with `f_bytes` (one uSRAM) | the two addresses are equal only when the queue is empty (its output isn't used in that cycle) or full (no push) |
| IBUF | written only while a job arrives or in the wipe; no unit runs then |
| OBUF, seed file | a micro-op that reads and writes the same memory writes each word a fixed number of cycles after reading it, when the read address has moved on; the response is sent while no unit runs |
| `SsPolyBank2`'s two halves | the NTT reads one bank and writes the other, and each layer drains before the next. The other units write a different slot from the ones they read: `mlkem_prog.py` refuses a program that doesn't |
| the zeta and gamma ROMs' delay stages | no longer RAM: Synplify had made a shift register of them, whose addressing isn't ours to check, so they are kept as flops (`syn_srlstyle`) |

`mlkem-ram-collide` shows it for the engine's memories: it replaces them with copies that return the complement of the word (`verif/mlkem/ram/`) and runs 42 NIST cases. Such reads happen, and no answer changes. When they happen doesn't depend on secrets, so other cases add only different sampling and stalls.

**2. A read one cycle after the write.** This is normal use of a RAM. The FIFOs rely on it: a word pushed into an empty queue is its output in the next cycle. Two kinds of block behave differently:

- **LSRAM** (IBUF, OBUF, `SsDmaH2c`'s data buffer): reads are clocked, so the read starts a whole cycle after the write.
- **uSRAM** (everything else above): reads are combinational. The new word has to come from the write clock, through the block, and on to the next register within one 10 ns cycle. `mlkem-image-async` asks SmartTime for those paths (`usram_write`), and lists the routed logic after each block's read data. `ci/README.md`, "ss 5.C results" has what it found.

Which uSRAMs use it: the three small queues and `SsDmaFifo`'s, always. For the seed file and the polynomial slots, `mlkem-ram-next` corrupts every such read and counts them; its result is in the same place.

**Constant time:** every controller's inputs are public (CT1); the only declassification points are D1 and D2 (`docs/coding-standard.md`); `ci/run mlkem-ct-greps` checks the greps.

**Changing the program or the job format:** edit `tools/mlkem_prog.py` or `ssMlkemPkg.sv`, run `python3 rtl/mlkem/tools/mlkem_prog.py`, commit all four files together, then `ci/run mlkem-prog`. Never edit a generated file: `mlkem-prog` fails when one differs from a fresh run.

**Polynomial slots** (plan 5.A decision 1): T = 0–2 (t̂), Y = 3–5 (ŷ, ŝ or û by op), ACC = 6, A = 7 (the matrix entry being used), E = 8 (CBD and decode scratch), P = 9 (transform partner; ss 3's NTT leaves its result in the other bank and clobbers its source).

**Why a program:** design 1738, "Why a sequencer stepping through a program". In short: it reads line by line against FIPS 203, it can be proven in C before RTL exists, and a sequencer with no data inputs can't branch on a secret.
