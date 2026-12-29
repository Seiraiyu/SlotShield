# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# PF_PCIE_C0: the PCIe Gen2 x4 endpoint: BAR0 on the AXI master (env 2.B, design 1537) and the DMA
# on the AXI slave (ss 4, design 1670). Microchip's core, created at build time by Subaya's generated
# flow; only this configuration is committed, never its generated output (§10). VLNV and parameter
# names: fpga/pcie/CORES.md (core-probe builds 798, 800, 801; the slave's, 858 and 859). Every
# parameter not listed keeps its default.
#   UI_PCIE_0_CONTROLLER_ENABLED  Enabled -> Disabled, UI_PCIE_1_CONTROLLER_ENABLED
#     Disabled -> Enabled: the x4 link is on controller PCIE_1. PCIE_0 at x4 fails to
#     generate in 2.0.121 (core-probe builds 802-806); PCIE_1 at x4 Gen2 generates
#     (build 806), and DG0756's x4 Gen2 endpoint is on PCIE_1 too.
#   UI_PCIE_1_NUMBER_OF_LANES     x1 -> x4: the card is x4 (Proposal; edge connector, SCH 13)
#   UI_PCIE_1_LANE_RATE           Gen1 -> Gen2 (5.0 Gbps): the proposal's Gen2 x4
#   UI_PCIE_1_SLAVE_STATE_TABLE_0 Disabled -> Enabled: turns on the AXI slave (PCIESS_AXI_1_S_*) that
#     SsDmaTop bus-masters through; there is no separate enable (CORES.md "The AXI slave")
#   UI_PCIE_1_SLAVE_SIZE_TABLE_0  4 KB -> 4 GB: one window over the whole 32-bit AXI space
#   UI_PCIE_1_SLAVE_{SOURCE,TRANS}_ADDRESS_TABLE_0  0x0000: AXI address = host bus address, so a
#     descriptor's address is the address the DMA issues (design 1670 "Architecture")
#   UI_PCIE_1_CLASS_CODE          0x0000 -> 0x108000: encryption/decryption controller, other
#     (David, Q2398); vendor 0x11AA and device 0x1556 stay the core's defaults
#   UI_EXPOSE_PCIE_APBLINK_PORTS  false -> true: PF_PCIE's APB3 completer (APB_S_*), through which
#     SsPcieIrq unmasks and clears the bridge's INT_REQUEST[0] for each MSI (ss 6.B; CORES.md
#     "Interrupts"; parameter name from core-probe build 908)
#   UI_PCIE_1_INTERRUPTS          MSI1 (the default, stated because ss 6.B depends on it): one MSI
#     vector, driven from PCIE_1_INTERRUPT[0] (design 1765, "Out of scope": multiple vectors)
# Kept at their defaults (CORES.md): End Point, 100 MHz dedicated REFCLK, BAR0 64-bit
# prefetchable 4 KB (SsDmaRegs' window), BARs 1-5 disabled, slave tables 1-7 disabled.
create_and_configure_core -core_vlnv {Actel:SgCore:PF_PCIE:2.0.121} -component_name {PF_PCIE_C0} -params {\
  "UI_PCIE_0_CONTROLLER_ENABLED:Disabled" \
  "UI_PCIE_1_CONTROLLER_ENABLED:Enabled" \
  "UI_PCIE_1_NUMBER_OF_LANES:x4" \
  "UI_PCIE_1_LANE_RATE:Gen2 (5.0 Gbps)" \
  "UI_PCIE_1_SLAVE_STATE_TABLE_0:Enabled" \
  "UI_PCIE_1_SLAVE_SIZE_TABLE_0:4 GB" \
  "UI_PCIE_1_SLAVE_SOURCE_ADDRESS_TABLE_0:0x0000" \
  "UI_PCIE_1_SLAVE_TRANS_ADDRESS_TABLE_0:0x0000" \
  "UI_PCIE_1_CLASS_CODE:0x108000" \
  "UI_PCIE_1_INTERRUPTS:MSI1" \
  "UI_EXPOSE_PCIE_APBLINK_PORTS:true" \
}
