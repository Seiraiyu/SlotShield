# verif/mlkem

Verification of ss 5's ML-KEM-768 engine (design 1738).

| Path | What it is |
|------|------------|
| `prog/ss_mlkem_prog.h` | **Generated** by `rtl/mlkem/tools/mlkem_prog.py`: the engine program as a C table, with each micro-op's fixed cycles |
| `prog/ss_mlkem_prog_exec.{h,c}` | The interpreter: one job packet in, one response packet out, as the engine does it, using the golden model's building blocks for each step. A job-level reference model, verification only |
| `prog/ss_mlkem_prog_test.c` | `mlkem-prog`'s test: every NIST case, 1,000 random chains (with tampered decaps, bad ek and bad dk), the framing errors, the cycle model, and the wait masks under random unit times (plan 7.B) |
| `prog/ss_mlkem_prog_dpi.c`, `prog/ss_mlkem_model_pkg.sv` | The interpreter as the UVM bench's job model: one request packet in over DPI, the response packet out, word for word |
| `uvm/` | The engine's UVM env, built as `verif/kat/README.md`'s "How to add a DUT" says: agent (driver, monitor), cycle check against the job model, sequences and tests; ss 1's `ss_kat_pkg` scoreboard and latency check reused unchanged |
| `tb/ss_mlkem_uvm_tb.sv` | The UVM bench top: one engine at its two AXI4-Stream ports, response back-pressure, the wipe check |
| `tb/ss_mlkem_ni_tb.sv` | Lockstep non-interference: two engines, same public inputs, different secrets; every handshake must match on every cycle |
| `tb/ss_mlkem_codec_tb.sv` | The codec unit bench against the golden ByteEncode_d and ByteDecode_d (plus every 12-bit value for the modulus flag) |
| `tb/ss_mlkem_cmp_tb.sv` | The compare unit bench: every micro-op and the three check flags, including every single-bit difference |
| `tb/ss_mlkem_seq_tb.sv` | The sequencer alone, the bench playing the units: every start in its predicted cycle, and the mean occupancy against design 1828's gate |
| `tb/ss_mlkem_clr_tb.sv` | A soft reset during an answer with the engine's clear arriving late: the real loader, sender, `SsMlkemClrGate` and `SsDmaC2h`, no UVM |
| `ram/` | Copies of `SsPolyRam` and `SsMlkemBuf` that corrupt a read of the address being written (`mlkem-ram-collide`) |
| `tb/ss_mlkem_wipe_check.sv` | Checks one memory's wipes: every address, with zero, and none missing before the next job uses it. Five to an engine: slots and seeds, and the four banks |
| `tb/ss_mlkem_checks.svh` | The macro that hooks the ownership check and the five wipe checks onto one engine |
| `uvm/ss_mlkem_timeline.svh` | Predicts the cycle of every answer's first and last beat, from public values only |
| `tb/ss_mlkem_top_tb.sv` | Whole jobs through `SsMlkemTop` without UVM, against the golden model: keygen, encaps, decaps and tampered decaps, two rounds, one at a time or as fast as the engine takes them (`+test=overlap`). The quick check of the assembled engine; it doesn't depend on RyuSim's UVM support |
| `tb/ss_mlkem_role_check.sv` | Who owns what, on every cycle: a slot has at most one owner, a shared port at most one user, only a busy unit writes, and nothing wipes under a running unit. Bound in every engine bench, and every test requires its count of watched slot writes to pass a floor, so a blind checker fails. The name is from before the overlap, when slots had roles (`ci/README.md`, "The role fault") |
| `sys/` | The system bench (plan 5.C): the engine image's own user block behind the real `SsDmaTop`; see "The system bench" below |
| `SsMlkemLeakyWrap.sv` | `SsMlkemTop` exactly, unless `+leak` (a secret-dependent stall), `+leak_nxt` (a stall that depends on the previous answer) or `+flip` (a corrupted output) is given: the negatives' DUT. Verification only, never in `rtl/` |

Run, each with `ci/run <job>` (nothing here is compiled or run outside Subaya):
- host: `mlkem-prog`, and `neg-mlkem-prog` (must fail);
- unit benches: `mlkem-codec-encode`, `mlkem-codec-decode`, `mlkem-codec-mod12`, `mlkem-cmp`;
- the sequencer alone: `mlkem-seq-model`, `mlkem-seq-random`;
- the engine without UVM: `mlkem-top`, `mlkem-top-overlap`;
- the engine in UVM: `mlkem-smoke` (the block's smoke), `mlkem-uvm-nist-s0` to `-s3` (every NIST ML-KEM-768 case, in shards), `mlkem-uvm-rand`, `mlkem-uvm-errors`, `mlkem-uvm-pairs` (every ordered pair of ops back to back), `mlkem-uvm-rate` (the cycle gate), `mlkem-uvm-resets-s0` and `-s1` (soft resets in the middle of an overlap), `mlkem-uvm-ni`;
- the negatives, which must fail: `neg-mlkem-clr-nogate` (without the gate, a late clear gives the next answer a stale beat), `neg-mlkem-uvm-leak` (the latency check catches a secret-dependent stall), `neg-mlkem-uvm-leaknext` and `neg-mlkem-ni-leak` (the time line and the lockstep comparison catch one job's secret in the next one's time), `neg-mlkem-uvm-mask` (the ownership check catches a wait mask with one bit missing), `neg-mlkem-uvm-flip` (the scoreboard catches a corrupted output), `neg-mlkem-uvm-nowipe` (the wipe checker catches a missing wipe), and `neg-mlkem-uvm-norole` and `neg-mlkem-ni-norole` (the test catches a role checker that has stopped watching; the second blinds only twin B's).

- the engine behind the DMA: `mlkem-sys-smoke`, `mlkem-sys-reset`, `mlkem-sys-engines` (engines reset one by one under traffic), `mlkem-sys-nist-s0` to `-s3` (every NIST case through the rings), and `neg-mlkem-sys-corrupt`, which must fail.

The UVM jobs need RyuSim 2.4.3 or later (RyuSimAlt#920, #921); results are in `ci/README.md`, "ss 5.B results".

## The system bench (`sys/`)

The engine benches drive the engine's streams directly. On the kit nothing does: the host writes a job into memory, posts descriptors, rings a doorbell and reads the answer from memory. This bench checks that path. It simulates `fpga/mlkem-image/SsPcieUser.sv`, the file the bitstream is built from, behind `SsDmaTop`. ss 4's BAR0 agent and host memory model stand in for PF_PCIE and the host.

A job's path: sequence → `ss_mlkem_sys_driver` → `ss_mlkem_sys_host::post_job` writes the request into host memory over 1 to 3 descriptors → doorbell through BAR0 → DMA → engine → DMA → host memory → `reap()` → the KAT scoreboard.

| Check | What it would catch |
|-------|---------------------|
| ss 4's DMA scoreboard, told to expect the program model's answer | a wrong burst, status word or buffer, or a wrong answer word, on the wire and in memory |
| `ss_mlkem_sys_sb`: the answer rebuilt from host memory equals what the engine sent | words lost, repeated or misplaced between the engine and memory (`SYS_SEAM`) |
| ss 1's KAT scoreboard, on the copy in host memory | a wrong answer against NIST or the golden model, or a request that changed on the way (`KAT_WIRE`) |
| 5.B's cycle check, on passive monitors at the cluster's ports | a cycle count that differs from the model. The latency check only reports here since ss 7.D (below) |
| the wipe and role checkers, with their counts required | a missing wipe, a loose slot port, or a checker that stopped watching |

`mlkem-sys-smoke` also covers a framing error, the completion interrupt, a request over exactly 3 descriptors, an answer over 8 buffers, and a soft reset in the middle of a decaps followed by seven more KAT jobs. All of it runs under 20% random memory stalls. `mlkem-sys-reset` does five more soft resets while an answer is on its way out: four with a chosen beat stuck (the last one included), one while beats move.

**Since ss 7.D the engine behind the DMA is a cluster** (`rtl/cluster`), here with two engines, `ss_mlkem_sys_tb`'s `N_ENG`. The image has eight. Two is the smallest number where answers can overtake each other; UVM with eight ran at 111 cycles a second (sim 36154), too slow for every NIST case. What that changes:
- **Answers are matched by tag,** not by order, in the scoreboards and in the driver.
- **The exact time line of a job isn't checked here any more.** When an answer leaves now depends on the other engine too. The time line stays in the engine's own benches (`ss_mlkem_timeline.svh`), and `cluster-ni` compares two whole clusters cycle by cycle. The cycle count inside each answer is still checked against the model.
- **`check_engines`** ends every test: each engine must have answered at least a quarter of its share and written its slots. Without it, a dispatcher that used one engine only would pass.
- **`mlkem-sys-engines`** resets engines at random times under a stream of jobs, switches them off and on, and requires exactly one answer for every job: the right one, or `ST_ENGINE_FAULT`. `ss_cluster_rst_check` looks at the banks at every one of those resets (`rtl/cluster/README.md`, "What a late address can do").
