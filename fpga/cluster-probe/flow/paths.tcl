# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# fpga/cluster-probe/flow/paths.tcl: SmartTime commands (run by steps.tcl through VERIFYTIMING). The standard
# report lists five paths per clock; this one lists 100, to see whether other kinds of path follow close
# behind the worst. The same form as mlkem-image/flow/async_paths.tcl's, which ran in build 1049.
report -type timing -analysis max -format text -max_paths 100 -max_expanded_paths 5 $::env(SS_PROBE_OUT)/paths100.rpt

# pcie.rpt: every path out of the PCIe block and into it, worst first, and the worst ten of each in full.
# Synplify times the ones out of it over half a cycle (build 1062). The expanded paths show what Libero does:
# the clock edge at the top of "Data arrival time calculation" is 0.000 for a whole cycle, 4.000 for half.
# The commands are those of mlkem-image/flow/async_paths.tcl. One that fails is written down in the file.
proc ss_pcie {f what script} {
  puts $f "== $what"
  if {[catch {uplevel #0 $script} r]} { puts $f "FAILED: $r" } else { puts $f $r }
  flush $f
}
set ss_f [open $::env(SS_PROBE_OUT)/pcie.rpt w]
ss_pcie $ss_f "options" {set_options -max_opcond slow_lv_ht -limit_max_paths 2000}
foreach {ss_name ss_from ss_to} {pcie_out {u_pcie/*:*} {*} pcie_in {*} {u_pcie/*:*}} {
  ss_pcie $ss_f "$ss_name set" {create_set -name $ss_name -source $ss_from -sink $ss_to}
  ss_pcie $ss_f "$ss_name list" {list_paths -analysis max -format csv -from $ss_from -to $ss_to}
  ss_pcie $ss_f "$ss_name expanded" {expand_path -set $ss_name -analysis max -format text -index {1 2 3 4 5 6 7 8 9 10}}
}
close $ss_f
