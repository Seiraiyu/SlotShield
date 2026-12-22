# verif

Everything that runs in simulation. Every run goes through `ci/run` to RyuSim
on Subaya ([`ci/README.md`](../ci/README.md)). RyuSim + UVM is the only
simulator.

| Path | Holds |
|------|-------|
| `common/` | the plain-SystemVerilog result contract: `ss_tb_pkg`, `ss_tb_defs.svh`, `ss_tb_watchdog` |
| `uvm_common/` | the UVM result contract: `ss_uvm_pkg` (base test, fatal catcher), from env 1.B |
| `smoke/` | env 1's smoke DUTs and benches. Not product RTL |
| `third_party/` | vendored verification libraries, **unmodified**, each with a `VENDOR.md` (uvm-core) |
| `<block>/` | a block's UVM env and tests, named as its `rtl/<block>/` (ss 1 onwards: `kat/`, `golden/`, ...) |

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
