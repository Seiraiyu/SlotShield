# SlotShield

PCIe Gen2 x4 post-quantum crypto offload card built in PolarFire fabric (no soft CPU): an ML-KEM-768 (FIPS 203) engine cluster, a Keccak farm and SG-DMA rings, plus a Linux driver and an OpenSSL 3 provider. ML-DSA-65 (FIPS 204) is a stretch goal only. The headline metric is measured joules per handshake.

It is our entry in the Microchip PolarFire FPGA Design Contest 2026: Track 3, Splash Kit MPF300TS, registration PFDCT3-17, selected for the development phase.

SlotShield is also **dogfood**. The owner's main goal is to prove out Subaya (subaya-dev.com, the CLI-driven FPGA toolchain) and RyuSim (Seiraiyu's SystemVerilog simulator). Friction in either is a finding to record, not something to quietly route around.

## Sources of truth

- **Architecture:** `docs/contest/SlotShield_Proposal.md` and `docs/contest/SlotShield_Block_Diagram.pdf`. Architecture changes need David's sign-off.
- **Contest rules:** `docs/contest/PolarFire_Contest_2026_Official_Rules.txt`. Grep it before answering anything about deadlines, deliverables, AI use, IP or licensing.
- **What we submitted:** `docs/contest/SlotShield_Portal_Submission.md`. Judges scored us on these claims, so keep delivering them.

## Dates

| Date | Event |
|------|-------|
| 2026-12-11 | Splash Kit ETA |
| 2027-03-27 | Final submission deadline (dev phase began 2026-11-30) |
| 2027-05-15 | Winners announced |

The timeline is comfortable. Choose dogfooding over speed.

## People

- **David Stonely** (lead): sets requirements and acceptance criteria, approves every architectural decision and every merge, does FPGA bring-up and on-kit validation, and is the contact for the judges.
- **Tige Kinsey**: host server, driver and provider integration, nginx hybrid-TLS interop, power and performance measurement, demo video. *(TBD: confirm the split is still current.)*
- **Claude**: writes the RTL, UVM testbenches, driver, provider and docs.

Proposal §11 describes the human role (review, approval, all hardware work, answering judges) as a contest commitment. Wherever we describe who did what, give an accurate account of the split.

## Verification gate

An RTL change merges only when it is **KAT-green**: the NIST FIPS 203 Known-Answer Tests pass in a UVM testbench on RyuSim, checked against a golden model. Keep every simulation log, because they are the §13 evidence that AI-generated design was engineering-validated. *(TBD: where logs are archived, in the repo or as Subaya run IDs linked from PRs.)*

**RyuSim + UVM is the only simulator.** Its UVM support is immature, and that is deliberate. When RyuSim gets in the way (crash, unsupported construct, wrong result), the work is **blocked**:
1. Reduce the failure to a minimal reproducer.
2. File it on `Seiraiyu/RyuSim` and link the issue from the PR or task.
3. Switch to other unblocked work.

Swapping in another simulator, or reshaping RTL or testbench code to dodge a RyuSim bug, is David's call. This box also runs a parallel project that uses RyuSim + UVM heavily, so check its issues for duplicates before filing.

**Constant-time by construction:** in engine RTL, every branch, FSM transition and memory address is independent of secret data.

## Toolchain and CI

- `suya`, the Subaya CLI, drives simulation and builds. Committing Subaya config and internals is fine.
- Libero SoC handles synthesis, P&R and Microchip IP generation. It runs on the self-hosted Subaya runner `cox-fpga-1` (this box), which is shared with another project.
- **Milestone 0** is getting Libero working through Subaya on that runner. Microchip tools are not in Subaya's catalogue yet. *(TBD: this box has about 15 GB free, which is not enough for Libero.)*
- **Public CI** runs only lint and RyuSim simulation, the jobs that are safe for untrusted PRs.
- **P&R runs privately** through Subaya and is never triggered by repo events. The repo holds the P&R scripts (Libero TCL, IP configuration). Anyone reproducing the bitstream brings their own Libero environment.
- **Microchip IP** (PF_PCIE, DDR4 controller, System Controller crypto and TRNG): commit the generator configuration and regenerate at build time. Whether the generated output may be redistributed is unverified.

## Work order

After milestone 0, follow proposal §7. First get Keccak and NTT KAT-green and prove PCIe loopback DMA on the kit. Crypto goes onto hardware only after PCIe/DMA is proven. ML-DSA-65 starts only if ML-KEM is complete with time to spare.

## Contest rules that shape the work

- **§13 AI:** Claude is the only AI tool, and the final submission must disclose it and the nature of its contribution. Describe the submission as AI-generated *and* engineering-validated, never as "100% AI-generated". Microchip may ask the team to show they understand the design.
- **§8 final submission:** a project document of at most 10 pages, source, a README with build and programming instructions, a 3–5 minute video, and disclosure of third-party IP, OSS and AI tools. Submit a frozen git tag, because submitted files must not change after the deadline.
- **§10/§11:** the work must be original, with no third-party RTL. Submitted material becomes non-confidential and Microchip and DigiKey get a perpetual commercial licence to it. That is fine, since the project is Apache-2.0 open source.

## Repo

- Commit as `David Stonely <david.stonely@seiraiyu.com>` (GitHub `stonelyd`). Worker boxes may have no git identity, so set it repo-local.
- The repo is private for now and planned to go public. Keep secrets, licence files and tokens out of it from the start.
- Planned layout, created as work starts: `rtl/` (SystemVerilog), `verif/` (UVM env, tests, golden model, KAT vectors), `fpga/` (Libero TCL, IP config, constraints), `sw/driver/`, `sw/lib/`, `sw/provider/`, `docs/`.
