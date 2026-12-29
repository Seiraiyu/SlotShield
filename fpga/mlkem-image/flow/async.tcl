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
run_tool -name {VERIFYTIMING} -script {./flow/async_paths.tcl}
run_tool -name {EXPORTNETLIST}
run_tool -name {EXPORTSDF}
save_project
