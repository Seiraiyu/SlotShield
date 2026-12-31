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

**Two resets.** The banks, the sender and the guard are on `rst_b_n_q`, which only a soft reset pulls low. The engine and its Keccak core are on `rst_e_n_q`, which the guard also uses. `SsMlkemClrGate` sits on the two signals that leave the engine and could change something in the banks: "answer done" and the write enable. For why a gate is needed at all, see `rtl/mlkem/README.md`, "The soft reset and the DMA".

**What a late clear can still reach** is the address and data pins of that engine's own banks. That is harmless: the bank it was computing into isn't handed over, both its banks are wiped before anyone reads them again, and an answer already waiting is read at the sender's address, not the engine's. `fpga/mlkem-image/flow/clr_trace.py` checks it in the netlist, for each engine.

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

The dispatcher sees handshakes, packet lengths, the header (D1), bank states and timers. None of them depends on a secret: an engine's cycle count is a function of the operation and the public matrix seed only. So neither which engine takes a job nor when an answer leaves can carry one user's secret to another. `cluster-ni` checks it: two clusters in lockstep with the same public inputs and different secrets, compared on every cycle.

## Checks

**What the Known-Answer Tests cover, and on how many engines:**

- **Every NIST ML-KEM-768 case on two engines,** behind the real DMA, against the vectors and the golden model (`mlkem-sys-nist-s0` to `-s3`).
- **Every operation on each of the eight engines,** with random inputs against the golden model (`cluster-rate` prints and checks the right answers by engine and operation).
- Not run: every NIST case on each of the eight. All engines are the same module.

`cluster-mix` (the block's smoke), `cluster-rate` (the gate: at most 840 cycles an answer over all eight engines), `cluster-errors`, `cluster-enable`, `cluster-resets`, `cluster-soft`, `cluster-slow` (deadlines), `cluster-ni` and its negative `neg-cluster-ni-leak`. Through the DMA and host memory: `mlkem-sys-*`, with two engines. Run ids: `ci/README.md`, "ss 7.D results".
