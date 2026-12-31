# rtl/mlkem

ss 5's ML-KEM-768 engine (design 1738): our own SystemVerilog, written from FIPS 203 (August 2024). No third-party RTL.

**Status: plan 5.B, the engine, KAT-green in UVM on RyuSim 2.4.3-88c1df4.** All 167 NIST ML-KEM-768 cases pass through `SsMlkemTop`, and the constant-time greps show only D1 and D2. It measures 175.2 MHz against a 5.0 ns constraint (Libero build 1018), so 200 MHz isn't met. Results and run ids: `ci/README.md`, "ss 5.B results". Plan 5.C put the engine behind ss 4's DMA: every NIST case passes through the rings in simulation, and the image (`fpga/mlkem-image`, build 1050) meets timing at 100 MHz (`ci/README.md`, "ss 5.C results"). Plan 5.D proved it on the kit at 100 MHz: every NIST case (run 520), 100,000 random chains (run 526) and 8,000 soft resets (run 528), with the simulated cycle counts (`docs/hw/runs/hw-505-528.md`).

**Plan 7.B (design 1828) made it overlap.** Up to six units work at the same time inside one job, and while a job computes, the next one loads and the last one's answer leaves. All 167 NIST cases pass with jobs overlapping. It takes a new job every 5,877 cycles on average for an equal mix of keygen, encaps and decaps, needs 28,101 4LUT and reaches 183.9 MHz alone (build 1070). It hasn't run on the kit yet. The numbers are in `ci/README.md`, "ss 7.B results"; "How the overlap works" below explains it. Everything above this line is about the engine before the overlap.

| File | What it is |
|------|------------|
| `ssMlkemPkg.sv` | The job format, the buffer layout, the micro-op `uop_t` and the cycle model (pinned to this RTL by plan 5.B) |
| `ssMlkemProgPkg.sv` | **Generated.** The program ROM |
| `tools/mlkem_prog.py` | The program's one source, its checks (`--check`, `--selftest`) and the generated files |
| `tools/mlkem_sched.py` | The schedule: what each micro-op touches, the wait masks, their proof, and the cycle replay |
| `SsMlkemTop.sv` | The engine as ss 4's user logic: `SsDmaLoop`'s ports, `SsMlkemLoad`, `SsMlkemBanks`, `SsMlkemEngine`, `SsMlkemSend` and one `SsKeccakCore`; the soft reset |
| `SsMlkemClrGate.sv` | Holds the engine's `o_tvalid` and `o_tready` low while its reset is low (below) |
| `SsMlkemEngine.sv` | The six units and the memories. Each unit latches its micro-op at its start and has ports of its own |
| `SsMlkemSeq.sv` | The sequencer: no data inputs; FETCH, then ISSUE when the units in the wait mask are idle; the wipe; `job_cycles` and `sample_cycles` |
| `SsMlkemLoad.sv` | Request packets into the input banks (D1, framing errors) |
| `SsMlkemBanks.sv` | Two input and two output banks, each wiped by its own counter before it is used again |
| `SsMlkemSend.sv` | Answers from the output banks onto the stream |
| `SsMlkemWords.sv`, `SsMlkemBuf.sv`, `SsMlkemSeeds.sv` | The word side: which unit reads or writes IBUF, OBUF and the seed file |
| `SsMlkemPolyFile.sv` | Twelve `SsPolyBank2` slots, each owned by one unit at a time; read addresses and read data registered (units at `ENG_RD_LAT` = 4) |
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

- **Memory write pins** (the four banks, the seed file and the twelve polynomial slots), and the flops of the two queues in `SsMlkemSend` and `SsMlkemHashIo`. One wrong word could be written, at a wrong address.
  - The seed file and the slots: after a reset the sequencer starts in its wipe state and zeroes every word of them before it takes a job. The banks: each starts in its own wipe state and isn't loaded or computed into before every word is zero. So no job can read it.
  - The two queues aren't wiped, and their flops have no reset. Their counts and pointers do, and an entry is always written before it is read, so a stray word is never read either. What stays in them after a reset is real data: the last answer words sent (K among them) in `SsMlkemSend`, the last words hashed (seeds, m) in `SsMlkemHashIo`. No path reads them before the next job overwrites them. Design 1738, "What WIPE does not clear", has this decision, and the same for the DMA's FIFOs.
- **Registers without a reset**: read data and addresses in `SsMlkemBuf`, `SsMlkemPolyFile` and `SsPolyBank2`; the pipelines of `SsModMul`, `SsNttBf`, `SsPolyBasemul`, `SsPolyElem`, `SsPolyCbd` and `SsPolyDelay`; the ROM outputs; `SsMlkemCodec`'s accumulator, `SsMlkemCmp`'s data and difference, and `SsMlkemHashIo`'s write data. All of them carry data or a read address. Every valid, enable, count and state is in a flop with the reset, and ignores its input in that cycle. (`o_state_sec`, the Keccak state, and `SsMlkemHashIo`'s `buf_q` are high on the report's late list, but they have the reset too.)

The four-state simulations support this: there those registers start as X, and the answers are right. They are support only, because an RTL `if` on X can hide a dependency. The netlist trace is the evidence.

**What shows it:**

- `mlkem-clr` runs the real loader, sender, gate and C2H with the engine's reset deliberately late, and `neg-mlkem-clr-nogate` fails without the gate. An ordinary simulation has no delays and can't show the fault: `mlkem-sys-reset` only shows that a reset during an answer is right in logic.
- `mlkem-image-async` (build 1071) times the paths with SmartTime's "break at asynchronous pins" switched off, so a path may go in at a reset pin and out at Q.
- `clr_trace.py`, on that build's netlist, shows what those paths can reach.

**What the timing report shows** (the worse of the two slow corners, slow_lv_ht, 10 ns; build 1049 has the old engine, build 1071 the overlapped one):

| Path | Build 1049 | Build 1071 | Meaning |
|---|---|---|---|
| `rst_e_n_q` → gate → DMA | +5.326 ns | +6.224 ns | the ordinary path that closes the gate. **This is the one that must be met.** It is part of every image's normal setup check, so an image that meets timing meets it. Build 1073, the image that build 1071 describes, does |
| `rst_e_n_q` (in build 1071 its copy, below) → reset pin of the sender's `f_rd_q` → Q → `o_tlast` → write enable of `SsDmaC2h`'s length queue | +0.237 ns | **−0.063 ns** | the latest path into the DMA through a reset pin. In build 1071 it comes too late, and that is harmless: the gate holds that enable at 0 |
| reset pins to flops inside the engine | −2.761 ns | −3.146 ns | the cases above. They also show that the option worked: without any path through a reset pin, the report would prove nothing |

**In build 1071 the reset register is two flops.** Synthesis copied it: `rst_e_n_q` drives only the two gates, and `rst_e_n_q_rep` clears the engine. So the flop that closes the gate is no longer the one that clears the engine. The argument still holds, because the two have the same D, clock and reset: they fall on the same clock edge, and the gate's own path is timed from there. `clr_trace.py` checks that each gate is an AND with a net named `rst_e_n_q`, but not that the copies are fed alike; for this netlist we read that by hand. In the cluster image `clr_trace.py` checks it for each engine: its gate and its clear come from flops with the same D, clock and reset.

**Don't rely on the second row.** It changes with every placement: in build 1041, before the queues became flops, the latest such path (through `o_tready`) was 0.178 ns late. The gate is what makes it harmless, late or not, because its other input already holds the output at 0. When the reset is released, Q of a cleared flop doesn't change, so nothing moves behind the gate as it opens.

**`o_tdata_sec` and `o_tlast` leave the engine without a gate**, so it is *not* true that nothing cleared reaches the DMA except through `SsMlkemClrGate`. `o_tlast` even feeds the logic in front of `SsDmaC2h`'s control: the length queue's write enables and count, and `in_cnt_q`. What is true, and what `clr_trace.py` checks: **with both gate outputs at 0, only payload pins can still be reached**, 70 of them: the bypass registers and the LSRAMs' write data pins of C2H's input FIFO, which takes nothing in that cycle because no beat is offered. No write enable and no address is among them. The script fails on a netlist whose gate ignores `rst_e_n_q`, on one where a write enable of the length queue ignores `o_tvalid`, and on one where that same cell has a type the script doesn't know (all three tried by editing build 1049's netlist).

**The whole-card reset** (`axi_rst_n`) causes the report's worst paths: −7.717 ns in build 1049, a path of 17.429 ns, and −7.141 ns in build 1071, at the worst corner (slow_lv_ht). They need two cycles and get them: `rst_sync` is two flops, so the reset stays low for at least two cycles (20 ns) even if the PLL's lock drops for one. That leaves 2.28 ns. The list stops at 1,000 paths, worst first. Its release is timed in the normal report: all recovery checks are constrained and met: 3,774 in build 1049's report, worst slack 4.637 ns, and 4,334 in build 1073's, worst slack 4.455 ns.

## Reading a word just written

Synplify warns (FX107) that the inferred RAMs have no read-during-write check. Two cases have to be kept apart. (An earlier version of this table covered only the first; PR #84's reviewer pointed out the second.)

**1. A read on the same edge as the write.** Simulation returns the old word; Microchip says the block's output is unknown. So no result may depend on it:

| RAM | Why such a read is never used |
|---|---|
| `SsDmaFifo` data and last | a push into the slot being read comes through a bypass register (`fresh_q`) |
| an input bank | written only while it loads or wipes; the engine reads it only when it is full |
| an output bank, the seed file | a micro-op that reads and writes the same memory writes each word a fixed number of cycles after reading it, when the read address has moved on. Two micro-ops side by side never touch one region if either writes it (the wait masks). The answer is read only after RESPOND, when no unit writes the bank |
| `SsPolyBank2`'s two halves | the NTT reads one bank and writes the other, and each layer drains before the next. The other units write a different slot from the ones they read, and a slot has one owner at a time: `mlkem_prog.py` refuses a program that doesn't |
| the zeta and gamma ROMs' delay stages | no longer RAM: Synplify had made a shift register of them, whose addressing isn't ours to check, so they are kept as flops (`syn_srlstyle`) |

`mlkem-ram-collide` shows it for the engine's memories: it replaces them with copies that return the complement of the word (`verif/mlkem/ram/`) and runs 42 NIST cases. Such reads happen, and no answer changes. When they happen doesn't depend on secrets, so other cases add only different sampling and stalls.

The queues in `SsMlkemHashIo` and `SsMlkemSend` and `SsDmaC2h`'s length queue aren't in this table: they are flops (below), and a flop read as it is written gives the old value.

**2. A read one cycle after the write.** This is normal use of a queue: a word pushed into an empty one is its output in the next cycle. What it needs depends on how the memory is built:

- **Flops:** Libero times the path from the flop, like any other.
- **LSRAM:** reads are clocked, so the read starts at the next clock edge, a whole cycle after the write. Libero times it from that edge.
- **uSRAM:** reads are combinational. The new word has to come from the write clock, through the block, and on to the next register within one cycle.

**For the uSRAM there is no figure.** Libero has no delay from the write clock to the read data: `mlkem-image-async` asked for such paths and got none, and the block's simulation model has only delays from the read address and the block enable. Microchip's datasheet (DS00003831G, Table 5-33) gives the write port's frequency and a read access time, neither of which says when a word just written can be read. Libero's own documentation doesn't say either. A read-address figure doesn't stand in for it.

**So nothing depends on it.** Synthesis attributes choose how each memory is built. They change no logic and no cycle count:

| Memory | Built as | Cost | Why |
|---|---|---|---|
| `SsMlkemHashIo` queue: `f_data_sec`, `f_last`, `f_bytes` | flops | 544 per engine | small, and read combinationally in the RTL |
| `SsMlkemSend` queue: `f_data_sec`, `f_last` | flops | 520 per engine (8 of them were flops before) | the same |
| `SsDmaC2h` `lq_mem` | flops | 384, once | the same |
| `SsDmaFifo` data and last, in C2H and H2C | LSRAM | 6 blocks, once (2 of them were LSRAM before) | the RTL already reads through a clocked register. The one-bit `last` too: the loopback image uses the same module at 2,048 deep, where flops would cost 2,048 |
| seed file, polynomial slots | uSRAM, as before | 66 blocks per engine: 48 for the twelve slots, 18 for the three seed copies (52 before the overlap) | no answer uses such a read (below) |

With ss 7's eight engines the two queues cost 8,512 flops, 2.8% of the device. `clr_trace.py` fails if it finds a uSRAM anywhere but in the seed file and the slots; build 1049 has exactly those 52.

**The seed file and the slots** do see reads one cycle after a write, but not because an answer needs them: the read address just happens to point there. `mlkem-ram-next` returns the complement of the word for every such read, and all its 42 NIST cases still give the right answers (run 31020). When these reads happen doesn't depend on secrets, because the engine's schedule doesn't. The limit of this argument: it is a simulation of 42 cases, not a proof. Other cases differ in their public matrix sampling and stalls.

**Constant time:** every controller's inputs are public (CT1); the only declassification points are D1 and D2 (`docs/coding-standard.md`); `ci/run mlkem-ct-greps` checks the greps.

**Changing the program or the job format:** edit `tools/mlkem_prog.py` or `ssMlkemPkg.sv`, run `python3 rtl/mlkem/tools/mlkem_prog.py`, commit all the files it wrote together, then `ci/run mlkem-prog`. Never edit a generated file: `mlkem-prog` fails when one differs from a fresh run.

**Polynomial slots:** twelve, given out by `mlkem_sched.py`. A slot is free again when the last micro-op that reads it is done, and nothing is read before it is written.

**Why a program:** design 1738, "Why a sequencer stepping through a program". In short: it reads line by line against FIPS 203, it can be proven in C before RTL exists, and a sequencer with no data inputs can't branch on a secret.

## How the overlap works

**Inside a job.** The program is the same list of steps as before, in an order that keeps the units busy. Each micro-op carries a **wait mask**: the units that must be idle before it starts. The sequencer reads the list in order and starts each micro-op as soon as its mask allows, so an NTT, a base multiplication, a decode and a hash can run side by side. Three rules give the masks (`mlkem_sched.py`): a micro-op waits for its own unit; for every unit that still writes what it reads, or still reads or writes what it writes; and for a unit using the same memory port. The generator proves this on **order alone**: it follows which earlier micro-ops are certain to be done, never how long they take, so SAMPLE's varying time can't break it.

**Between jobs.** Two input banks and two output banks. While job A computes, B loads into the other input bank. At A's RESPOND the banks change hands: A's answer leaves from its output bank, A's input bank wipes, and B computes with the other pair. Only the slots and the seed file must be wiped in between (128 cycles).

**Constant time.** Job B's time depends on A's op and on A's public ρ (it can wait for A), never on a secret. The sequencer has no data inputs, and a wait mask is a constant in the ROM. `ss_mlkem_timeline.svh` predicts the exact cycle of every answer from public values only, and the lockstep bench compares every handshake of two engines whose secrets differ.

**One job's data never reaches another's answer.** A bank isn't loaded or computed into before every word is zero, and nor are the slots and seeds between jobs. `ss_mlkem_wipe_check` watches all five memories, and `ss_mlkem_role_check` watches that no slot and no port has two users.
