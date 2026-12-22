# rtl/poly

ss 3's polynomial units for the ML-KEM-768 engine (design 1629): our own SystemVerilog, written from FIPS 203 (August 2024). No third-party RTL.

**Status: unit-verified, not yet KAT-green.** Every unit passes its plain-SV bench against the golden model as a `pr` check, exhaustively where the input space allows (`verif/poly/tb/`). The UVM KAT-green proof is plan 3.C. Until it lands, nothing outside `rtl/poly/` may instantiate these units (David, Q2339).

| File | What it is |
|------|------------|
| `ssPolyPkg.sv` | q, widths, op codes, latencies; the branch-free helpers `f_csubq`, `f_addq`, `f_subq`, `f_cbd2` |
| `SsModMul.sv` | a·b mod q, Barrett reduction, `MUL_LAT` = 4 |
| `SsPolyRam.sv` | one polynomial bank: 128 words of 24 bits (word i = {c[2i+1], c[2i]}), one write and one read port |
| `SsPolyElemCtrl.sv`, `SsPolyElem.sv` | add, sub, Compress_d, Decompress_d (d = 1, 4, 10) over a polynomial, 133 cycles |
| `SsPolyCbdCtrl.sv`, `SsPolyCbd.sv` | SamplePolyCBD_2 from 128 bytes of SHAKE256 output, 131 cycles plus input stalls |
| `SsPolySampleNtt.sv` | SampleNTT from a SHAKE128 stream. **Public data only, variable time** |

**Constant time** (design 1629, rules CT1–CT5):
- A controller (`*Ctrl`) has no data ports, so it can't branch on data.
- No address or index is ever data.
- Every `if`, `case` and `?:` condition is a control signal; mod-q corrections are mask arithmetic.
- Every unit except SampleNTT takes a fixed number of cycles.
- SampleNTT's input is derived from the public ρ only. **That confinement rests on review, not on the greps:** they see `_sec` names inside `rtl/poly/`, not a port connection that feeds a `_sec` net into `SsPolySampleNtt`'s `i_xof_data`. ss 5 (the single ML-KEM-768 engine), where the unit is first instantiated, must check in review that `i_xof_data` is driven only by the XOF of ρ ‖ j ‖ i.
- Signals that carry secret data end in `_sec` (card-wide, design 1630).

**The one lint waiver:** `SsPolyRam`'s write enable is the RAM inference template `if (we) mem[a] <= d;` without an `else`, inside `/* svlint off explicit_if_else */`. An `else` that rewrote the old value would add a read port and stop Libero inferring a RAM. No other file may use a waiver without its design saying why.
