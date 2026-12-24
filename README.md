# SlotShield

**Drop-in post-quantum cryptography acceleration for every server.**

SlotShield is a PCIe-attached post-quantum crypto offload accelerator built in Microchip PolarFire® FPGA fabric. It implements NIST **ML-KEM-768 (FIPS 203)** as pipelined hardware engines behind a PCIe Gen2 x4 endpoint. A Linux driver and an OpenSSL 3 provider make it transparent to existing software: unmodified nginx, HAProxy, OpenVPN or OpenSSH get hardware post-quantum handshakes.

It is an entry in the [Microchip PolarFire FPGA Design Contest 2026](https://www.microchip.com/en-us/campaigns/polarfire-fpga-design-contest), Track 3 (High-Speed Fabric Systems), on the PolarFire Splash Kit (MPF300T-1FCG484E). The contest's official rules are Microchip's and are published by Microchip on the [contest page](https://www.microchip.com/en-us/campaigns/polarfire-fpga-design-contest); they are not part of this repository.

> **Status:** development phase. The proposal was selected in December 2026 and the hardware arrives mid-December. No RTL yet.

## Why

Encrypted traffic recorded today can be decrypted once large quantum computers exist ("harvest now, decrypt later"). NIST finalised post-quantum standards in 2024 and plans to deprecate RSA and ECC by 2030. Lattice-based algorithms cost far more compute and energy per handshake, so migration is easy for hyperscalers and painful for everyone else. SlotShield aims to make post-quantum TLS affordable in throughput and watts on a mid-range, low-power, flash-based FPGA.

## Architecture

System block diagram: [`docs/contest/SlotShield_Block_Diagram.pdf`](docs/contest/SlotShield_Block_Diagram.pdf)

- **PCIe Gen2 x4 endpoint with scatter-gather DMA:** command and completion rings in host memory.
- **ML-KEM-768 engine cluster:** NTT/INTT datapaths, polynomial arithmetic, CBD samplers, compression. The engine count scales to fill the fabric.
- **Keccak farm:** parallel SHA-3/SHAKE cores.
- **Hybrid handshakes:** the card offloads the ML-KEM-768 half of hybrid X25519MLKEM768 TLS 1.3 handshakes. The host CPU does the classical X25519 half and supplies randomness, so the whole fabric goes to lattice maths. (The proposal planned to use PolarFire's hardened crypto processor and TRNG for these, but the kit's MPF300T is not an "S" device and lacks them.)
- **DDR4-backed job queues** and a **power telemetry** block that exports joules-per-operation counters.
- **ML-DSA-65 (FIPS 204)** signatures are a stretch goal.

Full design rationale: [`docs/contest/SlotShield_Proposal.md`](docs/contest/SlotShield_Proposal.md).

## Targets

| Objective | Target |
|-----------|--------|
| Throughput | ≥ 100,000 ML-KEM-768 ops/s over PCIe |
| Latency | < 150 µs end to end at low load |
| Energy | ≥ 10× lower J/handshake than a server CPU core, measured on the kit |
| Correctness | Bit-exact on all NIST FIPS 203 Known-Answer Tests, in simulation and on hardware |
| Side channels | Constant-time: no secret-dependent branches or memory indexing |
| Integration | Stock nginx serving hybrid X25519MLKEM768 TLS 1.3 through the card |

## Verification

Every RTL change is gated on the NIST FIPS 203 Known-Answer Tests. They run in a **SystemVerilog UVM** testbench on **RyuSim** and are checked against a golden model. All simulation logs are kept as evidence.

## Toolchain

- **[Subaya](https://subaya-dev.com):** CLI-driven FPGA development platform (`suya`), used for simulation and builds.
- **RyuSim:** SystemVerilog simulator, run through Subaya.
- **Microchip Libero SoC:** synthesis, place-and-route and IP generation for PolarFire.

SlotShield also serves as a real-world proving ground for Subaya and RyuSim.

## Building

*TBD. The build flow is being set up.*

- **Simulation:** RyuSim + UVM jobs run through Subaya (`ci/run <job>`). Each pull request runs them as GitHub checks.
- **Bitstream:** place-and-route runs on our own Subaya build box and is not part of public CI. The repo will contain the full Libero scripts and IP configuration, so you can reproduce the bitstream with your own Libero SoC installation and licence.
- **Programming the Splash Kit:** instructions to follow.

## Repository layout

```
rtl/            synthesisable product RTL (SystemVerilog)
verif/          simulation: result contracts, UVM envs, golden model, KAT vectors, vendored uvm-core
fpga/           Libero Tcl, IP configuration, constraints, programming scripts
ci/             the Subaya seam: ci/run, ci/jobs.toml (see ci/README.md)
sw/driver/      Linux kernel driver (GPL-2.0-only OR Apache-2.0)
sw/lib/         userspace library
sw/provider/    OpenSSL 3 provider
docs/           contest documents (as submitted), hardware notes, coding standard
```

Each directory's README says what belongs there. Contributing:
[`CONTRIBUTING.md`](CONTRIBUTING.md). Third-party material:
[`THIRD_PARTY.md`](THIRD_PARTY.md) and [`NOTICE`](NOTICE).

## AI disclosure

Per contest rule §13, SlotShield is developed with **Claude (Anthropic)** through Claude Code. Claude writes the RTL, testbenches, driver, OpenSSL provider and documentation. The team sets requirements, reviews and approves every architectural decision and every merged change, performs all hardware bring-up and measurement, and owns the design. Nothing merges without passing the NIST Known-Answer Tests.

## Team

- **David Stonely:** lead, FPGA and review
- **Tige Kinsey:** team member

## Licence

[Apache License 2.0](LICENSE).
