# verif

Everything that runs in simulation. Every run goes through `ci/run` to RyuSim
on Subaya ([`ci/README.md`](../ci/README.md)). RyuSim + UVM is the only
simulator.

| Path | Holds |
|------|-------|
| `common/` | the plain-SystemVerilog result contract: `ss_tb_pkg`, `ss_tb_defs.svh`, `ss_tb_watchdog` |
| `uvm_common/` | shared UVM infrastructure: the UVM result contract `ss_uvm_pkg` (base test, fatal catcher; env 1.B) and the ready/valid stream interface `ss_stream_if`, which also registers `stall` for latency measurement (ss 1.B) |
| `smoke/` | env 1's smoke DUTs and benches. Not product RTL |
| `third_party/` | vendored verification libraries, **unmodified**, each with a `VENDOR.md` (uvm-core) |
| `golden/` | the golden model: our own C implementation of FIPS 203 and FIPS 202 behind DPI-C (`ss_golden_pkg`), verification only, never shipped (ss 1, design 1595); FIPS 202 entry points for the Keccak benches: the permutation, a streaming sponge and a Keccak call recorder (ss 2.A, design 1630); a polynomial trace, `ss_golden_ptrace_*`, that records every building-block call of an ML-KEM call for replay into the ss 3 units (ss 3.C.0, plan 1662) |
| `kat/` | the KAT harness: NIST ACVP ML-KEM-768 vectors and their converter (`vectors/`, `tools/`), the plain-SV golden-model bench (`tb/`); NIST ACVP SHA-3/SHAKE vectors (`vectors/fips202_*.hex`), their reader `common/ss_kat202_vec_pkg.sv` and the golden FIPS 202 bench `tb/ss_golden_fips202_tb.sv` (ss 2.A, design 1630); the ML-KEM vector reader `common/ss_kat_vec_pkg.sv`, shared by both benches; and the UVM KAT environment (`uvm/`: sequences, scoreboard and latency check in `ss_kat_pkg`, and a golden-model stand-in DUT in `uvm/stub/`). See [`kat/README.md`](kat/README.md) |
| `keccak/` | ss 2's Keccak benches (design 1630): plain SV in `tb/` (`ss_keccak_f1600_tb`, `ss_keccak_core_tb`, `ss_keccak_leak_tb`), the verification-only leaky DUT `SsKeccakLeakyWrap.sv`, and `tools/keccak_consts.py`; and the UVM KAT env in `uvm/` (plan 2.C: `ss_keccak_if`, `ss_keccak_uvm_pkg`, tops in `uvm/tb/`) |
| `poly/` | ss 3's polynomial unit benches (`tb/`): plain SV against the golden model through DPI, exhaustive where the input space allows, with exact latency checks (design 1629): 3.A's arithmetic, elementwise and sampler benches, and 3.B's `ss_poly_rom_tb`, `ss_poly_bank2_tb`, `ss_poly_ntt_tb` and `ss_poly_basemul_tb`; 3.C.0's `+test=trace*` replays of the golden polynomial trace into every unit, and `ss_golden_poly_tb +test=trace`, which checks the trace itself; 3.C's UVM KAT env (`uvm/`): one bench top, `ss_poly_uvm_tb`, with the five units each behind an `ss_poly_unit_if`, an agent and scoreboard per unit and ss 1.B's shared latency check, replaying every traced op of the NIST ML-KEM-768 cases (`ss_poly_nist_test`) and of random chains (`ss_poly_rand_test`) |
| `dma/` | ss 4's DMA benches (design 1670): plain SV in `tb/` (`ss_dma_fifo_tb`; `ss_dma_tb` with its lockstep twins `ss_dma_twin`, host memory model `ss_dma_host_mem` and AXI4 checks `ss_axi4_sva`), the verification-only leaky loop `SsDmaLeakyLoop.sv`, and the UVM environment in `uvm/` (AXI agents, frontdoor `uvm_reg` model of BAR0, host model, scoreboard; plan 4.A Tasks 13–16), the stage's gate |
| `mlkem/` | ss 5's engine verification (design 1738): `prog/`, the program interpreter and `mlkem-prog`'s test (plan 5.A), the engine's UVM env (plan 5.B), and `sys/`, the engine behind ss 4's DMA rings (plan 5.C) |
| `cluster/` | ss 7.D's cluster bench (plain SV): `tb/ss_cluster_tb.sv`, every scenario by `+test`; `tb/ss_cluster_slow_tb.sv`, the same with a short deadline; `tb/ss_cluster_ni_tb.sv`, lockstep non-interference; `tb/ss_cluster_rst_check.sv`, what an engine's banks hold when it is reset, checked and counted by case, bound to every engine here and in `mlkem/sys/`; `neg/`, a leaking `SsClusterReg` for its negative; `junk/`, a bank memory full of random words after every wipe (`cluster-junk`). The cluster behind the DMA is `mlkem/sys/`'s |
| `<block>/` | a block's UVM env and tests, named as its `rtl/<block>/` (ss 2 onwards) |

Rules:

- Naming follows the verification rules in
  [`docs/coding-standard.md`](../docs/coding-standard.md): `ss_` + snake_case.
  DUT-style modules (`SsSmokeCounter`) follow the RTL rules.
- Every bench ends with exactly one `TB_RESULT` line and `$finish` or `$fatal`
  (the result contract in `ci/README.md`).
- Never edit anything under `third_party/`. A newer version is a new vendoring
  commit with its `VENDOR.md`, `THIRD_PARTY.md` and `NOTICE` updated
  ([`CONTRIBUTING.md`](../CONTRIBUTING.md), "Bringing in third-party material").
- Simulation logs are not committed. Subaya run ids are the record.
- Every source file carries the SPDX header (`CONTRIBUTING.md`). Some files get their licence from `REUSE.toml` annotations instead: Markdown (`**/*.md`, including `VENDOR.md` files), and NIST's vendored `kat/vectors/*.hex` and `NOTICE-NIST.txt`. `reuse lint` checks both.
