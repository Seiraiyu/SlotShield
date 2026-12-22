# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# PF_INIT_MONITOR_C0: PolarFire's device-init monitor with default parameters
# (design 1537; env 2.B uses DEVICE_INIT_DONE and PCIE_INIT_DONE). Microchip's core,
# created at build time by Subaya's generated flow; only this configuration is committed, never its generated output (§10).
# Defaults enable calibration status for banks 0/1/2/4 only; never add 5/6/7,
# which FCG484 does not bond out.
# VLNV: from core-probe build 789 (Libero SoC 2026.1's vault on cox-fpga-1).
create_and_configure_core -core_vlnv {Actel:SgCore:PF_INIT_MONITOR:2.0.308} -component_name {PF_INIT_MONITOR_C0}
