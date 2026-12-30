# fpga

Everything Libero SoC needs to turn `rtl/` into a bitstream for the Splash Kit's
MPF300T-1FCG484E, and to program it.

| Path | Holds |
|------|-------|
| `smoke/` | the Libero lane smoke design (`libero-smoke`, env 2) |
| `keccak-core/` | measurement-only top for one Keccak core (`libero-keccak-core`, ss 2.B): area and Fmax, never programmed |
| `bringup/` | the bring-up image (`SsBringupTop`): UART banner, count and echo, LEDs (env 2.A) |
| `pcie/` | `SsPcieTop`: PF_PCIE Gen2 x4 on PCIE_1 and its clocking cores, with ss 4's DMA (`rtl/dma`: BAR0 registers on the AXI master, bus-mastering through the AXI slave) and the loopback FIFO, regenerated at build time by the `pcie-regen` App. Core and pin facts: `pcie/CORES.md` (env 2.B, ss 4) |
| `pcie-diag/` | `SsPcieDiagTop`: `SsPcieTop` plus a UART status line (PERST#, TX PLL lock, PCIE_INIT_DONE, LTSSM), for diagnosing a link that doesn't come up. The `pcie-diag` App (ss 4.C, `pcie-diag/README.md`) |
| `core-probe/` | `libero-cmd` probe that reports the Libero install's cores, their configuration and device data (env 2.A/2.B) |
| `poly-synth/` | ss 3's polynomial units for Libero's 5.0 ns area and timing measurement (`libero-poly-synth`, plan 3.B); measured, never programmed |
| `mlkem-synth/` | ss 5: the engine alone at 5.0 ns for area and Fmax (App `mlkem-synth`, job `libero-mlkem-synth`, manual); measured, never programmed |
| `mlkem-image/` | the ss 5 image: `pcie/`'s shell `SsPcieTop` with one ML-KEM-768 engine behind the DMA, at 100 MHz (App and job `mlkem-image`, manual; plan 5.C). `bench-build` checks that its `components/` and `constraints/` equal `pcie/`'s |
| `cluster-probe/` | ss 7.A: N engines behind a throwaway splitter in the PCIe shell, for the area and Fmax of a nearly full device (jobs `cluster-probe-*`, manual). A measurement, never programmed; plan 7.D deletes it |
| `prog/` | the bench host: `uart-check`, which judges a Subaya bench run's UART capture (env 2.C), plus the diagnostics `fpexpress` (FlashPro Express wrapper) and `scan-chain.tcl`. See `docs/hw/bench-host-setup.md` |
| `<design>/` | Libero Tcl, IP generator configuration (`components/*.tcl`) and constraints for a design, added by the stage that needs them |

Rules:

- Builds run only through Subaya (`suya ci run --job <name>`, lanes `libero` and
  `libero-cmd` in `ci/jobs.toml`), on `cox-fpga-1`. They are in the `manual`
  set, never on public CI.
- **Microchip IP** (PF_PCIE, the DDR4 controller, PF_CCC) is committed as its
  generator configuration and regenerated at build time. Generated output is
  never committed (`.gitignore`). Each IP core gets a row in
  [`THIRD_PARTY.md`](../THIRD_PARTY.md) when its configuration lands.
- **Licence files and licence variables never enter the repo or a log.**
  Scripts must not print `LM_LICENSE_FILE` or similar.
- Timing counts as met only with a constrained clock. `unknown` is not a pass.
