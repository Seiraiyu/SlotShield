# rtl/keccak

Status: KAT-green (every byte-aligned NIST FIPS 202 case and every Keccak call of the 127 NIST ML-KEM-768 cases, UVM on RyuSim)

ss 2's Keccak core (design 1630): our own SystemVerilog, written from FIPS 202 (August 2015). No third-party RTL, and no reference HDL or C was consulted.

**What "unit-verified" rests on:** plain-SV benches on Subaya (`verif/keccak/tb/`), all `pr` checks:
- `keccak-perm`: the permutation against the golden model, with exactly 24 cycles per permutation;
- `keccak-sha3-256`, `-sha3-512`, `-shake128`, `-shake256`: the core against every byte-aligned NIST ACVP case, and against the golden sponge;
- `keccak-trace`: every Keccak call of random ML-KEM-768 operations, replayed;
- `keccak-rand`: random jobs with input gaps, output back-pressure and aborts.

Every job is also checked against the exact cycle formula, and `neg-keccak-leak` proves that check catches a data-dependent stall. The evidence is in `ci/README.md`, "ss 2.B results".

**What "KAT-green" rests on (plan 2.C):** the UVM KAT env in `verif/keccak/uvm/` (on ss 1.B's `ss_uvm_pkg`, `ss_kat_vec_pkg` and `ss_kat_latency_check`), eight `nightly` jobs, all green on RyuSim 2.4.1 and re-proved with the same counts on 2.4.2-9b1369c in ss 2W (`ci/README.md`, "ss 2W results"):
- `keccak-uvm-sha3-256`, `-sha3-512`, `-shake128`, `-shake256`: every byte-aligned NIST ACVP case, checked against NIST and against the golden sponge;
- `keccak-uvm-mlkem-keygen`, `-encaps`, `-decaps`: every Keccak call the golden model makes on each of the 127 NIST ML-KEM-768 cases (2,261 calls), with the golden result checked against NIST in the same run;
- `keccak-uvm-rand`: 400 random jobs with input gaps, output back-pressure and aborts.

In every job, each call shape took exactly one latency, which equals the cycle formula. `neg-keccak-uvm-flip` and `-nocheck` prove the env can fail. **The constant-latency check catches a leak on this core**, in both benches: `neg-keccak-uvm-leak` (UVM, sim 29435 on 2.4.3: red, "2 different latencies", 141 and 142 cycles) and 2.B's plain `neg-keccak-leak` (sim 25596 on 2.4.2: red, 69 latency errors). The UVM one ran for the first time on 2.4.3, which fixed RyuSimAlt #909. The evidence is in `ci/README.md`, "ss 2.C results (Keccak core KAT-green, UVM)" and "ss 2W.B results". Other blocks may now instantiate these modules.

| File | What it is |
|------|------------|
| `ssKeccakPkg.sv` | the modes, rates (and `MAX_RATE_LANES` = 21, the most any mode has) and domain bytes; the 24 round constants and 25 ρ offsets, pasted from `verif/keccak/tools/keccak_consts.py` |
| `SsKeccakRound.sv` | one combinational Keccak-p round: θ, ρ, π, χ, ι (FIPS 202 §3.2) |
| `SsKeccakF1600.sv` | Keccak-f[1600]: the 1600-bit state register, one round a clock, `PERM_CYCLES` = 24 |
| `SsKeccakCore.sv` | the sponge for SHA3-256/512 and SHAKE128/256: command, absorb, pad10\*1, squeeze, stop. Its header gives the interface and the cycle formula. Only the 21 rate lanes have absorb logic and a squeeze path; lanes 21–24 (capacity in every mode) pass through |

**Measured** (`libero-keccak-core`, Libero 2026.1, MPF300T-1FCG484E, build 838 at 5b1161e): one core meets **5.0 ns with 0.512 ns slack, Fmax 222.8 MHz**. The measurement top uses 8,776 4LUT and 1,753 DFF, with no LSRAM, uSRAM or Math blocks; the core alone is about 8.7k 4LUT and 1,624 DFF. That is over design 1630's 8,000-LUT budget; the coxswain accepted it as the measured per-core figure after the 21-lane trim (build 823 before it: 9,488). 4–8 cores take 11.7–23.4 % of the device's 4LUTs. Per ML-KEM-768 operation, `keccak-trace` counts 1,953–2,043 core cycles for keyGen, 2,003–2,093 for Encaps and 1,995–2,085 for Decaps: about 106k–114k operations a second per core for the Keccak share. Details: `ci/README.md`, "ss 2.B results".

**Constant time** (design 1630; `docs/coding-standard.md`):
- Every signal that can carry secret data ends in `_sec`.
- No condition, select, index or next-state equation reads one. The coding standard's greps print nothing here.
- The permutation always runs 24 rounds, and a job's cycle count depends only on its mode, its lengths and the handshakes.

**For ss 5:** `o_out_data_sec` shows the current rate lane even while `o_out_valid` is low. Keep it inside the engine.

**For ss 5: register `i_stop` and `i_cmd_valid` at the engine boundary.** Either one clears the whole state through `f_clear`, which fans out to all 1,600 state bits. Build 838's worst path (post-layout, 4.353 ns, slack 0.512 ns) starts at the measurement top's LFSR bits that make `i_stop` and ends at a state bit. Driving these inputs straight from flops keeps that margin. Any logic in front of them comes out of it.
