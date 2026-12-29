# rtl/mlkem

ss 5's ML-KEM-768 engine (design 1738): our own SystemVerilog, written from FIPS 203 (August 2024). No third-party RTL.

**Status: plan 5.B, the engine, KAT-green in UVM on RyuSim 2.4.3-88c1df4.** All 167 NIST ML-KEM-768 cases pass through `SsMlkemTop`, and the constant-time greps show only D1 and D2. It measures 175.2 MHz against a 5.0 ns constraint (Libero build 1018), so 200 MHz isn't met. Results and run ids: `ci/README.md`, "ss 5.B results". Plan 5.C put the engine behind ss 4's DMA: every NIST case passes through the rings in simulation, and the image (`fpga/mlkem-image`, build 1042) meets timing at 100 MHz (`ci/README.md`, "ss 5.C results"). Plan 5.D runs it on the kit.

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

**The fix:** `SsMlkemClrGate` ANDs both stream controls with `rst_e_n_q` itself. The path from that flop to the DMA is an ordinary register-to-register path, timed on every build. No cycle count changes, and both inputs are public. By logic alone the gate is redundant, so its attributes stop synthesis from removing it, and the netlist after place and route is checked for it (`fpga/mlkem-image/flow/clr_trace.py`).

**Every register cleared by a reset made in logic, and who samples it.** The design has three such resets:

| Reset | Falls when | What leaves its domain | Why it's safe |
|---|---|---|---|
| `rst_e_n_q` (`SsMlkemTop`) | a soft reset, for one cycle | `o_tvalid`, `o_tready` | gated, as above |
| | | `o_tdata_sec`, `o_tlast` | C2H uses them only with `tvalid` |
| | | nothing else | the engine's interrupt, status and wipe request don't exist outside it: the completion interrupt is the DMA's own, from the status write |
| `axi_rst_n` (`SsPcieTop`) | the device's initialisation-done drops or the PLL loses lock; never on a soft reset | the DMA's and `SsPcieIrq`'s outputs to PF_PCIE | the AXI clock itself is gone or not ready then, and PF_PCIE is told so (`AXI_CLK_STABLE`). The card is starting up again |
| `trst_n` (`SsPcieIrq`) | with `axi_rst_n` | `o_interrupt`, and `ack_q` into a two-flop synchroniser | the same; and `ack_q` crosses clocks through a synchroniser anyway |

**Inside the engine, a late clear can still reach whatever samples at the end of N+1 and isn't in reset.** That is two kinds of thing. `clr_trace.py` lists every one of them from the netlist (it follows all paths; SmartTime lists at most 2,000):

- **Memory write pins** (IBUF, OBUF, the seed file, the ten polynomial slots, and the queues in `SsMlkemFrame` and `SsMlkemHashIo`). One wrong word could be written, at a wrong address.
  - IBUF, OBUF, the seed file and the slots: after a reset the sequencer starts in its wipe state and zeroes every word of them before it reports idle, so no job can read it.
  - The two queues aren't wiped. Their counts and pointers do have the reset, and an entry is always written before it is read, so a stray word is never read either. What stays in them after a reset is real data: the last answer words sent (K among them) in `SsMlkemFrame`, the last words hashed (seeds, m) in `SsMlkemHashIo`. No path reads them before the next job overwrites them. Design 1738, "What WIPE does not clear", has this decision, and the same for the DMA's FIFOs.
- **Registers without a reset**: read data and addresses in `SsMlkemBuf`, `SsMlkemPolyFile` and `SsPolyBank2`; the pipelines of `SsModMul`, `SsNttBf`, `SsPolyBasemul`, `SsPolyElem`, `SsPolyCbd` and `SsPolyDelay`; the ROM outputs; `SsMlkemCodec`'s accumulator, `SsMlkemCmp`'s data and difference, `SsMlkemHashIo`'s write data; and the `last` bits of `SsMlkemFrame`'s queue. All of them carry data, a read address, or an entry of a queue that is empty. Every valid, enable, count and state is in a flop with the reset, and ignores its input in that cycle. (`o_state_sec`, the Keccak state, and `SsMlkemHashIo`'s `buf_q` are high on the report's late list, but they have the reset too.)

The four-state simulations support this: there those registers start as X, and the answers are right. They are support only, because an RTL `if` on X can hide a dependency. The netlist trace is the evidence.

**What shows it:**

- `mlkem-clr` runs the real frame, gate and C2H with the engine's reset deliberately late, and `neg-mlkem-clr-nogate` fails without the gate. An ordinary simulation has no delays and can't show the fault: `mlkem-sys-reset` only shows that a reset during an answer is right in logic.
- `mlkem-image-async` (build 1041) times the paths with SmartTime's "break at asynchronous pins" switched off, so a path may go in at a reset pin and out at Q.
- `clr_trace.py`, on that build's netlist, shows what those paths can reach.

**What the timing report shows** (build 1041, worst of the two slow corners, 10 ns):

| Path | Slack | Meaning |
|---|---|---|
| `rst_e_n_q` → gate, input B → DMA | +6.257 ns | the ordinary path that closes the gate. **This is the one that must be met** |
| `rst_e_n_q` → reset pin of `SsMlkemFrame`'s `st_q[1]` → Q → `o_tready` → gate, input A → H2C data buffer's `last` read register | **−0.178 ns** | late, and harmless: input B already holds the gate at 0 |
| the same kind of path, next worst into the DMA | +0.003 ns | |
| reset pins to flops inside the engine | −3.868 ns | the cases above. They also show that the option worked: without any path through a reset pin, the report would prove nothing |

**The edge that opens the gate again.** The late change is at input A at 13.865 ns. The next clock edge reaches the flops at about 16.9 ns and only then does input B rise, so A has been still for about 3 ns. Releasing a reset pin doesn't change Q, and the engine's outputs stay idle until a job arrives.

**`o_tdata_sec` and `o_tlast` leave the engine without a gate**, so it is *not* true that nothing cleared reaches the DMA except through `SsMlkemClrGate`. `o_tlast` even feeds the logic in front of `SsDmaC2h`'s control: the length queue's write enable and count, and `in_cnt_q`. What is true, and what `clr_trace.py` checks: **with both gate outputs at 0, only payload pins can still be reached**, 72 of them: the write data and bypass registers of C2H's input FIFO, which takes nothing in that cycle because no beat is offered. The script fails on a netlist whose gate ignores `rst_e_n_q`, on one where `o_tlast` isn't ANDed with `o_tvalid`, and on one where that same cell has a type the script doesn't know (all three tried by editing build 1041's netlist). The third is there because the script once evaluated any cell with a table, known or not, and passed it. A first version left three bits of the count `lq_n` open, because it didn't evaluate carry cells. By hand: `o_tlast` is ANDed there with `push_0_RNIUEQQA`, whose table (`20'h48800`) is `o_tready && o_tvalid` in Microchip's model of the cell. The script now evaluates that cell itself.

**The whole-card reset** (`axi_rst_n`) causes the report's worst paths: −9.177 ns, a path of 18.881 ns, at the worst corner (slow_lv_ht). They need two cycles and get them: `rst_sync` is two flops, so the reset stays low for at least two cycles (20 ns) even if the PLL's lock drops for one. That leaves 0.82 ns. The list stops at 1,000 paths, worst first. Its release is timed in the normal report: all 3,770 recovery checks are constrained and met, worst slack 4.125 ns.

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
- **uSRAM** (everything else above): reads are combinational. The new word has to come from the write clock, through the block, and on to the next register within one 10 ns cycle.

**Libero doesn't time that path.** `mlkem-image-async` asked for paths from the uSRAMs' write clocks (`usram_write`) and got none, only clock-tree paths. The reason is in Libero's own simulation model of the block (`RAM64x12_IP`): it has delays to the read data from the read address and the block enable, and none from the write clock. So the figure has to come from Microchip's datasheet, and is compared by hand with the time left after it.

Time left for write clock → read data, at the slower corner (build 1041, slow_lv_ht): 10 ns, less the routed logic after the read data and the clock skew. Two figures:

- **Listed paths:** worked out from the ten worst paths the report writes out per memory, good to about 0.1 ns *for those paths*. They don't cover every RAM block: all ten of `SsMlkemHashIo`'s go through the block with `f_last` and `f_bytes`, none through `f_data_sec`, and all ten of `lq_mem`'s go through one of its two blocks.
- **Floor:** holds for every path of the memory, listed or not. An unlisted path from the read pointer has at least the group's worst slack. It also spends at least 1.12 ns before the read data (each part is the smallest the report shows): 0.19 ns out of the pointer's flop, 0.129 ns in the buffer and fixed wire in front of every read address pin, and 0.80 ns through the block. None of that is spent after a write, so it is time left too. Routing before the address is counted as zero, and 0.3 ns is taken off for skew (the 76 write clocks arrive at 7.033 to 7.107 ns, the read pointers' clocks at 6.816 ns or later). So the floor is the worst slack + 1.12 − 0.3, rounded down.

| uSRAM | Reads a word one cycle after its write? | Time left, listed paths | Group's worst slack | Floor, every path | Datasheet figure | Verdict |
|---|---|---|---|---|---|---|
| `SsMlkemHashIo` `f_last`, `f_bytes`, `f_data_sec` | yes | 3.1 ns (`f_last`, `f_bytes` only) | 1.613 ns | **2.4 ns** | **pending** | open |
| `SsDmaC2h` `lq_mem` | yes | 4.5 ns (one block of two) | 3.053 ns | 3.8 ns | **pending** | open |
| `SsMlkemFrame` `f_data_sec` | yes | 8.4 ns (two paths only) | 6.601 ns | 7.4 ns | **pending** | open |
| C2H input FIFO, data and last | yes: `fresh_q`'s bypass covers only a read on the write's own edge | 9.5 ns | 6.027 ns | 6.8 ns | **pending** | open |
| H2C data buffer, `last` | yes, the same | 9.5 ns | 6.658 ns | 7.4 ns | **pending** | open |
| seed file | yes, but no answer uses it (`mlkem-ram-next`, run 31020) | 9.5 ns | 4.584 ns | 5.4 ns | **pending** | open |
| polynomial slots | the same | 9.5 ns | 5.519 ns | 6.3 ns | **pending** | open |

How to use the datasheet's figure:

- **Below 2.4 ns:** it is below every floor, so every row passes.
- **2.4 to 3.1 ns:** `SsMlkemHashIo`'s `f_data_sec` is open until its own paths are listed and its time left is known. The other rows are read against their floors.
- **Above 3.1 ns:** `f_last` and `f_bytes` fail. Stop: that needs a change to the design.

The delay from read *address* to read data (about 0.8 ns here) is a different thing and doesn't stand in for it.

**Constant time:** every controller's inputs are public (CT1); the only declassification points are D1 and D2 (`docs/coding-standard.md`); `ci/run mlkem-ct-greps` checks the greps.

**Changing the program or the job format:** edit `tools/mlkem_prog.py` or `ssMlkemPkg.sv`, run `python3 rtl/mlkem/tools/mlkem_prog.py`, commit all four files together, then `ci/run mlkem-prog`. Never edit a generated file: `mlkem-prog` fails when one differs from a fresh run.

**Polynomial slots** (plan 5.A decision 1): T = 0–2 (t̂), Y = 3–5 (ŷ, ŝ or û by op), ACC = 6, A = 7 (the matrix entry being used), E = 8 (CBD and decode scratch), P = 9 (transform partner; ss 3's NTT leaves its result in the other bank and clobbers its source).

**Why a program:** design 1738, "Why a sequencer stepping through a program". In short: it reads line by line against FIPS 203, it can be proven in C before RTL exists, and a sequencer with no data inputs can't branch on a secret.
