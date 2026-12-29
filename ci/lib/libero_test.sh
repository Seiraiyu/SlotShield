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
key=none; if [ "${1:-}" = --idempotency-key ]; then key=$2; shift 2; fi
[ "${1:-}" = --json ] && shift
case $1 in
  version) echo "suya 0.41.0 (stub)" ;;
  auth)    echo '{"item":{}}' ;;
  ci)      # The submit's exit code: the next line of $STUB/submit_rcs, 0 when there is none. suya ci run
           # submits, then polls: "7a" is Subaya accepting the submit and the poll failing with exit 7.
           rc=$(sed -n 1p "$STUB/submit_rcs" 2>/dev/null); sed -i 1d "$STUB/submit_rcs" 2>/dev/null
           case $rc in *a) touch "$STUB/ci_started"; rc=${rc%a} ;; esac
           if [ "${rc:-0}" -eq 16 ]; then # what suya 0.48.0 prints under --json
             jq -n --arg k "$key" '{error: {code: "outcome_unknown", message: "submit outcome unknown", details: {idempotency_key: $k}}}'
             echo "suya: submit outcome unknown" >&2; exit 16
           elif [ "${rc:-0}" -ne 0 ]; then echo "suya: stub error" >&2; exit "$rc"; fi
           touch "$STUB/ci_started"
           if [ -f "$STUB/ci_sleep" ]; then sleep "$(cat "$STUB/ci_sleep")"; fi
           cat "$STUB/suite.json" ;;
  build)
    case $2 in
      list)   # $STUB/list_fail: "before" or "after" the submit, the lookup fails (Subaya is down)
              when=before; [ -f "$STUB/ci_started" ] && when=after
              if grep -qx "$when" "$STUB/list_fail" 2>/dev/null; then echo "suya: stub outage" >&2; exit 7; fi
              if [ -f "$STUB/ci_started" ] && [ -f "$STUB/list_after.json" ]; then cat "$STUB/list_after.json"; else cat "$STUB/list.json"; fi ;;
      report) # $STUB/report_fail: the numbers of the report calls that fail, and the exit code (7: Subaya is down)
              n=$(cat "$STUB/report_n" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$STUB/report_n"
              if frc=$(grep "^$n " "$STUB/report_fail" 2>/dev/null); then echo "suya: stub outage" >&2; exit "${frc#* }"; fi
              if [ -f "$STUB/report.$n.json" ]; then cp "$STUB/report.$n.json" "$STUB/report.last"; fi
              cat "$STUB/report.last" ;;
      fetch)  out= kind=; while [ $# -gt 0 ]; do case $1 in --out) out=$2 ;; --kind) kind=$2 ;; esac; shift; done
              if [ "$kind" = log ] && [ -f "$STUB/log_fail" ]; then echo "suya: stub: no log today" >&2; exit 7; fi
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

export SUYA="$T/bin/suya" SUBAYA_PROJECT=360 CI_LIBERO_POLL=1 CI_LIBERO_WAIT=4 CI_SUBMIT_RETRY_WAIT=0 CI_LOG_RETRY_WAIT=0
unset SUBAYA_IDEMPOTENCY_KEY 2>/dev/null || true
fails=0

# stub state helpers
reset_stub() { CI_LIBERO_WAIT=4; rm -rf "$STUB"; mkdir -p "$STUB"; echo '{"data":[]}' > "$STUB/list.json"; }
suite() { # suite <job> <conclusion> <build id>
  printf '{"item":{"id":"s1","finished":true,"checks":[{"job_name":"%s","lane":"x","status":"completed","conclusion":"%s","run_id":"%s"}]}}\n' "$1" "$2" "$3" > "$STUB/suite.json"
}
report() { # report <n> <status> <timing> <files json> [<dir>]; its commit is $AT (a JSON value), else HEAD
  printf '{"item":{"id":"9","status":"%s","recipe":{"dir":"%s","commit":%s},"result":{"files":%s,"summary":{"timing":"%s","worst_slack_ns":1.5,"clock":"clk_50m"}}}}\n' \
    "$2" "${5:-fpga/t-gen}" "${AT:-\"$(git -C "$T/repo" rev-parse HEAD)\"}" "$4" "$3" > "$STUB/report.$1.json"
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

# No log: the report alone gives the verdict, so it stands, but the evidence is incomplete (exit 4)
reset_stub; suite t-gen success 901; report 1 succeeded met '["out/top.job"]'; touch "$STUB/log_fail"
expect "no log: a pass stands, with exit 4" 4 "t-gen: NO LOG, verdict pass"      -- t-gen
expect "no log: says how to get it"       4 "suya build fetch 901 --kind log --out" -- t-gen
reset_stub; suite t-gen success 903; report 1 succeeded failed '["out/top.job"]'; touch "$STUB/log_fail"
expect "no log: a fail stays exit 1"      1 "t-gen: FAIL, NO LOG"                -- t-gen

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
if grep -q 'ci run --job' "$STUB/calls"; then echo "FAIL busy seat still called suya ci run"; fails=$((fails + 1)); fi

reset_stub; echo 30 > "$STUB/ci_sleep"; echo '{}' > "$STUB/suite.json"
echo '{"data":[{"id":"907","status":"running"}]}' > "$STUB/list_after.json"
report 1 running none '[]'
expect "the wait cap exits 3 with the build id" 3 "ci/run --follow 907"          -- t-gen

reset_stub; report 1 running none '[]'; report 2 running none '[]'; report 3 succeeded met '["out/top.job"]'
expect "--follow waits, then judges"      0 "build 908 succeeded, pass"          -- --follow 908

# --follow passes only a build it can tie to a commit: the one Subaya records (recipe.commit), which
# must also be the one ci/run submitted, when a submit record says (PR #78 review, note 1).
commit_is() { # commit_is <name> <commit or null>: what the last result.json records
  got=$(jq -r '.commit' "$T/repo/ci/out/t-gen/result.json")
  if [ "$got" = "$2" ]; then echo "ok   $1"; else echo "FAIL $1: recorded $got, want $2"; fails=$((fails + 1)); fi
}
# 908 above had no submit record of its own (the last one is 907's).
commit_is "--follow without a submit record takes Subaya's recorded commit" "$(git -C "$T/repo" rev-parse HEAD)"
alone="at $(git -C "$T/repo" rev-parse HEAD), from Subaya alone: no submit record here"
if grep -qF "$alone" "$T/out.txt" && jq -r .detail "$T/repo/ci/out/t-gen/result.json" | grep -qF "$alone"; then echo "ok   and says so, in its line and in result.json"
else echo "FAIL a pass with no submit record doesn't say so"; fails=$((fails + 1)); fi
reset_stub; AT=null; report 1 succeeded met '["out/top.job"]'
expect "--follow of a build with no recorded commit is no pass" 1 "commit unverified: Subaya records none for build 921" -- --follow 921
commit_is "and it records commit null" null
reset_stub; AT='"00000000000000000000000000000000000000aa"'; report 1 succeeded met '["out/top.job"]'
expect "--follow of a commit we don't have is no pass" 1 "commit 00000000000000000000000000000000000000aa isn't in this checkout" -- --follow 922
unset AT
reset_stub; echo 30 > "$STUB/ci_sleep"; echo '{}' > "$STUB/suite.json"
echo '{"data":[{"id":"911","status":"running"}]}' > "$STUB/list_after.json"
report 1 running none '[]'
expect "exit 3 at commit A"               3 "ci/run --follow 911"                -- t-gen
A=$(git -C "$T/repo" rev-parse HEAD)
git -C "$T/repo" -c user.name=test -c user.email=test@invalid commit -q --allow-empty -m "test: B, checked out while 911 builds"
# A refusal must not erase the commit it rests on (PR #80 review, finding 1): every case below follows
# 911 again with nothing restored by hand, and none may pass until Subaya records A.
mismatch="but ci/run submitted it at $A" none="commit unverified: Subaya records none for build 911 (ci/run submitted it at $A)"
for n in 1 2; do
  reset_stub; report 1 succeeded met '["out/top.job"]'   # Subaya records B, but we submitted A
  expect "--follow of a build recorded at another commit is no pass, ask $n" 1 "$mismatch" -- --follow 911
done
for n in 1 2; do
  reset_stub; AT=null; report 1 succeeded met '["out/top.job"]'; unset AT
  expect "our submit record alone is no pass, ask $n" 1 "$none" -- --follow 911
done
reset_stub; report 1 succeeded met '["out/top.job"]'
expect "another commit after none is no pass" 1 "$mismatch" -- --follow 911
# Running the job again empties ci/out/t-gen, and here it is refused: 911's record must outlive that.
git -C "$T/repo" push -q origin HEAD:refs/heads/test   # else the refusal is about B not being pushed
reset_stub; echo '{"data":[{"id":"911","status":"running"}]}' > "$STUB/list.json"
expect "the job run again while 911 builds is refused" 2 "follow it with ci/run --follow 911" -- t-gen
reset_stub; report 1 succeeded met '["out/top.job"]'
expect "and 911 at another commit is still no pass" 1 "$mismatch" -- --follow 911

# A build submitted before ci/out/.builds existed has only its exit-3 result.json. The first --follow
# must keep that commit too, before its refusal rewrites the file.
rm -rf "$T/repo/ci/out/.builds"; mkdir -p "$T/repo/ci/out/t-gen"
jq -n --arg c "$A" '{run_id: "923", verdict: "running", commit: $c}' > "$T/repo/ci/out/t-gen/result.json"
for n in 1 2; do
  reset_stub; report 1 succeeded met '["out/top.job"]'
  expect "a build from before .builds keeps its commit, ask $n" 1 "$mismatch" -- --follow 923
done
jq -n --arg c "$A" '{run_id: "911", verdict: "running", commit: $c}' > "$T/repo/ci/out/t-gen/result.json"

# A damaged submit record is not "no record": it must refuse, and leave result.json alone.
kept=$(sha256sum "$T/repo/ci/out/t-gen/result.json"); mkdir -p "$T/repo/ci/out/.builds"
for bad in '{"run_id": "911", "job": "t-g' '{"run_id": "911", "job": "t-gen"}' ''; do
  printf '%s' "$bad" > "$T/repo/ci/out/.builds/911.json"
  reset_stub; report 1 succeeded met '["out/top.job"]'
  expect "a damaged submit record refuses: '$bad'" 2 "submit record ci/out/.builds/911.json is unreadable" -- --follow 911
done
if [ "$(sha256sum "$T/repo/ci/out/t-gen/result.json")" = "$kept" ]; then echo "ok   and result.json is left alone"
else echo "FAIL a damaged submit record rewrote result.json"; fails=$((fails + 1)); fi
rm "$T/repo/ci/out/.builds/911.json"

# When the record can't be written, no part of it may be left as the record.
mkdir -p "$T/badjq"; cat > "$T/badjq/jq" <<EOF
#!/bin/sh
case "\$*" in *'{run_id: \$id, job: \$job, commit: \$commit}'*) printf '{"run_id": '; exit 5 ;; esac
exec $(command -v jq) "\$@"
EOF
chmod +x "$T/badjq/jq"
git -C "$T/repo" push -q origin HEAD:refs/heads/test
reset_stub; echo 30 > "$STUB/ci_sleep"; echo '{}' > "$STUB/suite.json"
echo '{"data":[{"id":"924","status":"running"}]}' > "$STUB/list_after.json"; report 1 running none '[]'
oldpath=$PATH; PATH="$T/badjq:$PATH"
expect "a submit record that can't be written is said so" 3 "couldn't write the submit record of build 924" -- t-gen
PATH=$oldpath
if [ -z "$(find "$T/repo/ci/out/.builds" -name '924*')" ]; then echo "ok   and no part of it is left"
else echo "FAIL a failed write left $(ls "$T/repo/ci/out/.builds")"; fails=$((fails + 1)); fi
jq -n --arg c "$A" '{run_id: "911", verdict: "running", commit: $c}' > "$T/repo/ci/out/t-gen/result.json"

# A read of Subaya that fails says nothing about the build (finding 2). The report calls of one
# --follow: 1 the build, 2 its status, 3 its commit, 4 the judge's.
result_sum() { sha256sum "$T/repo/ci/out/t-gen/result.json"; }
kept=$(result_sum)
for n in 1 3; do
  reset_stub; AT="\"$A\""; report 1 succeeded met '["out/top.job"]'; unset AT; echo "$n 7" > "$STUB/report_fail"
  expect "a failed read (report call $n) is unknown, not a verdict" 1 "couldn't read build 911 from Subaya (suya exit 7)" -- --follow 911
  if [ "$(result_sum)" = "$kept" ]; then echo "ok   and it leaves result.json alone (call $n)"
  else echo "FAIL a failed read (call $n) rewrote result.json"; fails=$((fails + 1)); fi
done
reset_stub; AT="\"$A\""; report 1 succeeded met '["out/top.job"]'; unset AT; echo "4 7" > "$STUB/report_fail"
expect "a failed read in the judge is unknown" 1 "couldn't read build 911 from Subaya (suya exit 7)" -- --follow 911
reset_stub; echo "1 4" > "$STUB/report_fail"
expect "a build Subaya doesn't have is said so" 2 "no build 911 on Subaya" -- --follow 911
reset_stub; AT="\"$A\""; report 1 succeeded met '["out/top.job"]'; unset AT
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
expect "no newer build at the wait cap is unknown" 1 "Do not start a new run" -- t-gen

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
reset_stub; suite t-gen success 913; report 1 succeeded met '["out/top.job"]'; touch "$STUB/log_fail"
expect "a committed flow, but no log to check it: unknown" 4 "without the log ci/run can't check fpga/t-gen/flow/build.tcl" -- t-gen

reset_stub; sed 's#{./top.sv}#{./top2.sv}#' "$T/flow.log" > "$STUB/log.txt"; suite t-gen success 914; report 1 succeeded met '["out/top.job"]'
expect "a drifted flow fails"                1 "run ci/flow write t-gen"            -- t-gen

reset_stub; suite t-gen success 910; report 1 succeeded met '["out/top.job"]'
git -C "$T/repo" -c user.name=test -c user.email=test@invalid commit -q --allow-empty -m "test: unpushed"
expect "unpushed HEAD refuses"            2 "push it first"                      -- t-gen

# The submit's outcome (ss 2W.B). suya ci run submits and polls in one process, so whatever ends it
# without a finished suite may have left a build behind: ci/run asks again with its own key, or says unknown.
git -C "$T/repo" push -q -f origin HEAD:refs/heads/test
sent_key() { sed -n 's/^--idempotency-key \([^ ]*\) .*/\1/p' "$STUB/calls" | sort -u; }
ci_runs() { # ci_runs <name> <n> [<key>]: n `suya ci run` calls in all, every one with the same key (<key>, if given)
  all=$(grep -c 'ci run --job' "$STUB/calls" || true)
  keyed=$(grep -cE '^--idempotency-key [A-Za-z0-9_-]{6,120} --json ci run --job' "$STUB/calls" || true)
  keys=$(sent_key | grep -c . || true)
  if [ "$all" -eq "$2" ] && [ "$keyed" -eq "$2" ] && [ "$keys" -eq 1 ] && [ "${3:-$(sent_key)}" = "$(sent_key)" ]; then echo "ok   $1"
  else echo "FAIL $1: $all submit(s), $keyed with a key, $keys different key(s) (want $2, $2, 1)"; fails=$((fails + 1)); fi
}
unknown() { # unknown <name>: result.json says unknown, and the command printed has the key that was sent
  if [ "$(jq -r .status "$T/repo/ci/out/t-gen/result.json")" = unknown ] \
     && grep -qF -- ": SUBAYA_IDEMPOTENCY_KEY=$(sent_key) ci/run t-gen" "$T/out.txt"; then echo "ok   $1"
  else echo "FAIL $1"; sed 's/^/     | /' "$T/out.txt"; fails=$((fails + 1)); fi
}
# Nothing sleeps in these cases, so a longer wait cap costs no time. At 4 s a loaded machine could reach
# the cap between two submits, and ci/run then stops submitting.
submit_rcs() { reset_stub; CI_LIBERO_WAIT=30; printf '%s\n' "$@" > "$STUB/submit_rcs"; }

submit_rcs 16; cp "$T/flow.log" "$STUB/log.txt"; suite t-gen success 916; report 1 succeeded met '["out/top.job"]'
expect "exit 16, then the build: judged"     0 "timing met"                      -- t-gen
ci_runs "exit 16: one re-run, with the key"  2

submit_rcs 16 16 16 16
expect "exit 16 every time"                  1 "Do not start a new run"          -- t-gen
ci_runs "exit 16 every time: stops at 3"     3
unknown "exit 16 every time: unknown, with the key"

submit_rcs 7a; cp "$T/flow.log" "$STUB/log.txt"; suite t-gen success 917; report 1 succeeded met '["out/top.job"]'
expect "a poll lost with exit 7: asked again, judged" 0 "timing met"             -- t-gen
ci_runs "a lost poll: one re-run, with the key" 2

for x in 7a 6a; do
  submit_rcs $x $x $x; echo after > "$STUB/list_fail"
  expect "poll lost ($x), lookup fails: shows suya's reason" 1 "suya: stub error" -- t-gen
  ci_runs "poll lost ($x), lookup fails: 3 submits" 3
  unknown "poll lost ($x), lookup fails: unknown, with the key"
done

submit_rcs 4a
expect "poll lost with a 404: no re-run"     1 "suya: stub error"                -- t-gen
ci_runs "poll lost with a 404: 1 submit"     1
unknown "poll lost with a 404: unknown, with the key"

submit_rcs 7a 7a 7a; echo '{"data":[{"id":"918","status":"running"}]}' > "$STUB/list_after.json"; report 1 running none '[]'
expect "poll lost, build listed: followed"   3 "ci/run --follow 918"             -- t-gen

reset_stub; echo 30 > "$STUB/ci_sleep"; echo '{}' > "$STUB/suite.json"; echo after > "$STUB/list_fail"
expect "stopped at the wait cap, lookup fails" 1 "Do not start a new run"        -- t-gen
ci_runs "stopped at the wait cap: no re-run" 1
unknown "stopped at the wait cap: unknown, with the key"

# Before the submit the lookup failed, so ci/run can't tell an old build from its own.
reset_stub; echo 30 > "$STUB/ci_sleep"; echo '{}' > "$STUB/suite.json"; echo before > "$STUB/list_fail"
echo '{"data":[{"id":"800","status":"succeeded"}]}' > "$STUB/list_after.json"; cp "$T/flow.log" "$STUB/log.txt"; report 1 succeeded met '["out/top.job"]'
expect "an old build is never judged as ours" 1 "Do not start a new run"         -- t-gen
unknown "an old build is never judged as ours: unknown"

# A newer build that isn't at our commit is somebody else's: finished or running, it is never ours.
for at in '"0123456789abcdef0123456789abcdef01234567"' null; do for st in succeeded running; do
  submit_rcs 7a 7a 7a; cp "$T/flow.log" "$STUB/log.txt"
  echo '{"data":[{"id":"800","status":"succeeded"}]}' > "$STUB/list.json"
  echo '{"data":[{"id":"919","status":"'$st'"},{"id":"800","status":"succeeded"}]}' > "$STUB/list_after.json"
  AT=$at report 1 $st met '["out/top.job"]'
  expect "a newer $st build at commit $at isn't ours" 1 "Do not start a new run" -- t-gen
  unknown "a newer $st build at commit $at: unknown, with the key"
done; done

submit_rcs 7 6 7
export SUBAYA_IDEMPOTENCY_KEY=key-abc123
expect "recovery: exit 7 or 6 is still unknown" 1 ": SUBAYA_IDEMPOTENCY_KEY=key-abc123 ci/run t-gen" -- t-gen
ci_runs "recovery: every submit has the key" 3 key-abc123
reset_stub; printf '{"item":{"id":"s2","finished":true,"checks":[{"job_name":"t-gen","conclusion":"failure","summary":"Not in this commit: fpga/t-gen","run_id":null}]}}\n' > "$STUB/suite.json"
expect "recovery: a finished check with no build is a definite answer" 1 "Subaya started no build: check failure" -- t-gen
unset SUBAYA_IDEMPOTENCY_KEY

reset_stub; echo '{"item":{"id":"s3","finished":true,"checks":[],"error":"no such job"}}' > "$STUB/suite.json"
expect "a finished suite with no jobs is a definite answer" 1 "Subaya started no build: " -- t-gen

# ci/run itself is stopped while suya runs: the key must not be lost with it.
reset_stub; echo 30 > "$STUB/ci_sleep"; echo '{}' > "$STUB/suite.json"
( cd "$T/repo" && exec env CI_LIBERO_WAIT=30 sh ci/run t-gen ) > "$T/out.txt" 2>&1 & pid=$!
n=0; while [ ! -f "$STUB/ci_started" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
kill -TERM "$pid"; wait "$pid" 2>/dev/null || true
k=$(sent_key)
if [ -n "$k" ] && grep -qF -- ": SUBAYA_IDEMPOTENCY_KEY=$k ci/run t-gen" "$T/out.txt"; then echo "ok   ci/run interrupted: prints the key"
else echo "FAIL ci/run interrupted: prints the key"; sed 's/^/     | /' "$T/out.txt"; fails=$((fails + 1)); fi

if [ "$fails" -ne 0 ]; then echo "libero_test: $fails case(s) failed"; exit 1; fi
echo "libero_test: all cases passed"
