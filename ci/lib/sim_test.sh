#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# ci/lib/sim_test.sh: tests ci/run's sim lane trace key (ss 2W, design 1748) against a stub
# suya. Nothing reaches Subaya: ci/run runs in a throwaway repo, with SUYA pointing at the stub.
#   sh ci/lib/sim_test.sh      prints ok/FAIL per case; exit 1 on any FAIL
# The throwaway repo gets the WORKING TREE's ci/ (committed there), so this runs before you commit.
# trace = false is Subaya's boolean (sim 8.C): ci/run passes it as --no-trace, CI_TRACE=on
# overrides it for one run, and ci/run refuses what Subaya refuses (catalogue.ts:169).
# Also every lane's submit outcome (ss 2W.B): suya exit 16 (unknown: the run may exist) is re-run
# with ci/run's own idempotency key, a bounded number of times; exit 7 (refused) is not re-run.
# Also a log that can't be downloaded, or comes empty or cut off: asked for again, then reported.
set -eu
ROOT=$(git rev-parse --show-toplevel)
T=$(mktemp -d "${TMPDIR:-/tmp}/sim-test.XXXXXX")
trap 'rm -rf "$T"' EXIT
STUB=$T/stub; mkdir -p "$STUB" "$T/bin"; export STUB

# ── the throwaway repo: HEAD plus the working tree's ci/, with two test jobs ──
mkdir -p "$T/repo"
git -C "$ROOT" archive --format=tar HEAD | tar -x -C "$T/repo"
rm -rf "$T/repo/ci"; cp -R "$ROOT/ci" "$T/repo/ci"; rm -rf "$T/repo/ci/out"
cat >> "$T/repo/ci/jobs.toml" <<'EOF'

[job."t-sim"]
lane     = "sim"
sets     = ["manual"]
timeout  = "15m"
top      = "ss_smoke_tb"
tb       = "verif/smoke/tb/ss_smoke_tb.sv"
sources  = ["verif/common", "verif/smoke/SsSmokeCounter.sv"]
include  = ["verif/common"]
plusargs = ["+test=count"]

[job."t-lint"]
lane    = "lint"
sets    = ["manual"]
timeout = "15m"
files   = ["verif/smoke/SsSmokeCounter.sv"]

[job."t-host"]
lane    = "host"
sets    = ["manual"]
timeout = "15m"
command = "true"

[job."t-neg"]
lane       = "sim"
sets       = ["manual"]
timeout    = "15m"
top        = "ss_smoke_tb"
tb         = "verif/smoke/tb/ss_smoke_tb.sv"
sources    = ["verif/common", "verif/smoke/SsSmokeCounter.sv"]
include    = ["verif/common"]
plusargs   = ["+test=count"]
expect     = "fail"
expect_log = "the planted error"

[job."t-set-a"]
lane    = "host"
sets    = ["t-set"]
timeout = "15m"
command = "true"

[job."t-set-b"]
lane    = "host"
sets    = ["t-set"]
timeout = "15m"
command = "true"

[job."t-sim-notrace"]
lane     = "sim"
sets     = ["manual"]
timeout  = "15m"
trace    = false
top      = "ss_smoke_tb"
tb       = "verif/smoke/tb/ss_smoke_tb.sv"
sources  = ["verif/common", "verif/smoke/SsSmokeCounter.sv"]
include  = ["verif/common"]
plusargs = ["+test=count"]
EOF
git -C "$T/repo" init -q
git -C "$T/repo" add -A
git -C "$T/repo" -c user.name=test -c user.email=test@invalid commit -q -m "test: HEAD plus the working tree's ci/ and two sim jobs"
# The stub reports the throwaway repo's pin, so ci/run's version check passes whatever it is.
PIN=$(awk '/^\[tools\.ryusim\]/ { f = 1; next } /^\[/ { f = 0 }
           f && $1 == "version" { v = $3; gsub(/"/, "", v); print v; exit }' "$T/repo/.suya/toolchain.lock")
export PIN

# ── the stub suya: canned answers, every call logged to $STUB/calls ──
cat > "$T/bin/suya" <<'EOF'
#!/bin/sh
echo "$*" >> "$STUB/calls"
key=none; if [ "${1:-}" = --idempotency-key ]; then key=$2; shift 2; fi
[ "${1:-}" = --json ] && shift
# A submit takes its exit code from the next line of $STUB/submit_rcs (0 when there is none).
# 16 prints what suya 0.48.0 prints (cmd/suya/main.go, internal/cli/submit.go).
case "$1 ${2:-}" in "sim run"|"host run"|"lint --job")
  rc=$(sed -n 1p "$STUB/submit_rcs" 2>/dev/null); sed -i 1d "$STUB/submit_rcs" 2>/dev/null
  case ${rc:-0} in
    0)  ;;
    16) msg="submit outcome unknown: no answer from POST /v1/sim/runs within 3m2s (request r1, idempotency key $key)."
        hint="The job may have been created. Re-run with --idempotency-key $key to get it without starting a second one."
        case " $* " in *" --json "*)
          jq -n --arg m "$msg $hint" --arg k "$key" '{error: {code: "outcome_unknown", message: $m, details: {idempotency_key: $k}}}' ;; esac
        printf 'suya: %s\n%s\n' "$msg" "$hint" >&2; exit 16 ;;
    137) kill -KILL $$ ;;   # suya killed by a signal, saying nothing
    *)  echo "suya: stub error (request r1)" >&2; exit "$rc" ;;
  esac ;;
esac
# get_log <file> <the whole log>: a log download. The next line of $STUB/log_rcs says how it goes: an exit
# code (suya writes no file), "empty", "cut" (only the first 20 bytes arrive) or, when there is none, all of it.
get_log() {
  how=$(sed -n 1p "$STUB/log_rcs" 2>/dev/null); sed -i 1d "$STUB/log_rcs" 2>/dev/null
  case ${how:-ok} in
    ok)    printf '%s\n' "$2" > "$1" ;;
    empty) : > "$1" ;;
    cut)   printf '%.20s' "$2" > "$1" ;;
    *)     echo "suya: stub: no log today" >&2; exit "$how" ;;
  esac
}
case $1 in
  version) echo "suya STUBVER (stub)" ;;
  auth)    echo '{"item":{}}' ;;
  sim)
    case $2 in
      run)    echo '{"item":{"id":"77"}}' ;;
      report) if [ -f "$STUB/report.json" ]; then cat "$STUB/report.json"; exit; fi
              printf '{"item":{"id":"77","status":"succeeded","tool_version":"%s","ran_digest":"sha256:stub","log_tail":"RyuSim\\nTB_RESULT tb=ss_smoke_tb test=count seed=1 checks=3 errors=0\\n","result":{"passed":1,"failed":0,"errored":0,"testcases":[]}}}\n' "$PIN" ;;
      fetch)  out= kind=; while [ $# -gt 0 ]; do case $1 in --out) out=$2 ;; --kind) kind=$2 ;; esac; shift; done
              if [ "$kind" = log ]; then
                if [ -f "$STUB/log.txt" ]; then get_log "$out" "$(cat "$STUB/log.txt")"
                else get_log "$out" "TB_RESULT tb=ss_smoke_tb test=count seed=1 checks=3 errors=0"; fi
              else echo "stub wave" > "$out"; fi ;;
      cancel) ;;
      *) echo "stub suya: unexpected call: $*" >&2; exit 9 ;;
    esac ;;
  host)
    case $2 in
      run)   echo '{"item":{"id":"77"}}' ;;
      fetch) while [ $# -gt 0 ]; do case $1 in -o) get_log "$2" "$(cat "$STUB/log.txt" 2>/dev/null || echo "REPO_CHECK name=t-host result=pass")" ;; esac; shift; done ;;
    esac ;;
  lint)    echo "lint run 77 submitted (1 file)" ;;
  *) echo "stub suya: unexpected call: $*" >&2; exit 9 ;;
esac
EOF
sed -i "s/STUBVER/$(cat "$ROOT/ci/suya.version")/" "$T/bin/suya"
chmod +x "$T/bin/suya"

export SUYA="$T/bin/suya" SUBAYA_PROJECT=360 CI_SUBMIT_RETRY_WAIT=0 CI_LOG_RETRY_WAIT=0
unset CI_TRACE CI_SEED SUBAYA_IDEMPOTENCY_KEY 2>/dev/null || true
fails=0

reset_stub() { rm -rf "$STUB"; mkdir -p "$STUB"; }
pass() { echo "ok   $1"; }
flunk() { echo "FAIL $1"; fails=$((fails + 1)); }
# expect <name> <exit> <pattern in ci/run's output> -- <ci/run args>
expect() {
  name=$1 want=$2 pat=$3; shift 4
  got=0; (cd "$T/repo" && sh ci/run "$@") > "$T/out.txt" 2>&1 || got=$?
  if [ "$got" -eq "$want" ] && grep -qF -- "$pat" "$T/out.txt"; then pass "$name"
  else flunk "$name: exit $got (want $want), pattern '$pat'"; sed 's/^/     | /' "$T/out.txt"; fi
}
called()     { if grep -qF -- "$2" "$STUB/calls" 2>/dev/null; then pass "$1"; else flunk "$1: no suya call has '$2'"; fi; }
not_called() { if grep -qF -- "$2" "$STUB/calls" 2>/dev/null; then flunk "$1: a suya call has '$2'"; else pass "$1"; fi; }
result_is()  { # result_is <name> <job> <jq test on result.json>
  if jq -e "$3" "$T/repo/ci/out/$2/result.json" >/dev/null 2>&1; then pass "$1"
  else flunk "$1: result.json fails '$3'"; sed 's/^/     | /' "$T/repo/ci/out/$2/result.json" 2>/dev/null || true; fi
}
bad_job() { # bad_job <toml>: append one bad job to ci/jobs.toml and commit it
  printf '\n%s\n' "$1" >> "$T/repo/ci/jobs.toml"
  git -C "$T/repo" -c user.name=test -c user.email=test@invalid commit -q -am "test: a bad job"
}
undo() { git -C "$T/repo" reset -q --hard HEAD~1; }

# ── a job without the key: traced, as today ──
reset_stub
expect "a job without trace passes"            0 "sim run 77 succeeded, pass" -- t-sim
not_called "no key: no --no-trace"             "--no-trace"
called     "no key: the wave is fetched"       "--kind wave"
result_is  "no key: result.json trace true"    t-sim '.trace == true'
result_is  "result.json records ran_digest"    t-sim '.ran_digest == "sha256:stub"'

# ── trace = false: --no-trace, no wave ──
reset_stub
expect "trace = false passes"                  0 "sim run 77 succeeded, pass" -- t-sim-notrace
called     "trace = false: --no-trace"         "--no-trace"
not_called "trace = false: no wave fetch"      "--kind wave"
result_is  "trace = false: result.json trace false" t-sim-notrace '.trace == false'

# ── CI_TRACE=on turns it back on for one run ──
reset_stub
export CI_TRACE=on
expect "CI_TRACE=on passes"                    0 "sim run 77 succeeded, pass" -- t-sim-notrace
unset CI_TRACE
not_called "CI_TRACE=on: no --no-trace"        "--no-trace"
called     "CI_TRACE=on: the wave is fetched"  "--kind wave"
result_is  "CI_TRACE=on: result.json trace true" t-sim-notrace '.trace == true'

reset_stub
export CI_TRACE=yes
expect "CI_TRACE takes only 'on'"              2 "CI_TRACE='yes'" -- t-sim
unset CI_TRACE
not_called "CI_TRACE=yes: nothing submitted"   "sim run"

# ── what Subaya refuses, ci/run refuses first (exit 2, nothing submitted) ──
reset_stub
bad_job '[job."t-bad"]
lane  = "sim"
sets  = ["manual"]
trace = "off"'
expect "a quoted trace refuses"                2 "trace must be true or false" -- t-sim
not_called "quoted trace: nothing submitted"   "sim run"
undo

reset_stub
bad_job '[job."t-bad"]
lane    = "host"
sets    = ["manual"]
command = "true"
trace   = false'
expect "trace on a host job refuses"           2 "trace is only for lane = \"sim\" jobs" -- t-sim
undo

reset_stub
bad_job '[job."t-bad"]
lane        = "sim"
sets        = ["manual"]
trace       = false
trace_depth = "2"'
expect "trace = false with trace_depth refuses" 2 "trace = false with trace_depth" -- t-sim
undo

# ── the submit's outcome: exit 16 is re-run with the key, exit 7 is a refusal ──
# The stub's report has no host exit code and no svlint log, so t-host and t-lint end red (exit 1)
# after their run id: these cases check the submit only.
rcs() { reset_stub; printf '%s\n' "$@" > "$STUB/submit_rcs"; } # rcs <exit code>...: one per submit
sent_key() { sed -n 's/^--idempotency-key \([^ ]*\) .*/\1/p' "$STUB/calls" | sort -u; } # one line: one key on every keyed submit
submits() { # submits <name> <n> [<key>]: n submits in all, every one with the same key (<key>, if given)
  all=$(grep -cE '(sim run|host run|lint) --' "$STUB/calls" || true)
  keyed=$(grep -cE '^--idempotency-key [A-Za-z0-9_-]{6,120} (sim run|host run|lint) --' "$STUB/calls" || true)
  keys=$(sent_key | grep -c . || true)
  if [ "$all" -eq "$2" ] && [ "$keyed" -eq "$2" ] && [ "$keys" -eq 1 ] && [ "${3:-$(sent_key)}" = "$(sent_key)" ]; then pass "$1"
  else flunk "$1: $all submit(s), $keyed with a key, $keys different key(s) (want $2, $2, 1)"; sed 's/^/     | /' "$STUB/calls"; fi
}
prints() { # prints <name> <text>: ci/run's last output has <text>
  if grep -qF -- "$2" "$T/out.txt"; then pass "$1"; else flunk "$1: no '$2'"; sed 's/^/     | /' "$T/out.txt"; fi
}

reset_stub
expect "a submit that works"                     0 "sim run 77 succeeded, pass" -- t-sim
submits    "the first submit has ci/run's key"   1
first=$(sent_key)
reset_stub
expect "the same job again"                      0 "sim run 77 succeeded, pass" -- t-sim
if [ -n "$first" ] && [ "$(sent_key)" != "$first" ]; then pass "every ci/run makes a new key"
else flunk "every ci/run makes a new key: '$first', then '$(sent_key)'"; fi

rcs 16
expect "exit 16, then a run: passes"             0 "sim run 77 succeeded, pass" -- t-sim
submits    "exit 16: one re-run, with the key"   2

rcs 16 16 16 16
expect "exit 16 every time: fails"               1 "submit outcome unknown" -- t-sim
submits    "exit 16 every time: stops at 3"      3
prints     "exit 16 every time: prints the key it sent" ": SUBAYA_IDEMPOTENCY_KEY=$(sent_key) ci/run t-sim"
result_is  "exit 16 every time: status unknown"  t-sim '.status == "unknown" and .verdict == "fail" and (.detail | contains("'"$(sent_key)"'"))'

rcs 16 16 16
export CI_SEED=7 CI_TRACE=on
expect "the recovery command keeps CI_SEED and CI_TRACE" 1 ": CI_SEED=7 CI_TRACE=on SUBAYA_IDEMPOTENCY_KEY=" -- t-sim
unset CI_SEED CI_TRACE

for l in sim host lint; do for x in 7 6; do
  rcs $x
  expect "$l: exit $x is refused"                1 "Subaya refused the submit: suya: stub error" -- t-$l
  submits    "$l: exit $x: no re-run"            1
  result_is  "$l: exit $x: status refused"       t-$l '.status == "refused"'
done; done

# Killed by a signal, suya can't say whether Subaya took the submit.
for l in sim host lint; do
  rcs 137
  expect "$l: suya killed: unknown"              1 "submit outcome unknown (suya exit 137)" -- t-$l
  submits    "$l: suya killed: no re-run"        1
  prints     "$l: suya killed: prints the key"   ": SUBAYA_IDEMPOTENCY_KEY=$(sent_key) ci/run t-$l"
  result_is  "$l: suya killed: status unknown"   t-$l '.status == "unknown"'
done

rcs 16 7 6
expect "exit 7 or 6 after a 16 is still unknown" 1 "Do not start a new run" -- t-sim
submits    "exit 7 or 6 after a 16: keeps the key" 3
prints     "exit 7 or 6 after a 16: shows suya's reason" "suya: stub error"

# The recovery command: the key comes from the environment, so the run it names may exist from the start.
rcs 7 6 7
export SUBAYA_IDEMPOTENCY_KEY=key-abc123
expect "recovery: exit 7 or 6 is still unknown"  1 ": SUBAYA_IDEMPOTENCY_KEY=key-abc123 ci/run t-sim" -- t-sim
submits    "recovery: every submit has the key"  3 key-abc123
result_is  "recovery: status unknown"            t-sim '.status == "unknown" and (.detail | contains("key-abc123"))'
rcs 7
expect "recovery: exit 7, then the run: passes"  0 "sim run 77 succeeded, pass" -- t-sim
submits    "recovery: one re-run, with the key"  2 key-abc123
rcs 1
expect "recovery: a 4xx (the key's request differs) shows why" 1 "suya: stub error" -- t-sim
submits    "recovery: a 4xx: no re-run"          1 key-abc123
result_is  "recovery: a 4xx: status unknown"     t-sim '.status == "unknown"'
unset SUBAYA_IDEMPOTENCY_KEY

rcs 16
expect "host: exit 16, then a run id"            1 "host run 77" -- t-host
submits    "host: one re-run, with the key"      2

rcs 16
expect "lint: exit 16, then a run id"            1 "lint run 77 (1 file(s))" -- t-lint
submits    "lint: one re-run, with the key"      2

reset_stub
export SUBAYA_IDEMPOTENCY_KEY=key-abc123
expect "--set refuses one key for many jobs"     2 "one key names one submit" -- --set manual
unset SUBAYA_IDEMPOTENCY_KEY
not_called "--set with a key: nothing submitted" "sim run"

# ── the log download: asked for again, then reported, and never cited unseen ──
# A judge that needs the log says "unknown", not pass or fail; a verdict the report gives alone stands.
# Exit 4 is "judged as far as possible, but there is no log"; a job that failed keeps exit 1.
logs() { reset_stub; printf '%s\n' "$@" > "$STUB/log_rcs"; } # logs <how>...: one per download
fetches() { # fetches <name> <n>: how often the log was asked for
  n=$(grep -c 'fetch 77 --kind log' "$STUB/calls" || true)
  if [ "$n" -eq "$2" ]; then pass "$1"; else flunk "$1: $n log download(s), want $2"; fi
}
no_file() { if [ -e "$T/repo/ci/out/$2" ]; then flunk "$1: ci/out/$2 exists"; else pass "$1"; fi; }
sim_report() { # sim_report <status> <passed> <failed> <the log's last line>
  jq -n --arg s "$1" --arg v "$PIN" --argjson p "$2" --argjson f "$3" --arg t "first
$4
" '{item: {id: "77", status: $s, tool_version: $v, log_tail: $t,
       result: {passed: $p, failed: $f, errored: 0, testcases: []}}}' > "$STUB/report.json"
}
host_report() { # host_report <status> <exit code>
  jq -n --arg s "$1" --argjson c "$2" '{item: {id: "77", status: $s, result: {exit_code: $c}}}' > "$STUB/report.json"
}
lint_report() { # lint_report <status> <exit code>
  jq -n --arg s "$1" --argjson c "$2" --arg v "$(sed -n 's/^SVLINT_PIN=//p' "$ROOT/ci/run")" \
    '{item: {id: "77", status: $s, tool: "svlint", tool_version: $v, result: {exit_code: $c}}}' > "$STUB/report.json"
}

logs 7 7
expect "log: two failed downloads, then it comes: passes" 0 "sim run 77 succeeded, pass" -- t-sim
fetches   "log: asked for three times"           3
result_is "log: a hash and no log_error"         t-sim '(.log_sha256 | length) == 64 and .log_error == null'

logs 7 7 7 7 7
expect "log: never comes: exit 4, not a pass"    4 "sim run 77 succeeded, unknown" -- t-sim
fetches   "log: stops at 4 tries"                4
prints    "log: names the run and the reason"    "NO LOG for sim run 77 after 4 tries (suya exit 7: suya: stub: no log today)"
prints    "log: says how to get it"              "suya sim fetch 77 --kind log --out"
prints    "log: the last line says so"           "t-sim: NO LOG, verdict unknown"
result_is "log: recorded in result.json"         t-sim '.verdict == "unknown" and .log_sha256 == null and (.log_error | contains("suya exit 7")) and .run_id == "77"'

logs empty empty empty empty
expect "log: empty every time: exit 4"           4 "the log is empty" -- t-sim
result_is "log: empty: no hash"                  t-sim '.log_sha256 == null and (.log_error | contains("empty"))'

logs cut
expect "log: cut off once, then whole: passes"   0 "sim run 77 succeeded, pass" -- t-sim
fetches   "log: cut off once: asked twice"       2
logs cut cut cut cut
expect "log: cut off every time: exit 4"         4 "the log is cut off" -- t-sim
result_is "log: cut off: no hash to cite"        t-sim '.log_sha256 == null and (.log_error | contains("cut off"))'
no_file   "log: cut off: not left as log.txt"    t-sim/log.txt

logs 7 7 7 7; sim_report failed 0 1 bye
expect "log: Subaya says failed: the verdict stands, exit 1" 1 "sim run 77 failed, fail: status=failed" -- t-sim
prints    "log: failed: the last line has both"  "t-sim: FAIL, NO LOG"
result_is "log: failed: recorded"                t-sim '.verdict == "fail" and (.log_error | length) > 0'

logs 7 7 7 7; sim_report failed 0 1 bye
expect "log: an expected failure, but its text can't be looked for: exit 4" 4 "can't look for 'the planted error'" -- t-neg
logs 7 7 7 7; sim_report failed 0 1 bye
jq '.item.result.testcases = [{name: "t", status: "failed", message: "the planted error"}]' "$STUB/report.json" > "$STUB/r" && mv "$STUB/r" "$STUB/report.json"
expect "log: an expected failure seen in the report: exit 4, no pass" 4 "failed as expected ('the planted error')" -- t-neg
prints    "log: expected failure: verdict stands" "t-neg: NO LOG, verdict fail"
reset_stub; sim_report failed 0 1 "the planted error"; echo "the planted error" > "$STUB/log.txt"
expect "log: an expected failure with its log passes" 0 "t-neg: PASS" -- t-neg

logs 7 7 7 7; host_report succeeded 0
expect "log: host: no pass without its REPO_CHECK line: exit 4" 4 "host run 77 succeeded, unknown" -- t-host
prints    "log: host: says how to get it"        "suya host fetch 77 --kind log -o"
logs 7 7 7 7; host_report failed 1
expect "log: host: a failed run stays failed"    1 "t-host: FAIL, NO LOG" -- t-host
reset_stub; host_report succeeded 0
expect "log: host: with its log it passes"       0 "host run 77 succeeded, pass" -- t-host

logs 7 7 7 7; lint_report succeeded 0
expect "log: lint: exit 4"                       4 "lint run 77 succeeded, unknown" -- t-lint
prints    "log: lint: doesn't blame svlint"      "NO LOG for lint run 77"
logs 7 7 7 7; lint_report failed 1
expect "log: lint: a failed run stays failed"    1 "t-lint: FAIL, NO LOG" -- t-lint

reset_stub; host_report succeeded 0; echo "REPO_CHECK name=t-set-a result=pass
REPO_CHECK name=t-set-b result=pass" > "$STUB/log.txt"
expect "--set: every log there: passes"          0 "2 job(s) passed" -- --set t-set
echo 7 > "$STUB/log_rcs"; for i in 1 2 3; do echo 7 >> "$STUB/log_rcs"; done
expect "--set: one job without a log: exit 4"    4 "1 of 2 job(s) have no log" -- --set t-set
result_is "--set: the next job's record is clean" t-set-b '.verdict == "pass" and .log_error == null'

for j in t-sim t-neg; do # a run that never ended is a failure, expected or not
  logs 7 7 7 7; sim_report running 0 0 "still going"
  CI_WAIT=0; export CI_WAIT
  expect "log: $j timed out, no log: exit 1"     1 "$j: FAIL, NO LOG" -- $j
  unset CI_WAIT
done

rcs 7
expect "log: a refused submit has no log to miss" 1 "Subaya refused the submit" -- t-sim
result_is "log: refused: log_error null"         t-sim '.log_error == null'

if [ "$fails" -ne 0 ]; then echo "sim_test: $fails case(s) failed"; exit 1; fi
echo "sim_test: all cases passed"
