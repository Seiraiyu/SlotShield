# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# fpga/cluster-probe/flow/paths.tcl: SmartTime commands (run by steps.tcl through VERIFYTIMING). The standard
# report lists five paths per clock; this one lists 100, to see whether other kinds of path follow close
# behind the worst. The same form as mlkem-image/flow/async_paths.tcl's, which ran in build 1049.
report -type timing -analysis max -format text -max_paths 100 -max_expanded_paths 5 $::env(SS_PROBE_OUT)/paths100.rpt
