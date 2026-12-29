# fpga/mlkem-image

The ss 5 image: the PCIe shell with one ML-KEM-768 engine behind the DMA (design 1738; plan 5.C). Register map: SSPC v3 (`rtl/dma/ssDmaPkg.sv`).

- `SsPcieUser.sv` is the only RTL here. The top level is the shared shell, `fpga/pcie/SsPcieTop.sv`.
- `components/` and `constraints/` are copies of `fpga/pcie`'s, because Subaya's generated flow reads them from the App's directory. Change them in `fpga/pcie` and copy: `bench-build` fails when they differ.
- Clock: the engine runs on the 100 MHz AXI clock. The gate is timing `met`.
- Build: `ci/run mlkem-image`. Run on the kit: `sw/bench/run-mlkem-kat.sh`.
