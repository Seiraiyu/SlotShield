# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# PROBE ONLY (ss 4.A Task 2, design 1670): fpga/pcie/components/PF_PCIE_C0.tcl plus PF_PCIE's AXI
# slave and one address-translation window, so core-probe can show the configured slave ports.
# Nothing builds from this file; plan 4.B moves the settings into fpga/pcie/components.
# Parameter names: core-probe build 858 (coredefs.txt, PF_PCIE line). Any slave table set to
# Enabled turns on the PCIESS_AXI_1_S_* interface (the core's bus-interface condition).
#   UI_PCIE_1_SLAVE_STATE_TABLE_0         Disabled -> Enabled
#   UI_PCIE_1_SLAVE_SIZE_TABLE_0          4 KB -> 4 GB: one window over the whole 32-bit space
#   UI_PCIE_1_SLAVE_{SOURCE,TRANS}_ADDRESS_TABLE_0  0: AXI address = host bus address
#   UI_PCIE_1_CLASS_CODE                  0x0000 -> 0x108000 (encryption controller, Q2398)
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
}
