# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# fpga/mlkem-image/flow/async_paths.tcl: SmartTime commands, run by async.tcl through VERIFYTIMING.
# For each slow corner (setup) and the fast one (hold), with asynchronous pins no longer ending paths:
#   timing_<corner>.rpt     the normal report, worst paths first: does anything miss 10 ns now?
#   violations_<corner>.rpt every path with negative slack
#   paths_<corner>.rpt      the paths of each group below, and the worst ten of each in full:
#     reset_to_dma    the collector's reset register (rst_d_n_q) into the DMA. Two kinds: through SsMlkemClrGate,
#                     the ordinary path that must be met, and in at a flop's ALn and out at its Q, which
#                     the gate makes harmless (rtl/mlkem/README.md, "The soft reset and the DMA")
#     cluster_to_dma  the whole cluster into the DMA
#     async_control   each engine's own reset register (rst_e_n_q) into that engine. It must show paths in at ALn
#                     and out at Q: if it doesn't, the option did nothing, and an empty list proves nothing
#     gate_to_banks   each engine's own reset register into its banks, all engines together. Through the engine's
#                     SsMlkemClrGate the paths must be met. In at ALn and out at Q they may be late, but only to
#                     the address pins of the banks' RAMs (rtl/cluster/README.md, "What a late address can do")
#     gate_to_banks_<k>  the same for engine k alone. The report lists at most 2,000 paths of a group, so one engine
#                     with many could hide the others. The groups of engines the image doesn't have stay empty
#     usram_write     the uSRAMs' write clocks to anything: does SmartTime time a word read right after
#                     it was written?
#     seed_read, slot_read
#                     read addresses through the uSRAMs, to see how much of the cycle is left after R_DATA
#     lq_read, hio_read
#                     read pointers through the queues that are flops: C2H's, and each engine's hash input
#     c2h_read, h2c_read
#                     read clocks of the DMA FIFOs' LSRAMs to anything
# A command that fails is written down as FAILED and the rest still run. A command can also crash SmartTime:
# build 1040 lost everything to "report -type constraints_coverage -analysis max -format text", a segmentation
# fault. So each command is logged before it runs, and async.tcl starts this script again after a crash: it
# skips what already ran and writes CRASHED for the one that didn't come back. The coverage report is left
# out: Libero's own flow makes it (*_coverage.xml), and async.sh packs that one.
# The files are .rpt because Subaya's reports bundle keeps those even when a build fails.
# An empty list is evidence only when the pattern matched something: read the files.
set out $::env(SS_ASYNC_OUT)
set done {}
set last ""
if {[file exists $out/async_paths.log]} {
  set f [open $out/async_paths.log r]
  while {[gets $f line] >= 0} {
    if {[regexp {^start (.*)$} $line -> w]} { lappend done $w; set last $w }
    if {[regexp {^(ok|FAILED|CRASHED) } $line]} { set last "" }
  }
  close $f
}
set log [open $out/async_paths.log a]
if {$last ne ""} { puts $log "CRASHED $last"; flush $log }
# Settings and path sets live in the SmartTime session, so they are made again after a crash.
proc setup {what script} {
  global log
  if {[catch {uplevel #0 $script} r]} { puts $log "FAILED $what: $r"; flush $log }
}
# Runs a command once over all sessions, and appends what it returns to a file if one is named.
proc once {what script {file ""}} {
  global log done
  if {[lsearch -exact $done $what] >= 0} return
  puts $log "start $what"; flush $log
  if {[catch {uplevel #0 $script} r]} { puts $log "FAILED $what: $r"; flush $log; return }
  if {$file ne ""} { set f [open $file a]; puts $f $r; close $f }
  puts $log "ok $what"; flush $log
}
set wrap {u_user/u_cluster/l_eng*.l_on.u_eng}
set groups [subst -nocommands {
  reset_to_dma  {u_user/u_cluster/rst_d_n_q*:*} {u_dma/*:*}
  cluster_to_dma {u_user/u_cluster/*:*}       {u_dma/*:*}
  async_control {$wrap/rst_e_n_q*:*}          {$wrap/u_eng/*:D}
  gate_to_banks {$wrap/rst_e_n_q*:*}          {$wrap/u_banks/*:*}
  usram_write   {*RAM64x12_IP:W_CLK}          {*}
  lq_read       {u_dma/u_c2h/lq_rp*:CLK}      {u_dma/*:*}
  hio_read      {$wrap/u_eng/u_hio/f_rd_q*:CLK} {$wrap/u_keccak/*:D}
  seed_read     {$wrap/u_eng/*:CLK}           {$wrap/u_eng/u_words/u_seeds/*R_DATA*:D}
  slot_read     {$wrap/u_eng/*:CLK}           {$wrap/u_eng/u_pf/*R_DATA*:D}
  c2h_read      {u_dma/u_c2h/u_infifo/mem_*:*_CLK} {*}
  h2c_read      {u_dma/u_h2c/u_rdbuf/mem_*:*_CLK}  {*}
}]
for {set k 0} {$k < 8} {incr k} {
  lappend groups gate_to_banks_$k "u_user/u_cluster/l_eng*$k*.l_on.u_eng/rst_e_n_q*:*" "u_user/u_cluster/l_eng*$k*.l_on.u_eng/u_banks/*:*"
}
foreach {name from to} $groups { setup "set $name" "create_set -name {$name} -source {$from} -sink {$to}" }
foreach {corner how} {slow_lv_lt max slow_lv_ht max fast_hv_lt min} {
  setup "options $corner" "set_options -${how}_opcond $corner -break_at_async no -enable_recovery_removal_checks yes -limit_max_paths 2000"
  foreach {name from to} $groups {
    set p $out/paths_$corner.rpt
    once "head $name $corner" "set _ {== $name ($from -> $to)}" $p
    once "list $name $corner" "list_paths -analysis $how -format csv -from {$from} -to {$to}" $p
    once "expand $name $corner" "expand_path -set {$name} -analysis $how -format text -index {1 2 3 4 5 6 7 8 9 10}" $p
  }
  once "timing $corner" "report -type timing -analysis $how -format text -max_paths 100 -max_expanded_paths 20 $out/timing_$corner.rpt"
  once "violations $corner" "report -type violations -analysis $how -format text -max_paths 1000 -max_expanded_paths 20 $out/violations_$corner.rpt"
}
puts $log "FINISHED"
close $log
