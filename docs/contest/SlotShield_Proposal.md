# SlotShield — Drop-In Post-Quantum Cryptography Acceleration for Every Server

**Contest track:** Track 3 — High-Speed Fabric Systems (PolarFire® Splash Kit, MPF300)
**Theme alignment:** Global Problems, Programmable Solutions

---

## 1. Executive Summary

SlotShield is a PCIe-attached post-quantum cryptography (PQC) offload engine built entirely in PolarFire FPGA fabric. It implements the NIST-standardized ML-KEM-768 (FIPS 203) key-encapsulation mechanism — and, as a stretch goal, ML-DSA-65 (FIPS 204) signatures — as deeply pipelined hardware engines behind a standard PCIe Gen2 x4 endpoint. A Linux driver and an OpenSSL 3 provider make the accelerator transparent to existing software: any TLS-terminating server, VPN gateway, or code-signing service gains high-throughput, low-energy, constant-time post-quantum handshakes without changing a line of application code.

The project directly exercises every headline capability of the Splash Kit: the PCIe edge connector and SerDes for host connectivity, DDR4 for batched job queues, the hardened security/crypto IP for the classical half of hybrid handshakes and for true random number generation, and the on-board power measurement to publish a headline metric — **joules per post-quantum handshake** — measured, not estimated.

## 2. The Global Problem

The world's public-key infrastructure — TLS, VPNs, software updates, digital identity — rests on RSA and elliptic-curve cryptography, both of which fall to a sufficiently large quantum computer. The threat is not hypothetical future decryption; it is **harvest-now, decrypt-later**: encrypted traffic recorded today can be decrypted retroactively once quantum machines mature. Accordingly, NIST finalized the first PQC standards (FIPS 203/204/205) in August 2024 and has published guidance to deprecate RSA/ECC through 2030 and disallow them by 2035, while national security frameworks such as CNSA 2.0 set even earlier adoption timelines for critical systems.

Migration has a cost problem. Lattice-based algorithms move far more data and computation per handshake than X25519 or ECDSA. For hyperscalers this is an electricity bill; for the long tail — regional ISPs, hospitals, industrial gateways, government networks in developing economies — CPU-bound PQC means degraded connection rates, higher latency, and higher energy consumption at exactly the moment they are mandated to migrate. The global problem, concretely: **making post-quantum security affordable, in throughput and in watts, for everyone — not just hyperscale data centers.**

## 3. Proposed Solution

SlotShield is a single-slot accelerator card function realized on the Splash Kit, plugged into any commodity server.

**Hardware (PolarFire fabric):**

- **PCIe Gen2 x4 endpoint with scatter-gather DMA**, exposing command and completion rings in host memory (virtio-style), so thousands of small crypto jobs stream with minimal per-job overhead.
- **ML-KEM-768 engine cluster**: multiple parallel engines, each containing a pipelined NTT/INTT datapath, polynomial arithmetic units, centered-binomial samplers, and compression logic. Engine count is scaled to fill the 300K-LE fabric after timing closure.
- **Keccak farm**: a bank of parallel SHA-3/SHAKE cores, since hashing dominates lattice KEM runtime and parallelizes cleanly in fabric.
- **ML-DSA-65 sign/verify engine** (stretch goal, phase 2) reusing the NTT and Keccak infrastructure.
- **Hybrid-handshake path**: today's deployments (TLS 1.3 X25519+ML-KEM-768 hybrid groups) need classical ECDH alongside the KEM. SlotShield routes the classical half to the device's **hardened, DPA-countermeasure-protected crypto processor** and seeds all randomness from its **TRNG** — a division of labor unique to PolarFire, leaving the entire fabric free for lattice math.
- **DDR4-backed job queues** for burst absorption and large batch operations (e.g., bulk certificate verification).
- **Telemetry block** sampling the board's power monitors and exporting live energy-per-operation counters to the host.

**Software:**

- Linux kernel driver (char device + DMA rings) and a userspace library.
- An **OpenSSL 3 provider** (with liboqs interop) so nginx, HAProxy, OpenVPN, and OpenSSH use the card transparently.
- A live demo dashboard: side-by-side PQ-TLS handshake load test, CPU vs. SlotShield, with real-time throughput, latency, and measured power overlaid.

## 4. Why PolarFire — and Why Track 3

This design is matched to the silicon, not merely hosted on it:

- **Energy story.** PolarFire's low static power is the product's thesis: the deliverable metric is joules per handshake, and the Splash Kit's on-board power measurement lets us prove it on camera.
- **Hardened crypto + TRNG.** Hybrid classical/PQC handshakes map perfectly onto hard crypto block + soft lattice engines. Competing FPGA families would burn fabric on ECDH.
- **Reliability.** Flash-based configuration is immune to configuration-memory upsets — a genuine differentiator for an always-on security appliance versus SRAM FPGAs.
- **Pure-fabric problem.** PQC offload is a deterministic, streaming, latency-sensitive datapath with no need for an application processor — precisely the "high-speed I/O, signal processing or security/crypto-focused fabric design" this track calls for.

## 5. Measurable Objectives

All figures are design targets, verified in simulation first and on hardware at final judging:

1. ≥ 100,000 ML-KEM-768 operations/second aggregate (keygen + encaps + decaps mix) over PCIe.
2. < 150 µs end-to-end job latency at low load (host API call to completion).
3. ≥ 10× better energy per handshake than a modern server CPU core running an optimized software implementation, measured via on-board power monitoring.
4. Bit-exact conformance to **all NIST FIPS 203 Known-Answer Tests**, in RTL simulation and on hardware.
5. Constant-time execution of all secret-dependent paths (no secret-indexed branches or memory accesses), reviewed and documented.
6. Unmodified nginx serving hybrid X25519MLKEM768 TLS 1.3 connections through the card.

## 6. Development Methodology and Verification

Development follows a simulation-first, continuously verified flow: RTL, testbenches, and drivers are written by an AI assistant (Claude, Anthropic) working through the subaya cloud FPGA development platform (subaya-dev.com), which provides the CLI-driven toolchain, simulation, and regression infrastructure. This is a deliberate strength for a cryptographic project: FIPS 203/204 ship with exhaustive Known-Answer Tests that give every module an objective, machine-checkable ground truth. Every commit runs cocotb testbenches against the NIST vectors and a golden software model; nothing merges without passing KATs. Formal-style assertions guard the DMA/ring protocol, and gate-level timing simulation precedes each hardware drop. The full development history — every simulation run and result — is preserved and can be shared with judges for reproducibility.

## 7. Work Plan (development phase)

- **Weeks 1–3:** Keccak core + NTT datapath, KAT-verified in simulation; PCIe endpoint bring-up with loopback DMA on hardware.
- **Weeks 4–6:** Complete single ML-KEM-768 engine (keygen/encaps/decaps), full FIPS 203 KAT pass in RTL sim and on the Splash Kit.
- **Weeks 7–8:** Ring/DMA job interface, Linux driver, userspace library; multi-engine scale-out to fill the fabric; DDR4 batching.
- **Weeks 9–10:** OpenSSL 3 provider, nginx hybrid-TLS integration; hardened-crypto ECDH path and TRNG seeding; telemetry block.
- **Weeks 11–12:** Performance/power characterization, ML-DSA-65 stretch goal as timing allows, design paper and demo video production.

## 8. Risks and Mitigations

- **Timing closure with many engines** → engines are independent and clock-domain-isolated; scale engine count down gracefully without functional change.
- **PCIe bring-up friction** → PCIe is validated in week 1 with a minimal loopback design before any crypto lands; DMA protocol is assertion-checked in simulation.
- **ML-DSA scope** → explicitly a stretch goal; ML-KEM alone is a complete, demonstrable product.
- **Constant-time regressions** → secret-dependent control flow is forbidden by construction in the engine microarchitecture and checked in review.

## 9. Deliverables and Impact

Deliverables: complete open-source RTL, testbenches, driver, OpenSSL provider, reproducible build scripts, design paper, and a demo video showing a stock web server terminating post-quantum TLS through the card with live measured power. Impact: a reference design any team can rebuild on mid-range, low-power, flash-based FPGAs — a template for affordable PQC migration in edge gateways, industrial controllers, and cost-sensitive infrastructure worldwide.

## 10. System Block Diagram (submitted separately)

Submitted as a separate PDF per contest instructions: `SlotShield_Block_Diagram.pdf`.

## 11. AI Tool Disclosure and Team Role (per Official Rules §13)

**AI tool used:** Claude (Anthropic), run through Claude Code on the subaya cloud FPGA development platform (subaya-dev.com), which provides the toolchain, simulation, and regression infrastructure.

**Nature of contribution:** Claude proposed the SlotShield concept and drafted this proposal and the block diagram at the team's direction; the team reviewed and approved them. During development Claude will generate the RTL, testbenches, Linux driver, OpenSSL provider, and documentation, iterating on each against simulation and hardware test results.

**Team role and ownership:** The team defines the requirements and acceptance criteria (§5), reviews and approves every architectural decision and every change merged into the design, performs all hardware-in-the-loop engineering on the Splash Kit — board bring-up, PCIe host integration, programming, power measurement, TLS interoperability, and the demonstration — and maintains full technical understanding and ownership of the submission. The team is solely responsible for verifying the accuracy, legality, and IP compliance of all AI-generated content and will personally answer any clarification request from the judges.

**Engineering validation:** No AI-generated design content enters the submission unverified. Every module must pass bit-exact NIST FIPS 203 Known-Answer Tests and cocotb regression against a golden software model before merge; gate-level timing simulation precedes each hardware drop; PCIe/DMA, TLS interoperability, and energy-per-handshake are verified on the physical kit. The complete timestamped simulation and development history is preserved and available to the judges on request.

**Third-party content:** The design contains no third-party RTL. It implements public NIST standards (FIPS 203/204) and uses Microchip IP supplied with the kit (PF_PCIE, DDR4 controller, System Controller crypto and TRNG services). Open-source software dependencies: cocotb, OpenSSL 3, liboqs (interoperability testing), Linux kernel (driver).

## 12. Team

A two-person team. Both members hold full technical understanding of the design and share ownership of the submission.

- **Team lead — David Stonely:** engineering lead. Defines requirements and acceptance criteria, reviews and approves every architectural decision and every change merged into the design, performs FPGA bring-up, programming, and on-kit validation on the Splash Kit, and is the primary contact for the judges.
- **Member 2 — Tige Kinsey:** host and measurement lead. Sets up the PCIe host server, driver and OpenSSL-provider integration testing, hybrid-TLS interoperability with nginx, power and performance measurement, and the demonstration video.
