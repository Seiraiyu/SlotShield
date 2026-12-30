# fpga/cluster-probe

**A measurement, never an image** (ss 7.A, design 1828 "The first experiment"). N copies of today's ML-KEM engine in the real PCIe shell, to learn how big and how fast a nearly full device gets before ss 7 writes the cluster's RTL. Plan 7.D deletes this directory.

- `SsPcieUser.sv` hands packets to the engines in turn and takes the answers in the same turn. `SsProbeReg.sv` is its register stage.
- `flow/probe.sh` starts from `fpga/mlkem-image/flow/build.tcl` and changes the user block, the AXI clock's constraint (8.0 ns) and the last steps. The PLL still makes 100 MHz.
- `flow/probe_report.py` reads a build's archive and says what was measured.
- `flow/paths.tcl` adds two reports: `paths100.rpt`, the 100 worst paths per clock, and `pcie.rpt`, the paths out of and into the PCIe block.

**Reading a result.** The constraint is meant to be hard, so `failed` is as good a measurement as `met`:

| `PROBE_TIMING` | Meaning |
|---|---|
| `failed` | Fmax follows from the constraint and the worst slack |
| `met` | a lower bound: the design may be faster than we asked |
| `unknown`, or `PROBE_RESULT not a measurement` | nothing was measured |

**The result is the `PROBE_FMAX` line.** Synplify treats paths out of the PCIe block as half-cycle ones: in build 1062 its worst path had 4.0 ns, not 8.0. Such a path gives a lower Fmax than period − slack. The reader finds one by Libero's own minimum period for the path and prints `PROBE_PART_CYCLE`. In builds 1065 and 1069 Libero gave these paths a full cycle, so the line has only been tried on edited reports.

A green check on GitHub says only that the reports were packed. **None of these is a timing pass**, and none may be cited as evidence that an image meets timing.

**What the splitter stands for:** the wiring. One 64-bit stream register feeds every engine, every engine's 64-bit answer goes into one mux, and each engine has its own reset from its own deadline counter, so Synplify can't merge the resets.

**What it leaves out:** the second input and output banks, the job table, fault answers, the new BAR0 registers, and the overlapped engine's larger slot muxes. Extra engines stand in for that logic's area, not for its paths. The worst path of the real cluster can therefore be one that isn't here.
