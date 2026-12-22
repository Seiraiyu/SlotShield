# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# scan-chain.tcl -- prove the bench programming chain without programming anything.
#
# Opens (or creates) a FlashPro Express job project from a .job file, pings the
# embedded FlashPro5 and scans the JTAG chain, which reads the FPGA's IDCODE.
# It never calls run_selected_actions, so the device is not touched.
#
#   fpga/prog/fpexpress script:fpga/prog/scan-chain.tcl \
#     SCRIPT_ARGS:"<file.job> <project dir> [programmer]"
#
# The Splash Kit's embedded FlashPro5 on bc2 is E2008FAH8W (the default).

if {[llength $argv] < 2} {
  puts "usage: scan-chain.tcl <file.job> <project dir> \[programmer\]"
  exit 2
}
set job  [lindex $argv 0]
set dir  [lindex $argv 1]
set prg  [expr {[llength $argv] > 2 ? [lindex $argv 2] : "E2008FAH8W"}]
set name [file rootname [file tail $job]]
set pro  [file join $dir $name "$name.pro"]

file mkdir $dir
if {[file exists $pro]} {
  open_project -project $pro
} else {
  create_job_project -job_project_location $dir -job_file $job -overwrite 1
}
refresh_prg_list
# get_connected_programmers returns {name type} pairs, e.g. {E2008FAH8W FP5}
puts "PROGRAMMERS: [get_connected_programmers]"
ping_prg -name $prg
scan_chain_prg -name $prg
puts "SCAN-CHAIN-PASSED $prg"
