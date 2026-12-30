#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# fpga/cluster-probe/flow/probe.sh: N engines in the real PCIe shell, for area and Fmax (ss 7.A).
#   sh _shared/fpga/cluster-probe/flow/probe.sh <engines> synth|full <time limit for Libero>, one unit only: 690m, not 11h30m
# Runs in the App directory fpga/mlkem-image on Subaya's runner, with the job's sources under _shared/.
# It takes the image's committed flow (flow/build.tcl) and changes four things, nothing else:
#   the user block    this directory's SsPcieUser with <engines> engines
#   the AXI clock     constrained at 125 MHz (8.0 ns). The PLL still makes 100 MHz: only the target is tight
#   the last steps    no programming files: this is never programmed
#   more reports      100 paths per clock, and a power estimate
# It exits 0 whenever it has packed the reports, also when Libero failed or the time ran out, because a
# failed build's artifact would be lost. So a green check says only that the archive exists. What was
# measured is probe_report.py's answer, read from the archive.
set -eu
N=$1 STEP=$2 LIMIT=$3
P=_shared/fpga/cluster-probe
O=$PWD/out/probe
mkdir -p "$O"
one() { [ "$(grep -cF -- "$2" "$1")" = 1 ] || { echo "probe.sh: '$2' isn't in $1 exactly once"; exit 1; }; }
disk() { echo "PROBE_DISK $1 free=$(df -h . | awk 'END { print $4 }') libero_prj=$(du -sh libero_prj 2>/dev/null | cut -f1)"; }

one $P/SsPcieUser.sv 'parameter int unsigned N_ENG = 9'
sed "s/N_ENG = 9/N_ENG = $N/" $P/SsPcieUser.sv > out/SsPcieUser.sv
one constraints/pcie.sdc '-multiply_by 2 -divide_by 1 '
sed 's/-multiply_by 2 -divide_by 1 /-multiply_by 5 -divide_by 2 /' constraints/pcie.sdc > out/pcie.sdc

one flow/build.tcl 'import_files -hdl_source {./SsPcieUser.sv}'
one flow/build.tcl 'import_files -sdc {./constraints/pcie.sdc}'
one flow/build.tcl 'run_tool -name {SYNTHESIZE}'
sed -e '/^run_tool -name {SYNTHESIZE}/,$d' -e 's|{\.\./\.\./|{./_shared/|' \
  -e 's|{\./constraints/pcie\.sdc}|{./out/pcie.sdc}|' \
  -e "s|^import_files -hdl_source {\./SsPcieUser\.sv}|import_files -hdl_source {./out/SsPcieUser.sv}\nimport_files -hdl_source {./$P/SsProbeReg.sv}|" \
  flow/build.tcl > out/probe.tcl
echo "set step {$STEP}; set here {$PWD/$P/flow}; set out {$O}" >> out/probe.tcl
cat $P/flow/steps.tcl >> out/probe.tcl

disk before-libero
date -u +"PROBE_START engines=$N step=$STEP %FT%TZ"
rc=0
timeout -k 60 "$LIMIT" libero SCRIPT:out/probe.tcl LOGFILE:out/libero.log || rc=$?    # 124: the time ran out
date -u +"PROBE_END rc=$rc %FT%TZ"
disk after-libero
grep -E '^PROBE_(STEP|DISK)' out/libero.log || echo "PROBE_STEP none"
grep -nE '^(Error|ERROR):' out/libero.log | grep -v libudev | head -20 || true

D=libero_prj/designer/SsPcieTop
find libero_prj/synthesis -maxdepth 1 \( -name 'SsPcieTop.v' -o -name 'SsPcieTop.vm' -o -name '*.srr' \) -exec cp {} "$O/" \;
for f in $D/*_resources.rpt $D/*_layout_log.log $D/*_routing_conflicts.rpt $D/*_glb_net_report.xml; do
  [ -e "$f" ] && cp "$f" "$O/"
done
cp out/libero.log out/probe.tcl out/pcie.sdc out/SsPcieUser.sv "$O/"
ls -l "$O"
tar czf out/probe.tar.gz -C out probe
disk packed
