# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# fpga/mlkem-image/flow/async_paths.tcl: SmartTime commands, run by async.tcl through VERIFYTIMING.
# For each slow corner (setup) and the fast one (hold), with asynchronous pins no longer ending paths:
#   timing_<corner>.txt     the normal report, worst paths first: does anything miss 10 ns now?
#   violations_<corner>.txt every path with negative slack
#   coverage_<corner>.txt   checks with no constraint
#   paths_<corner>.txt      the paths of each group below, and the worst ten of each in full:
#     reset_to_dma    the engine's reset register into the DMA. Two kinds: through SsMlkemClrGate, the
#                     ordinary path that must be met, and in at a flop's ALn and out at its Q, which
#                     the gate makes harmless (rtl/mlkem/README.md, "The soft reset and the DMA")
#     engine_to_dma   the whole engine into the DMA
#     async_control   the reset register into the engine itself. It must show paths in at ALn and out at
#                     Q: if it doesn't, the option did nothing, and an empty list above proves nothing
#     usram_write     the uSRAMs' write clocks to anything: does SmartTime time a word read right after
#                     it was written?
#     lq_read, hio_read, seed_read, slot_read, fr_read, c2h_read, h2c_read
#                     read pointers through each combinationally read uSRAM, to see how much of the cycle
#                     is left after its R_DATA pins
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
    async_control {u_user/u_mlkem/rst_e_n_q*:*} {u_user/u_mlkem/*:D}
    usram_write   {*RAM64x12_IP:W_CLK}          {*}
    lq_read       {u_dma/u_c2h/lq_rp*:CLK}      {u_dma/*:*}
    hio_read      {u_user/u_mlkem/u_eng/u_hio/f_rd_q*:CLK}   {u_user/u_mlkem/u_keccak/*:D}
    seed_read     {u_user/u_mlkem/u_eng/*:CLK}  {u_user/u_mlkem/u_eng/u_words/u_seeds/*R_DATA*:D}
    slot_read     {u_user/u_mlkem/u_eng/*:CLK}  {u_user/u_mlkem/u_eng/u_pf/*R_DATA*:D}
    fr_read       {u_user/u_mlkem/u_eng/u_frame/f_rd_q*:CLK} {u_dma/*:*}
    c2h_read      {u_dma/u_c2h/u_infifo/rd_ptr*:CLK} {u_dma/u_c2h/u_infifo/mem*R_DATA*:D}
    h2c_read      {u_dma/u_h2c/u_rdbuf/rd_ptr*:CLK}  {u_dma/u_h2c/u_rdbuf/mem_last*R_DATA*:D}
  } {
    puts $f "== $name ($from -> $to)"
    puts $f [try "list $name $corner" "list_paths -analysis $how -format csv -from {$from} -to {$to}"]
    if {$corner eq "slow_lv_lt"} { try "set $name" "create_set -name {$name} -source {$from} -sink {$to}" }
    puts $f [try "expand $name $corner" "expand_path -set {$name} -analysis $how -format text -index {1 2 3 4 5 6 7 8 9 10}"]
  }
  close $f
}
close $log
