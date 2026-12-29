# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# fpga/mlkem-image/flow/async.tcl: the image's own flow, then two extra outputs (PR #84 review, finding 1;
# job mlkem-image-async). Nothing here changes a constraint or the layout: it runs after build.tcl's last step.
#   1. Timing with SmartTime's "break at asynchronous pins" off (async_paths.tcl). The normal reports
#      stop at a flop's reset pin, so a path that goes in at the pin and out at Q isn't in them.
#   2. The netlist after place and route, to see that SsMlkemClrGate is still there.
# Run it with flow/async.sh, from fpga/mlkem-image.
file mkdir $::env(SS_ASYNC_OUT)
source {./out/build.tcl}
# Keep the normal timing reports now: VERIFYTIMING deletes them when it runs again below.
foreach p {*multi_corner.xml *coverage.xml *has_violations options.txt} {
  foreach f [glob -nocomplain ./libero_prj/designer/SsPcieTop/$p] { file copy -force $f $::env(SS_ASYNC_OUT) }
}
# The netlist first: a crash in the timing step must not cost it.
# Neither may cost the timing either, so a failure is only printed; async.sh fails without a netlist.
foreach t {EXPORTNETLIST EXPORTSDF} {
  if {[catch {run_tool -name $t} r]} { puts "async.tcl: $t: $r" }
}
# A SmartTime command may crash (async_paths.tcl): start again after it, without that command.
proc paths_finished {} {
  if {![file exists $::env(SS_ASYNC_OUT)/async_paths.log]} { return 0 }
  set f [open $::env(SS_ASYNC_OUT)/async_paths.log r]
  set t [read $f]
  close $f
  return [regexp -line {^FINISHED$} $t]
}
for {set i 1} {$i <= 6 && ![paths_finished]} {incr i} {
  if {[catch {run_tool -name {VERIFYTIMING} -script {./flow/async_paths.tcl}} r]} { puts "async.tcl: timing session $i: $r" }
}
save_project
