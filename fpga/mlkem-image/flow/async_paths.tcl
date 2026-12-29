# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# fpga/mlkem-image/flow/async_paths.tcl: SmartTime commands, run by async.tcl through VERIFYTIMING.
# For each slow corner (setup) and the fast one (hold), with asynchronous pins no longer ending paths:
#   timing_<corner>.txt     the normal report, worst paths first: does anything miss 10 ns now?
#   violations_<corner>.txt every path with negative slack
#   coverage_<corner>.txt   checks with no constraint
#   paths_<corner>.txt      every path listed from the engine's reset register, and from the whole engine,
#                           into the DMA, and the worst ten in full
# A command that fails is written down as FAILED and the rest still run. Read the files for it:
# an empty list is evidence only when the pattern matched something.
set out $::env(SS_ASYNC_OUT)
set log [open $out/async_paths.log w]
proc try {what script} {
  global log
  if {[catch {uplevel 1 $script} r]} { puts $log "FAILED $what: $r"; set r "" } else { puts $log "ok $what" }
  flush $log
  return $r
}
foreach {corner how} {slow_lv_lt max slow_lv_ht max fast_hv_lt min} {
  try "options $corner" "set_options -${how}_opcond $corner -break_at_async no -enable_recovery_removal_checks yes -limit_max_paths 2000"
  try "timing $corner" "report -type timing -analysis $how -format text -max_paths 100 -max_expanded_paths 20 $out/timing_$corner.txt"
  try "violations $corner" "report -type violations -analysis $how -format text -max_paths 1000 -max_expanded_paths 20 $out/violations_$corner.txt"
  try "coverage $corner" "report -type constraints_coverage -analysis $how -format text $out/coverage_$corner.txt"
  set f [open $out/paths_$corner.txt w]
  foreach {name from to} {
    reset_to_dma  {u_user/u_mlkem/rst_e_n_q*:*} {u_dma/*:*}
    engine_to_dma {u_user/u_mlkem/*:*}          {u_dma/*:*}
  } {
    puts $f "== $name ($from -> $to)"
    puts $f [try "list $name $corner" "list_paths -analysis $how -format csv -from {$from} -to {$to}"]
    if {$corner eq "slow_lv_lt"} { try "set $name" "create_set -name {$name} -source {$from} -sink {$to}" }
    puts $f [try "expand $name $corner" "expand_path -set {$name} -analysis $how -format text -index {1 2 3 4 5 6 7 8 9 10}"]
  }
  close $f
}
close $log
