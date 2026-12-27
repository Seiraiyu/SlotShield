# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# PROBE ONLY (ss 4.C Task 9a): fpga/pcie-diag/components/PF_PCIE_C0.tcl plus the lane DRI ports
# and the controller APB link, so core-probe shows the configured PCIESS_LANE*_DRI_* and APB_S_*
# ports before the pcie-diag build uses them. Nothing builds from this file.
# Parameter names: PF_PCIE's core definition in Libero 2026.1 (UI_EXPOSE_LANE_DRI_PORTS,
# UI_EXPOSE_PCIE_APBLINK_PORTS: boolean, default 0); confirmed for 2.0.121 by this probe.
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
  "UI_EXPOSE_LANE_DRI_PORTS:true" \
  "UI_EXPOSE_PCIE_APBLINK_PORTS:true" \
}
