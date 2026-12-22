# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# Bisection trial for builds 802-805 (PF_PCIE_C0 generator failed at x4): removed once it is settled.
create_and_configure_core -core_vlnv {Actel:SgCore:PF_PCIE:2.0.121} -component_name {PF_PCIE_C0} -params {"UI_PCIE_0_CONTROLLER_ENABLED:Disabled" "UI_PCIE_1_CONTROLLER_ENABLED:Enabled" "UI_PCIE_1_NUMBER_OF_LANES:x4" "UI_PCIE_1_LANE_RATE:Gen2 (5.0 Gbps)"}
