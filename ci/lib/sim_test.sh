#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# ci/lib/sim_test.sh: tests ci/run's sim lane trace key (ss 2W, design 1748) against a stub
# suya. Nothing reaches Subaya: ci/run runs in a throwaway repo, with SUYA pointing at the stub.
#   sh ci/lib/sim_test.sh      prints ok/FAIL per case; exit 1 on any FAIL
# The throwaway repo gets the WORKING TREE's ci/ (committed there), so this runs before you commit.
# trace = false is Subaya's boolean (sim 8.C): ci/run passes it as --no-trace, CI_TRACE=on
# overrides it for one run, and ci/run refuses what Subaya refuses (catalogue.ts:169).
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
[ "${1:-}" = --json ] && shift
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
  *) echo "stub suya: unexpected call: $*" >&2; exit 9 ;;
esac
EOF
sed -i "s/STUBVER/$(cat "$ROOT/ci/suya.version")/" "$T/bin/suya"
chmod +x "$T/bin/suya"

export SUYA="$T/bin/suya" SUBAYA_PROJECT=360
unset CI_TRACE 2>/dev/null || true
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

if [ "$fails" -ne 0 ]; then echo "sim_test: $fails case(s) failed"; exit 1; fi
echo "sim_test: all cases passed"
