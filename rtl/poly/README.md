# rtl/poly

ss 3's polynomial units for the ML-KEM-768 engine (design 1629): our own SystemVerilog, written from FIPS 203 (August 2024). No third-party RTL.

**Status: KAT-green (ss 3.C).** Every unit passes its plain-SV bench against the golden model, exhaustively where the input space allows (`verif/poly/tb/`), and replays every polynomial operation of 8 random ML-KEM-768 keygen → encaps → decaps → tampered-decaps chains traced from the golden model (`poly-trace-*`, ss 3.C.0). Under UVM on RyuSim (`verif/poly/uvm/`), every polynomial operation of every NIST ACVP ML-KEM-768 keygen, encaps and decaps case, plus each decaps case with one ciphertext bit flipped, is replayed into its unit and checked against the golden model, with every op kind taking exactly one latency (`poly-uvm-*`; `ci/README.md`, "ss 3.C results"). Under lean CI (PR #38) only `poly-rom`, the poly smoke, is a `pr` check; the other poly jobs run `nightly`, and a PR that changes this RTL cites green `ci/run` runs of them. `fpga/poly-synth/` is the measurement-only Libero harness that design 1629 calls for ("How it is measured"): it is never programmed and feeds no engine.

| File | What it is |
|------|------------|
| `ssPolyPkg.sv` | q, widths, op codes, latencies; the branch-free helpers `f_csubq`, `f_addq`, `f_subq`, `f_cbd2` |
| `SsModMul.sv` | a·b mod q, Barrett reduction, `MUL_LAT` = 5 |
| `SsPolyRam.sv` | one polynomial bank: 128 words of 24 bits (word i = {c[2i+1], c[2i]}), one write and one read port, read data `RD_LAT` = 2 edges after the address (the RAM's own read and output-pipeline registers) |
| `SsPolyElemCtrl.sv`, `SsPolyElem.sv` | add, sub, Compress_d, Decompress_d (d = 1, 4, 10) over a polynomial, 135 cycles |
| `SsPolyCbdCtrl.sv`, `SsPolyCbd.sv` | SamplePolyCBD_2 from 128 bytes of SHAKE256 output, 131 cycles plus input stalls |
| `SsPolySampleNtt.sv` | SampleNTT from a SHAKE128 stream. **Public data only, variable time** |
| `SsNttZetaRom.sv` | ζ^BitRev7(i) mod q, FIPS 203 Appendix A's first table in its order; output registered `RD_LAT` times (1, 2, 3 or 4; any other value is an elaboration `$error`, checked by `neg-mlkem-rom-badlat`) |
| `SsPolyGammaRom.sv` | γ_i = ζ^(2·BitRev7(i)+1) mod q, Appendix A's second table (Algorithm 12); output registered `RD_LAT` times (1, 2, 3 or 4; any other value is an elaboration `$error`) |
| `SsPolyBank2.sv` | one bank with two read and two write ports, from two 64-word `SsPolyRam` halves split by address parity (word w in half ^w, at w[6:1]); two ports used together must address different halves |
| `SsPolyDelay.sv` | a W-bit value delayed N edges, one packed shift register |
| `SsNttBf.sv` | one butterfly, `BF_LAT` = `MUL_LAT` + 2 = 7 in every mode: CT (NTT), GS (INTT), GS with the folded 128⁻¹ (INTT's last layer) |
| `SsNttCtrl.sv`, `SsNttCore.sv` | NTT or INTT, two butterflies a cycle, ping-pong between two `SsPolyBank2`s, 512 cycles. **The result lands in the bank the transform didn't start from** (`i_src`) |
| `SsPolyBasemulCtrl.sv`, `SsPolyBasemul.sv` | ĥ = f̂∘ĝ or ĥ = â + f̂∘ĝ (Algorithms 11–12), 143 cycles |

Each of `SsNttCore`, `SsPolyBasemul` and `SsPolyElem` (and its controller) takes `RD_LAT` (default `ssPolyPkg::RD_LAT`, 2), the read latency it sees; ss 5's engine passes 4 because `SsMlkemPolyFile` registers the read address and the read data around each bank (plan 5.B, after Libero builds 902 and 929).

**Constant time** (design 1629, rules CT1–CT5):
- A controller (`*Ctrl`) has no data ports, so it can't branch on data.
- No address or index is ever data.
- Every `if`, `case` and `?:` condition is a control signal; mod-q corrections are mask arithmetic.
- Every unit except SampleNTT takes a fixed number of cycles.
- SampleNTT's input is derived from the public ρ only. **That confinement rests on review, not on the greps:** they see `_sec` names inside `rtl/poly/`, not a port connection that feeds a `_sec` net into `SsPolySampleNtt`'s `i_xof_data`. ss 5 (the single ML-KEM-768 engine), where the unit is first instantiated, must check in review that `i_xof_data` is driven only by the XOF of ρ ‖ j ‖ i.
- Signals that carry secret data end in `_sec` (card-wide, design 1630).

**The one lint waiver:** `SsPolyRam`'s write enable is the RAM inference template `if (we) mem[a] <= d;` without an `else`, inside `/* svlint off explicit_if_else */`. An `else` that rewrote the old value would add a read port and stop Libero inferring a RAM. No other file may use a waiver without its design saying why.
