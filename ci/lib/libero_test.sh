#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# ci/lib/libero_test.sh: tests ci/run's Libero lanes (env 2, design 1537) against
# a stub suya. Nothing reaches Subaya or GitHub: ci/run runs in a throwaway repo
# whose origin is a local bare repo, with SUYA pointing at the stub below.
#   sh ci/lib/libero_test.sh      prints ok/FAIL per case; exit 1 on any FAIL
# The throwaway repo gets the WORKING TREE's ci/ (committed there), so this runs before you commit.
set -eu
ROOT=$(git rev-parse --show-toplevel)
T=$(mktemp -d "${TMPDIR:-/tmp}/libero-test.XXXXXX")
trap 'rm -rf "$T"' EXIT
STUB=$T/stub; mkdir -p "$STUB" "$T/bin"; export STUB

# ── the stub suya: canned answers from $STUB, every call logged to $STUB/calls ──
cat > "$T/bin/suya" <<'EOF'
#!/bin/sh
echo "$*" >> "$STUB/calls"
[ "${1:-}" = --idempotency-key ] && shift 2
[ "${1:-}" = --json ] && shift
case $1 in
  version) echo "suya 0.41.0 (stub)" ;;
  auth)    echo '{"item":{}}' ;;
  ci)      # the submit's exit code: the next line of $STUB/submit_rcs, 0 when there is none
           rc=$(sed -n 1p "$STUB/submit_rcs" 2>/dev/null); sed -i 1d "$STUB/submit_rcs" 2>/dev/null
           if [ "${rc:-0}" -eq 16 ]; then # what suya 0.48.0 prints under --json
             echo '{"error":{"code":"outcome_unknown","message":"submit outcome unknown","details":{"idempotency_key":"key-abc123"}}}'
             echo "suya: submit outcome unknown" >&2; exit 16
           elif [ "${rc:-0}" -ne 0 ]; then echo "suya: stub error" >&2; exit "$rc"; fi
           touch "$STUB/ci_started"
           if [ -f "$STUB/ci_sleep" ]; then sleep "$(cat "$STUB/ci_sleep")"; fi
           cat "$STUB/suite.json" ;;
  build)
    case $2 in
      list)   if [ -f "$STUB/ci_started" ] && [ -f "$STUB/list_after.json" ]; then cat "$STUB/list_after.json"; else cat "$STUB/list.json"; fi ;;
      report) n=$(cat "$STUB/report_n" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$STUB/report_n"
              if [ -f "$STUB/report.$n.json" ]; then cp "$STUB/report.$n.json" "$STUB/report.last"; fi
              cat "$STUB/report.last" ;;
      fetch)  out= kind=; while [ $# -gt 0 ]; do case $1 in --out) out=$2 ;; --kind) kind=$2 ;; esac; shift; done
              if [ "$kind" = log ] && [ -f "$STUB/log.txt" ]; then cp "$STUB/log.txt" "$out"; else echo "stub artifact" > "$out"; fi ;;
    esac ;;
  *) echo "stub suya: unexpected call: $*" >&2; exit 9 ;;
esac
EOF
# The stub claims the pinned version, so ci/run's minimum-version check passes whatever the pin.
sed -i "s/suya 0.41.0 (stub)/suya $(cat "$ROOT/ci/suya.version") (stub)/" "$T/bin/suya"
chmod +x "$T/bin/suya"

# ── the throwaway repo: HEAD plus the working tree's ci/, with two test jobs ──
# From git archive, not git clone: worker checkouts can be partial clones.
mkdir -p "$T/repo"
git -C "$ROOT" archive --format=tar HEAD | tar -x -C "$T/repo"
rm -rf "$T/repo/ci"; cp -R "$ROOT/ci" "$T/repo/ci"; rm -rf "$T/repo/ci/out"
git -C "$T/repo" init -q
cat >> "$T/repo/ci/jobs.toml" <<'EOF'

[job."t-gen"]
lane    = "libero"
sets    = ["manual"]
timeout = "2h"
app     = "t-gen"
path    = "fpga/t-gen"

[job."t-cmd"]
lane          = "libero-cmd"
sets          = ["manual"]
timeout       = "1h"
app           = "t-cmd"
path          = "fpga/t-cmd"
command       = "sh probe.sh"
artifact_glob = "out/probe.txt"

[job."t-gen-cmd"]
lane          = "libero-cmd"
sets          = ["manual"]
timeout       = "1h"
app           = "t-gen"
path          = "fpga/t-gen"
command       = "sh build.sh"
artifact_glob = "out/top.job"
EOF
git -C "$T/repo" add -A
git -C "$T/repo" -c user.name=test -c user.email=test@invalid commit -q -m "test: HEAD plus the working tree's ci/ and two test jobs"
git init -q --bare "$T/origin.git"
git -C "$T/repo" remote add origin "$T/origin.git"
git -C "$T/repo" push -q origin HEAD:refs/heads/test

export SUYA="$T/bin/suya" SUBAYA_PROJECT=360 CI_LIBERO_POLL=1 CI_LIBERO_WAIT=4 CI_SUBMIT_RETRY_WAIT=0
unset SUBAYA_IDEMPOTENCY_KEY 2>/dev/null || true
fails=0

# stub state helpers
reset_stub() { rm -rf "$STUB"; mkdir -p "$STUB"; echo '{"data":[]}' > "$STUB/list.json"; }
suite() { # suite <job> <conclusion> <build id>
  printf '{"item":{"id":"s1","finished":true,"checks":[{"job_name":"%s","lane":"x","status":"completed","conclusion":"%s","run_id":"%s"}]}}\n' "$1" "$2" "$3" > "$STUB/suite.json"
}
report() { # report <n> <status> <timing> <files json> [<dir>]
  printf '{"item":{"id":"9","status":"%s","recipe":{"dir":"%s"},"result":{"files":%s,"summary":{"timing":"%s","worst_slack_ns":1.5,"clock":"clk_50m"}}}}\n' \
    "$2" "${5:-fpga/t-gen}" "$4" "$3" > "$STUB/report.$1.json"
}
# expect <name> <exit> <pattern in ci/run's output> -- <ci/run args>
expect() {
  name=$1 want=$2 pat=$3; shift 4
  got=0; (cd "$T/repo" && sh ci/run "$@") > "$T/out.txt" 2>&1 || got=$?
  if [ "$got" -eq "$want" ] && grep -qF -- "$pat" "$T/out.txt"; then
    echo "ok   $name"
  else
    echo "FAIL $name: exit $got (want $want), pattern '$pat'"; sed 's/^/     | /' "$T/out.txt"; fails=$((fails + 1))
  fi
}

reset_stub; suite t-gen success 901; report 1 succeeded met '["out/top.job"]'
expect "timing met passes"                0 "timing met, worst slack 1.5 ns"     -- t-gen

reset_stub; suite t-gen failure 902; report 1 succeeded unknown '["out/top.job"]'
expect "timing unknown fails"             1 "only 'met' passes"                  -- t-gen

reset_stub; suite t-gen success 903; report 1 succeeded failed '["out/top.job"]'
expect "timing failed fails, even when the check says success" 1 "timing is 'failed'" -- t-gen

reset_stub; suite t-gen success 904; report 1 succeeded met '[]'
expect "no .job fails"                    1 "produced no artifact"               -- t-gen

reset_stub; suite t-gen failure 905; report 1 succeeded met '["out/top.job"]'
expect "check and report disagree fails"  1 "Subaya's check concluded 'failure'" -- t-gen

reset_stub; suite t-cmd success 906; report 1 succeeded none '["out/probe.txt"]' fpga/t-cmd
expect "libero-cmd needs no timing"       0 "artifact: out/probe.txt"            -- t-cmd

reset_stub; printf '{"item":{"id":"s2","finished":true,"checks":[{"job_name":"t-gen","conclusion":"failure","summary":"Not in this commit: fpga/t-gen","run_id":null}]}}\n' > "$STUB/suite.json"
expect "a check with no build reports its summary" 1 "check failure: Not in this commit: fpga/t-gen" -- t-gen

reset_stub; echo '{"data":[{"id":"900","status":"running"}]}' > "$STUB/list.json"
expect "a build in flight refuses"        2 "Libero build 900"                   -- t-gen
if grep -q '^--json ci run' "$STUB/calls"; then echo "FAIL busy seat still called suya ci run"; fails=$((fails + 1)); fi

reset_stub; echo 30 > "$STUB/ci_sleep"; echo '{}' > "$STUB/suite.json"
echo '{"data":[{"id":"907","status":"running"}]}' > "$STUB/list_after.json"
report 1 running none '[]'
expect "the wait cap exits 3 with the build id" 3 "ci/run --follow 907"          -- t-gen

reset_stub; report 1 running none '[]'; report 2 running none '[]'; report 3 succeeded met '["out/top.job"]'
expect "--follow waits, then judges"      0 "build 908 succeeded, pass"          -- --follow 908

# The record names the commit the build was submitted at, not the follower's HEAD.
# 908 above had no submit record of its own (the last one is 907's): commit null.
if [ "$(jq -r '.commit' "$T/repo/ci/out/t-gen/result.json")" != null ]; then
  echo "FAIL --follow without its submit record must record commit null"; fails=$((fails + 1))
else echo "ok   --follow without its submit record records commit null"; fi
reset_stub; echo 30 > "$STUB/ci_sleep"; echo '{}' > "$STUB/suite.json"
echo '{"data":[{"id":"911","status":"running"}]}' > "$STUB/list_after.json"
report 1 running none '[]'
expect "exit 3 at commit A"               3 "ci/run --follow 911"                -- t-gen
A=$(git -C "$T/repo" rev-parse HEAD)
git -C "$T/repo" -c user.name=test -c user.email=test@invalid commit -q --allow-empty -m "test: B, checked out while 911 builds"
reset_stub; report 1 succeeded met '["out/top.job"]'
expect "--follow from commit B"           0 "build 911 succeeded, pass"          -- --follow 911
got=$(jq -r '.commit' "$T/repo/ci/out/t-gen/result.json")
if [ "$got" = "$A" ]; then echo "ok   --follow records the submitted commit A, not HEAD B"
else echo "FAIL --follow recorded commit $got, want A $A"; fails=$((fails + 1)); fi

# Build 837: the build finished inside the cap but its check stayed queued (subaya-platform
# #1127), so suya ci run wrote nothing and nothing is in flight. The newer build is ours.
git -C "$T/repo" push -q -f origin HEAD:refs/heads/test   # commit B above is the tip again
reset_stub; echo 30 > "$STUB/ci_sleep"; echo '{}' > "$STUB/suite.json"
echo '{"data":[{"id":"800","status":"succeeded"}]}' > "$STUB/list.json"
echo '{"data":[{"id":"912","status":"failed"},{"id":"800","status":"succeeded"}]}' > "$STUB/list_after.json"
report 1 failed unknown '[]'
expect "a build that finished inside the cap is judged" 1 "build 912 failed" -- t-gen

reset_stub; echo 30 > "$STUB/ci_sleep"; echo '{}' > "$STUB/suite.json"
echo '{"data":[{"id":"800","status":"succeeded"}]}' > "$STUB/list.json"
expect "no newer build still reports none started" 1 "Subaya started no build" -- t-gen

reset_stub; report 1 succeeded met '["x"]' fpga/nowhere
expect "--follow refuses an unknown App"  2 "matches no Libero job"              -- --follow 909

# Two jobs on one App dir (bringup and bringup-flow, env 4.B): --follow judges a build as the
# job that submitted it (its result.json names the build), not the first job with that path.
reset_stub; echo 30 > "$STUB/ci_sleep"; echo '{}' > "$STUB/suite.json"
echo '{"data":[{"id":"915","status":"running"}]}' > "$STUB/list_after.json"
report 1 running none '[]'
expect "exit 3 for the second job on one App dir" 3 "ci/run --follow 915"       -- t-gen-cmd
reset_stub; report 1 succeeded none '["out/top.job"]'
expect "--follow judges it as the job that submitted it" 0 "artifact: out/top.job" -- --follow 915

# env 4.B: an App with a committed flow passes only while Subaya generates exactly that flow.
cat > "$T/flow.log" <<'EOF'
[libero] build.tcl:
[libero]   new_project -location {./libero_prj} -name {top} -hdl {VERILOG} -family {PolarFire} -die {MPF300T} -package {FCG484} -speed {-1} -die_voltage {1.0} -part_range {EXT}
[libero]   import_files -hdl_source {./top.sv}
[libero]   export_prog_job -job_file_name {top} -export_dir {/runner/work/1/out} -bitstream_file_type {TRUSTED_FACILITY} -bitstream_file_components {FABRIC}
[libero]   close [open {./.subaya_flow_done} w]
[libero] timing=met
EOF
mkdir -p "$T/repo/fpga/t-gen/flow"
(cd "$T/repo" && sh ci/flow extract t-gen --log "$T/flow.log") > "$T/repo/fpga/t-gen/flow/build.tcl"
git -C "$T/repo" add fpga/t-gen/flow/build.tcl
git -C "$T/repo" -c user.name=test -c user.email=test@invalid commit -q -m "test: t-gen's committed flow"
git -C "$T/repo" push -q -f origin HEAD:refs/heads/test

reset_stub; cp "$T/flow.log" "$STUB/log.txt"; suite t-gen success 913; report 1 succeeded met '["out/top.job"]'
expect "a committed flow that matches passes" 0 "fpga/t-gen/flow/build.tcl matches"  -- t-gen

reset_stub; sed 's#{./top.sv}#{./top2.sv}#' "$T/flow.log" > "$STUB/log.txt"; suite t-gen success 914; report 1 succeeded met '["out/top.job"]'
expect "a drifted flow fails"                1 "run ci/flow write t-gen"            -- t-gen

reset_stub; suite t-gen success 910; report 1 succeeded met '["out/top.job"]'
git -C "$T/repo" -c user.name=test -c user.email=test@invalid commit -q --allow-empty -m "test: unpushed"
expect "unpushed HEAD refuses"            2 "push it first"                      -- t-gen

# suya exit 16 (ss 2W.B): the build may exist, so the submit is re-run with the printed key.
git -C "$T/repo" push -q -f origin HEAD:refs/heads/test
ci_runs() { # ci_runs <name> <n> <with key>: n `suya ci run` calls in all, <with key> with the printed key
  all=$(grep -c 'ci run --job' "$STUB/calls" || true)
  keyed=$(grep -c '^--idempotency-key key-abc123 --json ci run --job' "$STUB/calls" || true)
  if [ "$all" -eq "$2" ] && [ "$keyed" -eq "$3" ]; then echo "ok   $1"
  else echo "FAIL $1: $all submit(s), $keyed with the key (want $2, $3)"; fails=$((fails + 1)); fi
}
reset_stub; echo 16 > "$STUB/submit_rcs"; cp "$T/flow.log" "$STUB/log.txt"; suite t-gen success 916; report 1 succeeded met '["out/top.job"]'
expect "exit 16, then the build: judged"     0 "timing met"                      -- t-gen
ci_runs "exit 16: one re-run, with the key"  2 1

reset_stub; printf '16\n16\n16\n16\n' > "$STUB/submit_rcs"
expect "exit 16 every time is unknown"       1 "SUBAYA_IDEMPOTENCY_KEY=key-abc123 ci/run t-gen" -- t-gen
ci_runs "exit 16 every time: stops at 3"     3 2

reset_stub; echo 7 > "$STUB/submit_rcs"
expect "exit 7 starts no build"              1 "Subaya started no build"         -- t-gen
ci_runs "exit 7: no re-run"                  1 0

reset_stub; printf '7\n6\n7\n' > "$STUB/submit_rcs"
export SUBAYA_IDEMPOTENCY_KEY=key-abc123
expect "recovery: exit 7 or 6 is still unknown" 1 "SUBAYA_IDEMPOTENCY_KEY=key-abc123 ci/run t-gen" -- t-gen
ci_runs "recovery: every submit has the key" 3 3
unset SUBAYA_IDEMPOTENCY_KEY

if [ "$fails" -ne 0 ]; then echo "libero_test: $fails case(s) failed"; exit 1; fi
echo "libero_test: all cases passed"
