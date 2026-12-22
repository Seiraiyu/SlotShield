# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# Bisection trial for builds 802-805 (PF_PCIE_C0 generator failed at x4): removed once it is settled.
create_and_configure_core -core_vlnv {Actel:SgCore:PF_PCIE:2.0.121} -component_name {PF_PCIE_C0} -params {"UI_PCIE_0_NUMBER_OF_LANES:x2" "UI_PCIESS_LANE1_IS_USED:true"}
