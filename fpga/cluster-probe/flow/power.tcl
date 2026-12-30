# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# fpga/cluster-probe/flow/power.tcl: SmartPower's estimate (run by steps.tcl through VERIFYPOWER). It has no
# activity from a simulation, so SmartPower assumes one, and the clock is the 125 MHz target, not the
# 100 MHz the PLL makes. Use it to compare two probes and to see which part leads, never as the card's power.
smartpower_report_power -powerunit "mW" -frequnit "MHz" -opcond "Typical" -opmode "Active" \
  -power_summary "TRUE" -rail_breakdown "TRUE" -type_breakdown "TRUE" -clock_breakdown "TRUE" \
  -thermal_summary "TRUE" -opcond_summary "TRUE" -clock_summary "TRUE" -annotation_coverage "TRUE" \
  -style "Text" $::env(SS_PROBE_OUT)/power.rpt
