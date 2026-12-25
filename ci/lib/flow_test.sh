#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# ci/lib/flow_test.sh: tests ci/flow (env 4.B, design 1711) on canned Libero build logs, in a
# throwaway repo, so nothing reaches Subaya and nothing in this checkout is written.
#   sh ci/lib/flow_test.sh      prints ok/FAIL per case; exit 1 on any FAIL
set -eu
ROOT=$(git rev-parse --show-toplevel)
T=$(mktemp -d "${TMPDIR:-/tmp}/flow-test.XXXXXX")
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/repo"
git -C "$ROOT" archive --format=tar HEAD | tar -x -C "$T/repo"
rm -rf "$T/repo/ci"; cp -R "$ROOT/ci" "$T/repo/ci"; rm -rf "$T/repo/ci/out"
git -C "$T/repo" init -q && git -C "$T/repo" add -A
git -C "$T/repo" -c user.name=test -c user.email=test@invalid commit -q -m "test: HEAD plus the working tree's ci/"
F="sh $T/repo/ci/flow"
fails=0
ok()   { echo "ok   $1"; }
bad()  { echo "FAIL $1"; fails=$((fails + 1)); }

# A bringup-like log: a commit generic, the runner's export path, the done marker, and lines
# outside the block that must never be copied.
cat > "$T/bringup.log" <<'EOF'
[runner] $ set -eu
[libero] commit generic: BUILD_COMMIT = 32'h861874e5 (commit 861874e5..., dirty 0)
[libero] build.tcl:
[libero]   new_project -location {./libero_prj} -name {SsBringupTop} -hdl {VERILOG} -family {PolarFire} -die {MPF300T} -package {FCG484} -speed {-1} -die_voltage {1.0} -part_range {EXT}
[libero]   source {./components/PF_INIT_MONITOR_C0.tcl}
[libero]   import_files -hdl_source {./SsBringupTop.sv}
[libero]   build_design_hierarchy
[libero]   configure_tool -name {SYNTHESIZE} -params {SYNPLIFY_OPTIONS:set_option -hdl_param -set BUILD_COMMIT 32'h861874e5}
[libero]   run_tool -name {SYNTHESIZE}
[libero]   export_prog_job -job_file_name {SsBringupTop} -export_dir {/home/runner/.subaya-runner/work/863/out} -bitstream_file_type {TRUSTED_FACILITY} -bitstream_file_components {FABRIC}
[libero]   save_project
[libero]   close [open {./.subaya_flow_done} w]
Info: a tool line after the block, never copied
EOF

out=$($F extract bringup --log "$T/bringup.log") || { bad "extract bringup exits 0"; out=; }
echo "$out" | grep -qF -- '-export_dir {./out}' && ok "export_dir becomes ./out" || bad "export_dir becomes ./out"
echo "$out" | grep -q 'subaya-runner' && bad "no runner path survives" || ok "no runner path survives"
echo "$out" | grep -q 'subaya_flow_done' && bad "the done marker is dropped" || ok "the done marker is dropped"
echo "$out" | grep -q 'never copied' && bad "lines outside the block are not copied" || ok "lines outside the block are not copied"
echo "$out" | grep -qF "set_option -hdl_param -set BUILD_COMMIT 32'h\$ss_commit\"" && ok "the commit generic reads SS_BUILD_COMMIT" || bad "the commit generic reads SS_BUILD_COMMIT"
echo "$out" | grep -q "861874e5" && bad "the baked-in commit is gone" || ok "the baked-in commit is gone"
echo "$out" | grep -q '^# SPDX-License-Identifier: Apache-2.0$' && ok "SPDX header" || bad "SPDX header"
echo "$out" | grep -q '^# Set SS_BUILD_COMMIT' && ok "the header explains SS_BUILD_COMMIT" || bad "the header explains SS_BUILD_COMMIT"

# keccak-core-like: sources copied into _shared/ on the runner are repo paths in the flow.
sed -e 's#{./SsBringupTop.sv}#{./_shared/rtl/keccak/SsKeccakCore.sv}#' \
    -e "/hdl_param/d" "$T/bringup.log" > "$T/keccak.log"
out=$($F extract libero-keccak-core --log "$T/keccak.log") || { bad "extract keccak exits 0"; out=; }
echo "$out" | grep -qF '{../../rtl/keccak/SsKeccakCore.sv}' && ok "_shared/ becomes ../../" || bad "_shared/ becomes ../../"
echo "$out" | grep -q 'SS_BUILD_COMMIT' && bad "no commit lines without a generic" || ok "no commit lines without a generic"

# Errors: exit 2, never a half-written flow.
echo "[runner] nothing here" > "$T/none.log"
rc=0; $F extract bringup --log "$T/none.log" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] && ok "a log with no block is an error" || bad "a log with no block is an error (exit $rc)"
cat "$T/bringup.log" "$T/bringup.log" > "$T/two.log"
rc=0; $F extract bringup --log "$T/two.log" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] && ok "two blocks are an error" || bad "two blocks are an error (exit $rc)"
sed "s/32'h861874e5}/x\"861874e5\"}/" "$T/bringup.log" > "$T/vhdl.log"
rc=0; $F extract bringup --log "$T/vhdl.log" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] && ok "an unknown commit form is an error" || bad "an unknown commit form is an error (exit $rc)"
rc=0; $F extract lint-sv --log "$T/bringup.log" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] && ok "a job not on the libero lane is refused" || bad "a job not on the libero lane is refused (exit $rc)"

# write, then check: same is 0, a changed generator output is 1 with a diff.
$F write bringup --log "$T/bringup.log" >/dev/null
[ -f "$T/repo/fpga/bringup/flow/build.tcl" ] && ok "write creates fpga/bringup/flow/build.tcl" || bad "write creates the flow"
rc=0; $F check bringup --log "$T/bringup.log" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 0 ] && ok "check: same flow is 0" || bad "check: same flow is 0 (exit $rc)"
sed 's#SsBringupTop.sv#SsBringupTop2.sv#' "$T/bringup.log" > "$T/drift.log"
rc=0; $F check bringup --log "$T/drift.log" > "$T/drift.out" 2>&1 || rc=$?
[ "$rc" -eq 1 ] && grep -q 'run ci/flow write bringup' "$T/drift.out" && ok "check: drift is 1 and says what to run" || bad "check: drift (exit $rc)"
git -C "$T/repo" add -A && git -C "$T/repo" -c user.name=test -c user.email=test@invalid commit -q -m "test: flow"
A=$(git -C "$T/repo" rev-parse HEAD)
rm "$T/repo/fpga/bringup/flow/build.tcl"
rc=0; $F check bringup --log "$T/bringup.log" --at "$A" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 0 ] && ok "check --at reads the commit's flow, not the work tree" || bad "check --at (exit $rc)"

if [ "$fails" -ne 0 ]; then echo "flow_test: $fails case(s) failed"; exit 1; fi
echo "flow_test: all cases passed"
