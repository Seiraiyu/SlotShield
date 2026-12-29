# verif/mlkem

Verification of ss 5's ML-KEM-768 engine (design 1738).

| Path | What it is |
|------|------------|
| `prog/ss_mlkem_prog.h` | **Generated** by `rtl/mlkem/tools/mlkem_prog.py`: the engine program as a C table, with each micro-op's fixed cycles |
| `prog/ss_mlkem_prog_exec.{h,c}` | The interpreter: one job packet in, one response packet out, as the engine does it, using the golden model's building blocks for each step. A job-level reference model, verification only |
| `prog/ss_mlkem_prog_test.c` | `mlkem-prog`'s test: every NIST case, 1,000 random chains (with tampered decaps, bad ek and bad dk), the framing errors and the cycle model |
| `prog/ss_mlkem_prog_dpi.c`, `prog/ss_mlkem_model_pkg.sv` | The interpreter as the UVM bench's job model: one request packet in over DPI, the response packet out, word for word |
| `uvm/` | The engine's UVM env, built as `verif/kat/README.md`'s "How to add a DUT" says: agent (driver, monitor), cycle check against the job model, sequences and tests; ss 1's `ss_kat_pkg` scoreboard and latency check reused unchanged |
| `tb/ss_mlkem_uvm_tb.sv` | The UVM bench top: one engine at its two AXI4-Stream ports, response back-pressure, the wipe check |
| `tb/ss_mlkem_ni_tb.sv` | Lockstep non-interference: two engines, same public inputs, different secrets; every handshake must match on every cycle |
| `tb/ss_mlkem_codec_tb.sv` | The codec unit bench against the golden ByteEncode_d and ByteDecode_d (plus every 12-bit value for the modulus flag) |
| `tb/ss_mlkem_cmp_tb.sv` | The compare unit bench: every micro-op and the three check flags, including every single-bit difference |
| `tb/ss_mlkem_wipe_check.sv` | Checks that the end-of-job wipe visits every address of every memory |
| `tb/ss_mlkem_top_tb.sv` | Whole jobs through `SsMlkemTop` without UVM, against the golden model: keygen, encaps, decaps and tampered decaps, two rounds. The quick check of the assembled engine; it doesn't depend on RyuSim's UVM support |
| `tb/ss_mlkem_role_check.sv` | `SsMlkemPolyFile`'s port contract, on every port, every cycle: a role that the micro-op doesn't use drives zero, and no slot is written while two roles drive it. Bound in every engine bench, and every test requires its count of watched slot writes to pass a floor, so a blind checker fails. Added after sim 28866 (`ci/README.md`, "The role fault") |
| `SsMlkemLeakyWrap.sv` | `SsMlkemTop` exactly, unless `+leak` (a secret-dependent stall) or `+flip` (a corrupted output) is given: the negatives' DUT. Verification only, never in `rtl/` |

Run, each with `ci/run <job>` (nothing here is compiled or run outside Subaya):
- host: `mlkem-prog`, and `neg-mlkem-prog` (must fail);
- unit benches: `mlkem-codec-encode`, `mlkem-codec-decode`, `mlkem-codec-mod12`, `mlkem-cmp`;
- the engine without UVM: `mlkem-top`;
- the engine in UVM: `mlkem-smoke` (the block's smoke), `mlkem-uvm-nist-s0` to `-s3` (every NIST ML-KEM-768 case, in shards), `mlkem-uvm-rand`, `mlkem-uvm-errors`, `mlkem-uvm-ni`;
- the negatives, which must fail: `neg-mlkem-uvm-leak` (the latency check catches a secret-dependent stall), `neg-mlkem-uvm-flip` (the scoreboard catches a corrupted output), `neg-mlkem-uvm-nowipe` (the wipe checker catches a missing wipe), and `neg-mlkem-uvm-norole` and `neg-mlkem-ni-norole` (the test catches a role checker that has stopped watching; the second blinds only twin B's).

The UVM jobs need RyuSim 2.4.3 or later (RyuSimAlt#920, #921); results are in `ci/README.md`, "ss 5.B results".
