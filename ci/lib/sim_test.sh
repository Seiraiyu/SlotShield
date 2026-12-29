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
case $1 in
  version) echo "suya STUBVER (stub)" ;;
  auth)    echo '{"item":{}}' ;;
  sim)
    case $2 in
      run)    echo '{"item":{"id":"77"}}' ;;
      report) printf '{"item":{"id":"77","status":"succeeded","tool_version":"%s","ran_digest":"sha256:stub","result":{"passed":1,"failed":0,"errored":0,"testcases":[]}}}\n' "$PIN" ;;
      fetch)  out= kind=; while [ $# -gt 0 ]; do case $1 in --out) out=$2 ;; --kind) kind=$2 ;; esac; shift; done
              if [ "$kind" = log ]; then echo "TB_RESULT tb=ss_smoke_tb test=count seed=1 checks=3 errors=0" > "$out"
              else echo "stub wave" > "$out"; fi ;;
      cancel) ;;
      *) echo "stub suya: unexpected call: $*" >&2; exit 9 ;;
    esac ;;
  host)
    case $2 in
      run)   echo '{"item":{"id":"77"}}' ;;
      fetch) while [ $# -gt 0 ]; do case $1 in -o) echo "REPO_CHECK name=t-host result=pass" > "$2" ;; esac; shift; done ;;
    esac ;;
  lint)    echo "lint run 77 submitted (1 file)" ;;
  *) echo "stub suya: unexpected call: $*" >&2; exit 9 ;;
esac
EOF
sed -i "s/STUBVER/$(cat "$ROOT/ci/suya.version")/" "$T/bin/suya"
chmod +x "$T/bin/suya"

export SUYA="$T/bin/suya" SUBAYA_PROJECT=360 CI_SUBMIT_RETRY_WAIT=0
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

if [ "$fails" -ne 0 ]; then echo "sim_test: $fails case(s) failed"; exit 1; fi
echo "sim_test: all cases passed"
