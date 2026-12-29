#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# fpga/mlkem-image/flow/async.sh: runs async.tcl, from fpga/mlkem-image, and packs its reports as
# out/async.tar.gz (job mlkem-image-async). It passes only when Libero finished, the normal timing is met,
# no SmartTime command failed and the post-layout netlist was written. It doesn't judge the paths: read them.
# On Subaya's runner the job's sources are under _shared/, so the flow reads them from there.
set -eu
O=$PWD/out/async
mkdir -p "$O"
if [ -d _shared/rtl ]; then
  sed 's|{\.\./\.\./|{./_shared/|' flow/build.tcl > out/build.tcl
else
  cp flow/build.tcl out/build.tcl
fi
SS_ASYNC_OUT=$O libero SCRIPT:flow/async.tcl LOGFILE:out/libero.log
grep -q 'Timing constraints have been met' out/libero.log || { echo "async.sh: the normal timing is not met"; exit 1; }
cat "$O/async_paths.log"
D=libero_prj/designer/SsPcieTop
cp $D/*_ba.v "$O/"
cp $D/*timing_multi_corner.xml $D/*coverage.xml $D/options.txt "$O/"
find libero_prj/synthesis -maxdepth 1 -name '*.v' -exec cp {} "$O/" \;
cp libero_prj/synthesis/*.srr "$O/"
ls -l "$O"
tar czf out/async.tar.gz -C out async
if grep '^FAILED' "$O/async_paths.log"; then echo "async.sh: a SmartTime command failed"; exit 1; fi
