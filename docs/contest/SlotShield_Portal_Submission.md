# SlotShield — Portal Submission (Rules §6)

The portal takes two fillable text fields plus a track selection and one public
shared-drive link. Paste the fields below verbatim. Word limits are hard.

**Development Platform (Track):** PolarFire Splash Kit (Track 3)

**Shared folder contents** (Google Drive/OneDrive/Dropbox/GitHub, public, no password, unchanged after Oct 3):
- `SlotShield_Block_Diagram.pdf` (required)
- `SlotShield_Proposal.pdf` (long-form proposal, supplemental)
- The proposal's §11 serves as the §13 AI disclosure; keep it in the folder.

---

## Project Overview (max 300 words)

Problem. The world's public-key infrastructure — TLS, VPNs, software updates, digital identity — rests on RSA and elliptic-curve cryptography, which fall to a large quantum computer. The threat is immediate: traffic recorded today can be decrypted later ("harvest now, decrypt later"). NIST finalized post-quantum standards in 2024 and plans to deprecate RSA/ECC by 2030. But lattice-based algorithms cost far more compute and energy per handshake, so migration is affordable for hyperscalers and painful for everyone else: regional ISPs, hospitals, industrial gateways, and public-sector networks.

Solution. SlotShield is a PCIe-attached post-quantum cryptography offload accelerator built entirely in PolarFire fabric on the Splash Kit. It implements NIST ML-KEM-768 (FIPS 203) as pipelined hardware engines — NTT datapaths, a parallel Keccak (SHA-3/SHAKE) farm, and samplers — behind a PCIe Gen2 x4 endpoint with scatter-gather DMA and DDR4-backed job queues. The device's hardened crypto processor handles the classical ECDH half of hybrid TLS 1.3 handshakes and its TRNG seeds all randomness, leaving the whole fabric for lattice math. A Linux driver and OpenSSL 3 provider make the card transparent: unmodified nginx, HAProxy, OpenVPN, or OpenSSH gain hardware post-quantum handshakes. ML-DSA-65 signatures are a stretch goal.

Target application. Post-quantum TLS termination and VPN gateways in cost- and power-constrained infrastructure.

Expected outcome. ≥100k ML-KEM-768 operations/s over PCIe, <150 µs latency, ≥10× lower energy per handshake than a server CPU core (measured with the kit's on-board power monitor), bit-exact FIPS 203 Known-Answer-Test conformance in simulation and on hardware, and a stock web server serving hybrid X25519MLKEM768 TLS through the card. All RTL, drivers, and tests released open-source.

AI disclosure (Rules §13): Claude (Anthropic) generates RTL, testbenches, and driver code; the team specifies, reviews, validates on hardware, and owns the design. Full disclosure in the shared folder.

## Innovation & Expected Impact (max 250 words)

Novelty. Commercial PQC accelerators target hyperscale data centers on large SRAM FPGAs or ASICs. SlotShield is, to our knowledge, the first open post-quantum offload design for a mid-range, flash-based FPGA, and the first to exploit a hardened classical crypto block for the ECDH half of hybrid handshakes while dedicating the entire fabric to lattice arithmetic. That division of labor is unique to PolarFire and is the core architectural idea.

Key differentiators. (1) Energy per handshake as the headline metric, measured live with the Splash Kit's power monitors rather than estimated. (2) Constant-time-by-construction engines: no secret-dependent branches or memory indexing anywhere in the datapath. (3) Flash-based configuration is immune to configuration-memory upsets — a real advantage for always-on security appliances. (4) Transparent deployment: an OpenSSL 3 provider means zero application changes. (5) Verification-first development: every module is gated on NIST FIPS 203 Known-Answer Tests and a golden model, with the full test history preserved for judges.

Impact. Post-quantum migration is mandatory and global, but today's cost structure favors those who can afford hyperscale hardware. A reproducible reference design delivering high-throughput, low-watt PQC on affordable, low-power FPGAs lowers the barrier for the long tail — edge gateways, industrial control, healthcare, and public-sector networks — and gives PolarFire a concrete PQC story. All RTL, drivers, tests, and build scripts will be open-source, so any team can rebuild it, extend it to ML-DSA, or port it to other PolarFire devices.
