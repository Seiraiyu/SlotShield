# rtl/mlkem

ss 5's ML-KEM-768 engine (design 1738): our own SystemVerilog, written from FIPS 203 (August 2024). No third-party RTL.

**Status: plan 5.A, the job format and the program.** There is no engine logic yet; plan 5.B builds it. What is here is what the engine and the host build on, and the program is already shown to be FIPS 203: `mlkem-prog` runs it in C over every NIST ML-KEM-768 case (`ci/README.md`, "ss 5.A results").

| File | What it is |
|------|------------|
| `ssMlkemPkg.sv` | The job format (request and response headers, ops, status codes, packet lengths), the IBUF, OBUF and seed-file layout, the micro-op `uop_t`, and the cycle model's constants (three of them provisional until 5.B) |
| `ssMlkemProgPkg.sv` | **Generated.** The program ROM: one micro-op per line, each with the FIPS 203 step it implements |
| `tools/mlkem_prog.py` | The program's one source. It checks the program (field widths, addresses, no read before write, the end sequence) and writes `ssMlkemProgPkg.sv`, `verif/mlkem/prog/ss_mlkem_prog.h` and `sw/include/ssmlkem_job.h` |

**Changing the program or the job format:** edit `tools/mlkem_prog.py` or `ssMlkemPkg.sv`, run `python3 rtl/mlkem/tools/mlkem_prog.py`, commit all four files together, then `ci/run mlkem-prog`. Never edit a generated file: `mlkem-prog` fails when one differs from a fresh run.

**Polynomial slots** (plan 5.A decision 1): T = 0–2 (t̂), Y = 3–5 (ŷ, ŝ or û by op), ACC = 6, A = 7 (the matrix entry being used), E = 8 (CBD and decode scratch), P = 9 (transform partner; ss 3's NTT leaves its result in the other bank and clobbers its source).

**Why a program:** design 1738, "Why a sequencer stepping through a program". In short: it reads line by line against FIPS 203, it can be proven in C before RTL exists, and a sequencer with no data inputs can't branch on a secret.
