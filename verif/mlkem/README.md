# verif/mlkem

Verification of ss 5's ML-KEM-768 engine (design 1738).

| Path | What it is |
|------|------------|
| `prog/ss_mlkem_prog.h` | **Generated** by `rtl/mlkem/tools/mlkem_prog.py`: the engine program as a C table, with each micro-op's fixed cycles |
| `prog/ss_mlkem_prog_exec.{h,c}` | The interpreter: one job packet in, one response packet out, as the engine does it, using the golden model's building blocks for each step. A job-level reference model, verification only |
| `prog/ss_mlkem_prog_test.c` | `mlkem-prog`'s test: every NIST case, 1,000 random chains (with tampered decaps, bad ek and bad dk), the framing errors and the cycle model |

Run: `ci/run mlkem-prog` (nightly host job) and `ci/run neg-mlkem-prog` (must fail). Nothing here is compiled or run outside Subaya. The engine's UVM environment arrives with plan 5.B.
