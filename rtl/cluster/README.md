# rtl/cluster

Eight ML-KEM-768 engines behind one DMA (ss 7.D; design 1828, "Dispatcher"). To `SsDmaTop` the cluster looks like one engine: requests in, answers out. The card gives **exactly one answer for every request it takes, whatever an engine does.**

| File | What it does |
|---|---|
| `SsCluster.sv` | Reads and checks each request once (`SsMlkemLoad`, declassification point D1), chooses the engine, sends the words to all of them, and collects whole answers, round robin |
| `SsClusterEng.sv` | One engine with its banks, its sender and its guard |
| `SsClusterReg.sv` | One register stage of a stream, for the long wires between the engines and the DMA |

```
H2C ─► SsMlkemLoad ─► 2 registers ─► to all eight, one keeps it
                                          │
   SsClusterEng (each)                    ▼
   ┌────────────── soft reset only ───────────────┐
   │ input banks ─► [ engine + Keccak ] ─► output banks ─► sender ─► register ─► round robin ─► C2H
   │      guard: deadline, reset, faults   │
   └───────────────────────────────────────┘
              [ ] also reset on its own, by the guard or the host
```

## How a request finds its engine

- An engine with nothing waiting or computing goes first, otherwise one with a free input bank, round robin in both cases. If no bank is free the stream waits, and the queue stays in the ring in host memory.
- The choice is made **before** the header is taken, from registered bank states. After each request it waits six cycles, until the chosen bank is known to be taken.
- The words go to all engines at once through two register stages, and only the chosen one writes them. So no ready signal crosses the chip. In 7.A's probe a ready like that was the worst path.
- **Answers leave out of order.** The host matches them by tag. An engine's whole answer is ready in a bank before it asks for the way out, so no answer is ever cut short.

## When an engine fails

| What happens | What the guard does |
|---|---|
| A job computes for 32,768 cycles (328 µs at 100 MHz; a decaps takes 7,731) | Resets that engine for one cycle and counts a fault |
| The host writes the engine's bit in ENG_RESET | The same reset, not counted, and the engine is on again if it was off |
| Either | Every job in its input banks, and one still loading, is answered with `ST_ENGINE_FAULT` (0x83): two words, made from the banks' own op and tag, without the engine. The engine wipes its slots and seeds before its next job. The other engines notice nothing |
| Three deadlines in a row, with no job finished between them | The engine stays off until a soft reset or ENG_RESET |
| No engine is on | Every job gets `ST_ENGINE_FAULT` at once. The card doesn't hang |

`libslotshield` sends a job with this status once more, by itself (`sw/lib`).

**If all engines switch themselves off, the card doesn't come back by itself.** Every job is answered with `ST_ENGINE_FAULT` at once, so nothing times out, and the driver, which resets the card only for a timeout or a ring error, sees nothing wrong. Programs get `EIO` for every operation. Reloading the driver brings the engines back (its soft reset clears "off", and it writes ENG_EN), and so do `slotshield-tool engine-reset` and `reset` with a debug build of the driver. Three deadlines in a row on eight engines means a broken image or a broken card, so a loud failure is right, but whoever sees `EIO` on everything should read ENG_STATUS first (`slotshield-tool engines`).

**Two resets.** The banks, the sender and the guard are on `rst_b_n_q`, which only a soft reset pulls low. The engine and its Keccak core are on `rst_e_n_q`, which the guard also uses. `SsMlkemClrGate` sits on the two signals that leave the engine and could change something in the banks: "answer done" and the write enable. For why a gate is needed at all, see `rtl/mlkem/README.md`, "The soft reset and the DMA".

**What a late clear can still reach** is the read address of that engine's two input RAMs, the addresses and data of its two output RAMs, and the data of the answer's word 1, which is taken only with "answer done". `fpga/mlkem-image/flow/clr_trace.py` checks in the netlist that there is nothing else, for each engine.

### What a late address can do

The clear reaches the engine's address registers a few nanoseconds into the cycle, and the way on to a RAM can then be longer than what is left of it: in build 1085, 22 of these paths are late, by up to 0.785 ns. The RAM then sees an address that moves while it samples it.

**What we assume.** Microchip's fabric user guide (DS60001725) says that a RAM's address, block select and enables "must be set up before the rising edge of the clock", and not what happens otherwise. Other vendors do: AMD's Versal memory guide (AM007) says that it can corrupt the contents, even with the write enable low, and names this very case, address flops with an asynchronous reset. So we assume the worst: **in a port that is selected, any word of the bank may be lost at that one clock edge.** A port whose block select is low does "no operation in memory" (the same guide, RAM1K20), so its address doesn't matter.

**Which edge.** The guard's `fault_q` is high for one cycle. In the next, `rst_e_n_q` is low, for one cycle too. The edge that ends that cycle is the one that can be disturbed. By then the marks set by `fault_q` are in place.

**What each bank holds then, and why a lost word does no harm:**

| Bank | At that edge | A lost word |
|---|---|---|
| Input, a request waiting or computing | already marked `ST_ENGINE_FAULT` (or bad) | The engine never reads it. The bank is wiped after its two-word answer |
| Input, half loaded | poisoned: it will be marked when its last word is in | The same. This one matters, because the words already loaded are not written again |
| Input, its request's first word arrives in this very cycle | word 0 is the header | The engine never reads word 0, and the other words are written later |
| Input, wiping or free | wiped words may turn into something else | The next request writes every word the engine reads |
| Output, being computed into, or free | the job's answer is two words, made without the bank | Wiped before the next job, which writes every word it or the sender reads |
| Output, being wiped | as the input's | The same |
| **Output, with a finished answer** | the sender reads it | **Would be a wrong answer with a good status.** It can't happen: the read address is the sender's while the bank is in that state, and the write port isn't selected |

So it isn't true that every word of a free, wiped or loading bank is written again before the next use: a word past the end of a request isn't, and a half-loaded request's words aren't. What holds, and is enough, is that **no job reads a word that it didn't write itself, and that every request there at that edge is answered without being read.**

**How each part is checked:**

- *No job reads what it didn't write:* `cluster-junk` runs `cluster-mix` with a memory that fills the whole bank with random words after every wipe. Every answer is still right, for all five operations. `neg-cluster-junk-live` also replaces a word that is used, and fails.
- *The marks, the poison, the header, and the write port:* `ss_cluster_rst_check` looks at every engine's banks at exactly that edge, at every engine reset in `cluster-slow`, `cluster-resets` and `mlkem-sys-engines`, and counts what each reset met. `cluster-resets` aims three resets in four at what chance seldom meets, and fails if no reset met a half-loaded request, an arriving header, a request in the bank or a finished answer. Each of its four rules has been seen to fail on a broken design (`ci/README.md`, "ss 7.D results").
- *The finished answer, in the netlist:* `clr_trace.py` holds each output bank's state at "has an answer" and walks from the cleared flops again. No address pin of a selected port may be reached. The output of the lookup table that chooses between the two read addresses doesn't depend on the engine's address then. That it doesn't glitch either when the ignored input changes is our reading of how a lookup table is built (a tree of multiplexers, here over equal cells). Microchip doesn't state it, and no timing report shows it.

**Inside the engine** the same edge can cost a word of the slots or the seed file. The engine writes all of them with zero before its next job (`ss_mlkem_wipe_check`). Its program and constants can't be hit: they are lookup tables, not RAMs, and `clr_trace.py` fails if a RAM appears in the cluster anywhere but in the banks, the slots and the seed files.

**A soft reset** is simpler: it puts every bank into the wipe at once, and all 512 words are written with zero after the disturbed edge.

## What stays behind after a request

- **Nothing in the data registers between the banks and the DMA.** The broadcast register, its copy in each engine and the register stages (`SsClusterReg`) take a word only when one is there, and zero otherwise. It matters because the last word of a request is part of a secret (`m` for ENCAPS, `z` for KEYGEN) and the last word of an ENCAPS or DECAPS answer is part of K. `ss_cluster_tb` checks these registers at the end of every scenario and after every soft reset.
- **Each sender's small queue** (`SsMlkemSend`) keeps its last words, K among them, until the next answer overwrites them, also across a reset. Nothing reads them: `rtl/mlkem/README.md`, "The soft reset and the DMA".
- **The DMA's two buffers** are RAMs without a wipe. They keep old words until later traffic overwrites them. No path reads them before that. Design 1738, "What WIPE does not clear", accepted this for both queues and for the DMA's buffers; the cluster changes nothing about it.

## Registers

`rtl/dma/ssDmaPkg.sv` has them all; an image without engines reads 0.

| Offset | Name | Meaning |
|---|---|---|
| 0x300 | ENG_COUNT | engines in this image |
| 0x308 | ENG_EN | bit k: engine k takes new jobs. All on after power-up; a soft reset keeps it |
| 0x310 | ENG_STATUS | [7:0] busy, [15:8] off after three deadlines |
| 0x318 | ENG_RESET | write 1 to reset engine k; reads 0 |
| 0x320 | ENG_FAULTS | one byte an engine: deadlines passed, stops at 255 |
| 0x340–0x378 | ENG_JOBS | 32 bits an engine: answers computed since the last soft reset |

## Constant time

The dispatcher sees handshakes, packet lengths, the header (D1), bank states and timers. None of them depends on a secret: an engine's cycle count is a function of the operation and the public matrix seed only. So neither which engine takes a job nor when an answer leaves can carry one user's secret to another. `cluster-ni` checks it: two clusters in lockstep with the same public inputs and different secrets, compared on every cycle. Each has four engines.

## Checks

**What the Known-Answer Tests cover, and on how many engines:**

- **Every NIST ML-KEM-768 case on two engines,** behind the real DMA, against the vectors and the golden model (`mlkem-sys-nist-s0` to `-s3`). Each run checks that both engines did at least a quarter of their share.
- **All five operations on each of the eight engines,** with random inputs against the golden model: keygen, encaps, decaps, and the two key checks, each with a good and a bad key (`cluster-ops` prints and checks the right answers by engine and kind). `cluster-rate` does the same for the three operations of the claim's mix.
- **Two clusters in lockstep** (`cluster-ni`) have four engines each, not eight.
- Not run: every NIST case on each of the eight. All engines are the same module.

`cluster-mix` (the block's smoke), `cluster-ops`, `cluster-rate` (the gate: at most 840 cycles an answer over all eight engines), `cluster-errors`, `cluster-enable`, `cluster-resets`, `cluster-soft`, `cluster-slow` (deadlines), `cluster-ni` and its negative `neg-cluster-ni-leak`, `cluster-junk` and its negative `neg-cluster-junk-live`. Through the DMA and host memory: `mlkem-sys-*`, with two engines. Run ids: `ci/README.md`, "ss 7.D results".

**On the kit** (build 1086, 2027-01-01, `docs/hw/runs/hw-748-824.md`): 136,159 mixed jobs a second from eight engines, 8.00 times one engine's, with the busiest and the idlest engine within 0.4% of each other. All eight engines took part in 100,000 random chains without a wrong answer. In 48,000 resets of single engines under full load no answer was wrong, and where the resets were far enough apart to tell, none cost more than the two jobs an engine holds. An engine that fails by itself hasn't been seen on the kit: every reset there was ordered.
