# rtl

Synthesisable SlotShield product RTL, in SystemVerilog, and nothing else.

- One subdirectory per block (`rtl/keccak/`, `rtl/ntt/`, ...). Each is created
  by the stage that writes the block, and has the same name as the block's
  directory under `verif/`.
- Naming, ports and file layout follow the RTL rules in
  [`docs/coding-standard.md`](../docs/coding-standard.md). svlint enforces them
  with [`.svlint.toml`](../.svlint.toml), through Subaya's lint lane: job
  `lint-sv`, a required PR check.
- **No third-party RTL** (our commitment in Proposal §11; contest rules §8
  and §12 allow no copyrighted material without written permission). Microchip IP is generated from
  configuration under `fpga/` at build time, never copied in here.
- **Engine RTL is constant-time by construction:** no branch, FSM transition or
  memory address depends on secret data.
- No SystemVerilog interfaces: ports are plain signals. Interfaces belong to
  `verif/`.
- A change merges only when it is KAT-green on RyuSim + UVM (see
  [`CONTRIBUTING.md`](../CONTRIBUTING.md)).

Blocks: `keccak/` (ss 2, design 1630: the Keccak-f[1600] permutation and the SHA-3/SHAKE sponge), `poly/` (ss 3, design 1629: NTT and polynomial arithmetic), `dma/` (ss 4, design 1670: the scatter-gather DMA between PF_PCIE and the engine streams), `mlkem/` (ss 5, design 1738: the ML-KEM-768 engine; 5.A: the job format and the program), `cluster/` (ss 7.D, design 1828: eight of those engines behind one DMA).
