# fpga/mlkem-image

The engine image: the PCIe shell with eight ML-KEM-768 engines behind the DMA (design 1828; plan 7.D). Until 7.D it had one (design 1738; plan 5.C). Register map: SSPC v4 with the ENG_* registers (`rtl/dma/ssDmaPkg.sv`).

- `SsPcieUser.sv` is the only RTL here. The top level is the shared shell, `fpga/pcie/SsPcieTop.sv`.
- `components/` and `constraints/` are copies of `fpga/pcie`'s, because Subaya's generated flow reads them from the App's directory. Change them in `fpga/pcie` and copy: `bench-build` fails when they differ.
- `N_ENG` in `SsPcieUser.sv` is the number of engines, 1 to 8.
- Clock: the engines run on the 100 MHz AXI clock. The gate is timing `met`.
- Build: `ci/run mlkem-image`. Run on the kit: `sw/bench/run-mlkem-kat.sh`.
- Reset trace: `flow/clr_trace.py` on `mlkem-image-async`'s netlist, and once more with `--open <k>` and with `--free`, which must fail.
- **The one-engine image is proven on the kit** (build 1050, plan 5.D): programmed in run 518, then every NIST case, two error cases, 100,000 chains and 8,000 soft resets in runs 520 to 528 (`docs/hw/runs/hw-505-528.md`).
- **The eight-engine image is proven on the kit** (build 1086, plan 7.E): programmed in run 749, then every NIST case, 200,000
  chains through the driver and 20,000 through VFIO, load, latency and resets (`docs/hw/runs/hw-748-818.md`).
