# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# PROBE COPY of fpga/pcie-diag/components/PF_DRI_C0.tcl (ss 4.C Task 9a), so core-probe shows its configured ports.: Microchip's PF_DRI, an APB3 target with
# hardwired DRI links to transceiver lanes (DRI User Guide DS60001711H §3, §3.1). Only the four
# lanes PCIE_1 uses (XCVR_0 / Q0 lanes 0-3) get a link. Generated at build time from this file;
# nothing Microchip generates is committed. Parameter names and the version: core-probe build 908.
#   Q0_LANE0..Q0_LANE3   false -> true
create_and_configure_core -core_vlnv {Actel:SgCore:PF_DRI:1.1.104} -component_name {PF_DRI_C0} -params {\
  "Q0_LANE0:true" \
  "Q0_LANE1:true" \
  "Q0_LANE2:true" \
  "Q0_LANE3:true" \
}
