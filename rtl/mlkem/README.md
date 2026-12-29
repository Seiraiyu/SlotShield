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
| `SsMlkemEngine.sv` | The units and memories, wired by role: the running micro-op's unit drives each role, every other unit is masked off |
| `SsMlkemSeq.sv` | The sequencer: no data inputs; FETCH, START, WAIT per micro-op; the wipe; `job_cycles` and `sample_cycles` |
| `SsMlkemFrame.sv` | Job framing in (D1, errors) and the response stream out |
| `SsMlkemWords.sv`, `SsMlkemBuf.sv`, `SsMlkemSeeds.sv` | IBUF, OBUF and the seed file, roles A, B, D and the frame's ports |
| `SsMlkemPolyFile.sv` | Ten `SsPolyBank2` slots behind roles F, G, D; read addresses and read data registered (units at `ENG_RD_LAT` = 4) |
| `SsMlkemHashIo.sv` | The Keccak client: HASH, CBD, SAMPLE (D2) |
| `SsMlkemCodec.sv`, `SsMlkemCodecCtrl.sv` | ByteEncode_d and ByteDecode_d, d = 1, 4, 10, 12, with the 7.2 modulus flag |
| `SsMlkemCmp.sv` | CMP, SELECT, MASK, COPY and the ek, dk and reject flags |

**Constant time:** every controller's inputs are public (CT1); the only declassification points are D1 and D2 (`docs/coding-standard.md`); `ci/run mlkem-ct-greps` checks the greps.

**Changing the program or the job format:** edit `tools/mlkem_prog.py` or `ssMlkemPkg.sv`, run `python3 rtl/mlkem/tools/mlkem_prog.py`, commit all four files together, then `ci/run mlkem-prog`. Never edit a generated file: `mlkem-prog` fails when one differs from a fresh run.

**Polynomial slots** (plan 5.A decision 1): T = 0–2 (t̂), Y = 3–5 (ŷ, ŝ or û by op), ACC = 6, A = 7 (the matrix entry being used), E = 8 (CBD and decode scratch), P = 9 (transform partner; ss 3's NTT leaves its result in the other bank and clobbers its source).

**Why a program:** design 1738, "Why a sequencer stepping through a program". In short: it reads line by line against FIPS 203, it can be proven in C before RTL exists, and a sequencer with no data inputs can't branch on a secret.
