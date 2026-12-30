# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# fpga/cluster-probe/flow/steps.tcl: the Libero steps of a probe. probe.sh appends it to the image's
# project setup and sets step, here and out. A step that fails ends the script, so the PROBE_STEP lines in
# the log show how far the build got. The extra reports may fail without ending it.
# After each step a PROBE_DISK line gives the free space and the project's size: the runner's disk is shared
# and small, and a build that fills it says nothing about the design.
proc ss_disk {at} {
  if {[catch {
    set free [lindex [split [exec df -h .] "\n"] end]
    set used [lindex [exec du -sh ./libero_prj] 0]
    puts "PROBE_DISK $at free=[lindex $free 3] libero_prj=$used"
  } r]} { puts "PROBE_DISK $at failed: $r" }
}
ss_disk start
puts "PROBE_STEP synthesize [clock format [clock seconds]]"
run_tool -name {SYNTHESIZE}
puts "PROBE_STEP synthesized [clock format [clock seconds]]"
ss_disk synthesized
if {$step eq "full"} {
  run_tool -name {PLACEROUTE}
  puts "PROBE_STEP routed [clock format [clock seconds]]"
  ss_disk routed
  run_tool -name {VERIFYTIMING}
  # Copied now: VERIFYTIMING deletes them when it runs again below.
  foreach f [glob -nocomplain ./libero_prj/designer/SsPcieTop/*multi_corner.xml ./libero_prj/designer/SsPcieTop/*coverage.xml] {
    file copy -force $f $out
  }
  puts "PROBE_STEP timed [clock format [clock seconds]]"
  ss_disk timed
  set ::env(SS_PROBE_OUT) $out
  foreach {tool script} {VERIFYTIMING paths.tcl VERIFYPOWER power.tcl} {
    if {[catch {run_tool -name $tool -script $here/$script} r]} { puts "PROBE_STEP $tool $script failed: $r" }
    ss_disk $script
  }
}
save_project
puts "PROBE_STEP finished [clock format [clock seconds]]"
