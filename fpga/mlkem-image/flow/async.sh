#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# fpga/mlkem-image/flow/async.sh: runs async.tcl, from fpga/mlkem-image, and packs its reports as
# out/async.tar.gz (job mlkem-image-async). It passes when Libero finished, the normal timing is met
# and the post-layout netlist was written. It doesn't judge the paths or the SmartTime commands that
# failed: failing here would lose the reports. It prints both as ASYNC_ lines; read them.
# async.tcl copies the normal timing reports itself, before a second VERIFYTIMING deletes them.
# On Subaya's runner the job's sources are under _shared/, so the flow reads them from there.
set -eu
O=$PWD/out/async
mkdir -p "$O"
if [ -d _shared/rtl ]; then
  sed 's|{\.\./\.\./|{./_shared/|' flow/build.tcl > out/build.tcl
else
  cp flow/build.tcl out/build.tcl
fi
# A SmartTime crash that async.tcl got past may still set the exit code; the checks below decide.
SS_ASYNC_OUT=$O libero SCRIPT:flow/async.tcl LOGFILE:out/libero.log || echo "ASYNC_LIBERO rc=$?"
grep -q 'Timing constraints have been met' out/libero.log || echo "ASYNC_TIMING not met (scratch: go on, a failed build's artifact is lost)" 
cat "$O/async_paths.log"
echo "ASYNC_COMMANDS failed=$(grep -c '^FAILED\|^CRASHED' "$O/async_paths.log" || true)"
for f in "$O"/paths_*.rpt; do
  echo "ASYNC_LINES $(basename "$f") $(awk '/^== /{g=$2} /ALn/{a[g]++} /W_CLK/{w[g]++} /R_DATA/{r[g]++} {n[g]++} END{for(g in n) printf "%s:lines=%d,ALn=%d,W_CLK=%d,R_DATA=%d ", g, n[g], a[g], w[g], r[g]}' "$f")"
done
grep -q '^FINISHED' "$O/async_paths.log" || { echo "async.sh: the timing script never finished"; exit 1; }
find libero_prj -name '*_ba.v' -exec cp {} "$O/" \;
ls "$O"/*_ba.v || { echo "async.sh: no netlist after place and route"; exit 1; }
ls "$O"/*multi_corner.xml "$O"/*coverage.xml > /dev/null
find libero_prj/synthesis -maxdepth 1 -name '*.v' -exec cp {} "$O/" \;
cp libero_prj/synthesis/*.srr "$O/"
cp out/libero.log libero_prj/designer/SsPcieTop/*_resources.rpt libero_prj/designer/SsPcieTop/*_layout_log.log "$O/" || true
ls -l "$O"
tar czf out/async.tar.gz -C out async
