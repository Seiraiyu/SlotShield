#!/bin/bash
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# kit-session_test.sh: kit-session.sh against a fake suya (plan 7.E). Run by ci/host/bench-build.sh.
set -u
D=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/ks-test.XXXXXX") || exit 1
fails=0
A=0123456789abcdef0123456789abcdef01234567
J=$(printf '%064d' 7)
cat > "$T/suya" <<'EOS'
#!/bin/bash
# a run is a number in $F/n and a log made from the script it was given. $F/<knob> files change what happens
log() { # log <number> <arguments>
  n=$1 a=$2
  {
    grep -o 'echo KIT_TOKEN [0-9a-f]*' <<< "$a" | sed 's/^echo //'
    [ -e "$F/noboot" ] || echo "BOOT $(cat "$F/boot")"
    case $a in
      *kit_preflight*) cat "$F/ready" ;;
      *kit_gate*) echo "KIT_GATE result=$(cat "$F/gate") jobs=1 sha256=$(printf '%064d' "$(cat "$F/gatehash" 2> /dev/null || echo 7)")"; echo "KIT_RESULT step=enum result=pass rc=0 kernel_bad=0" ;;
      *run-driver.sh*) m=${a##*run-driver.sh }; m=${m%% *}
        echo "SSDRV_RESULT mode=$m result=$(cat "$F/drv") x dmar=0"; echo "KIT_RESULT step=$m result=pass rc=0 kernel_bad=0" ;;
      *) m=${a##*run-mlkem-kat.sh }; m=${m%% *}
        echo "SSBENCH_RESULT mode=$m result=pass"; echo "KIT_RESULT step=kat-$m result=pass rc=0 kernel_bad=0" ;;
    esac
  } > "$F/log-$n"
}
case $2 in
  history) [ -e "$F/nohistory" ] || { printf '9999\tstub-0\n'; seq "$(cat "$F/n")" -1 695 | sed 's/$/\tsplash-a/'; } ;;
  logs) cat "$F/log-$3" ;;
  run)
    echo "$*" >> "$F/calls"
    n=$(($(cat "$F/n") + 1))
    if [ -e "$F/refused" ] || [ "$(cat "$F/refused-at" 2> /dev/null)" = "$(wc -l < "$F/calls")" ]; then echo "refused: the lease is taken" >&2; : > "$F/was-refused"
    else log "$n" "$*"; echo "$n" > "$F/n"; n=$((n + 1)); fi
    if [ -e "$F/other" ]; then # somebody else's run of the same step, newer than ours, and it passed
      log "$n" "$(sed 's/KIT_TOKEN [0-9a-f]*/KIT_TOKEN 00ff00ff00ff00ff00ff00ff/g' <<< "$*")"; echo "$n" > "$F/n"
    fi
    if [ -e "$F/slow" ]; then echo $(($(cat "$F/now") + $(cat "$F/slow"))) > "$F/now"; fi
    if [ -e "$F/was-refused" ]; then exit 7; fi
    if [ "$(cat "$F/dropped-at" 2> /dev/null)" = "$(wc -l < "$F/calls")" ]; then exit 1; fi
    if [ -e "$F/dropped" ]; then exit 1; fi
    if [ -e "$F/reboot" ] && [ "$(wc -l < "$F/calls")" = 2 ]; then echo b2 > "$F/boot"; fi ;;
esac
EOS
chmod +x "$T/suya"
# the clock: 2027-01-31 23:50:00 UTC, or $F/now
mkdir "$T/bin"
cat > "$T/bin/date" <<'EOS'
#!/bin/sh
if [ "$*" = "-u +%s" ]; then cat "$F/now"; else PATH=${PATH#*:} exec date "$@"; fi
EOS
chmod +x "$T/bin/date"
ready() {
  printf '%s\n' '/proc/pressure/cpu:some avg10=0.00 avg60=1.00 avg300=1.00 total=1' '/proc/pressure/memory:full avg10=0.00 avg60=0.00 avg300=0.00 total=1' \
    '/proc/pressure/io:full avg10=0.00 avg60=0.00 avg300=0.00 total=1' 'MemAvailable:   20000000 kB' "KIT_PRE result=$1" > "$T/ready"
}
reset() { echo 700 > "$T/n"; echo b1 > "$T/boot"; echo pass > "$T/gate"; echo pass > "$T/drv"; ready pass; 
  date -u -d 2027-01-31T23:50 +%s > "$T/now"
  rm -f "$T"/{calls,dropped,dropped-at,refused,refused-at,was-refused,gatehash,other,nohistory,noboot,slow,reboot}; rm -rf "$T/logs"; }
t() { # t <name> <exit status> <text in the output> <runs sent> <step>...
  n=$1 want=$2 text=$3 runs=$4
  shift 4
  rc=0
  F=$T SUYA=$T/suya KIT_COMMIT=${COMMIT:-$A} KIT_LOGS=$T/logs KIT_UNTIL=${UNTIL-2027-02-01T09:00} KIT_BOOT=${KBOOT-b1} PATH=$T/bin:$PATH bash "$D/kit-session.sh" "$@" > "$T/out" 2>&1 || rc=$?
  got=$(cat "$T/calls" 2> /dev/null | wc -l | tr -d ' ')
  if [ "$rc" = "$want" ] && grep -qF -- "$text" "$T/out" && [ "$got" = "$runs" ]; then echo "ok   $n"
  else echo "FAIL $n: exit $rc, $got runs"; sed 's/^/     | /' "$T/out"; fails=$((fails + 1)); fi
}
reset; t "program, driver, VFIO: a preflight before each" 0 "KIT_SESSION result=pass steps=3" 6 "prog:1086:$J" drv:1086:300:einfo vfio:1086:300:nist
grep -q -- "--script-ref $A" "$T/calls" || { echo "FAIL no --script-ref"; fails=$((fails + 1)); }
[ "$(grep -o 'KIT_TOKEN [0-9a-f]\{24\}' "$T/calls" | sort -u | wc -l)" = 6 ] || { echo "FAIL a token of its own for each run"; fails=$((fails + 1)); }
K=$(sed -n "s/^KERNEL='\(.*\)'\$/\1/p" "$D/kit-session.sh")
grep -qF "$K; kit_preflight" "$T/calls" && sh -c "$K" 2> /dev/null | grep -Eq "^KERNEL $(uname -r) .*preempt=" || { echo "FAIL the preflight prints the kernel's version and its preemption setting"; fails=$((fails + 1)); }
[ "$(wc -l < "$T/logs/runs.txt")" = 6 ] || { echo "FAIL runs.txt"; fails=$((fails + 1)); }
reset; echo fail > "$T/drv"; t "a failed step stops the session" 1 "KIT_STOP at drv-1086-kat" 2 drv:1086:300:kat drv:1086:300:chains
reset; t "words go to run-driver.sh" 0 "steps=1" 2 drv:1086:600:eload:min=100000
grep -q "run-driver.sh eload $A min=100000" "$T/calls" || { echo "FAIL the words"; fails=$((fails + 1)); }
reset; echo fail > "$T/gate"; t "a bitstream with another hash stops it" 1 "KIT_STOP at prog-1086" 2 "prog:1086:$J" drv:1086:300:einfo
reset; echo 8 > "$T/gatehash"; t "a gate that passes another file than the one asked for" 1 "KIT_STOP at prog-1086" 2 "prog:1086:$J" drv:1086:300:einfo
reset; echo 2 > "$T/dropped-at"; t "a step whose log says pass, but suya didn't end well" 1 "KIT_STOP at drv-1086-einfo (run 702, suya exit 1)" 2 drv:1086:300:einfo pre:1086
printf '#!/bin/sh\necho " 11 11 11 11 11 11 11 11 11 11 11 11"\n' > "$T/bin/od"; chmod +x "$T/bin/od"
reset; echo 2 > "$T/refused-at"; t "only a run newer than the last one before it is ours, whatever its token" 1 "suya exit 7, and no run in the history has our token" 2 drv:1086:300:einfo
rm "$T/bin/od"
reset; ready fail; t "a preflight that fails: nothing more is sent" 1 "KIT_STOP at the preflight" 1 drv:1086:300:einfo
reset; : > "$T/refused"; t "a refused run: an old log isn't read for it" 1 "suya exit 7, and no run in the history has our token" 1 drv:1086:300:einfo
grep -q "the lease is taken" "$T/logs"/hw-*.txt || { echo "FAIL what suya printed is kept"; fails=$((fails + 1)); }
reset; : > "$T/other"; t "somebody else's newer run isn't taken for ours" 0 "steps=1" 2 drv:1086:300:einfo
grep -q "^pre-drv-1086-einfo run=701 " "$T/logs/runs.txt" && grep -q "^drv-1086-einfo run=703 " "$T/logs/runs.txt" || { echo "FAIL our runs are 701 and 703"; cat "$T/logs/runs.txt"; fails=$((fails + 1)); }
reset; : > "$T/other"; : > "$T/refused"; t "nor when ours was refused" 1 "no run in the history has our token" 1 drv:1086:300:einfo
reset; : > "$T/nohistory"; t "no history: nothing is sent" 1 "the history can't be read" 0 drv:1086:300:einfo
reset; : > "$T/dropped"; t "a preflight whose run failed, though its log says pass" 1 "suya exit 1" 1 drv:1086:300:einfo
reset; : > "$T/noboot"; t "a log without a boot id" 1 "has no boot id" 1 drv:1086:300:einfo
reset; echo b0 > "$T/boot"; t "bc2 has restarted since the known id" 1 "bc2 has restarted: b0, not b1" 1 drv:1086:300:einfo
reset; KBOOT=; t "no known boot id" 2 "KIT_BOOT must be" 0 drv:1086:300:einfo
KBOOT=b1; t "the first call names it" 0 "steps=1" 1 pre:1086
KBOOT=; t "a later one with the same logs needn't" 0 "steps=1" 2 pre:1086
KBOOT=b1
reset; UNTIL=2027-02-01T00:00; t "a step ends by the end of the slot, past midnight here" 0 "steps=1" 2 drv:1086:300:einfo
reset; t "one that may run past it isn't started" 1 "it may take 601 s, and the slot ends in 600 s" 0 drv:1086:301:einfo
reset; echo 200 > "$T/slow"; t "a preflight that waited: the step isn't started" 1 "it may take 480 s, and the slot ends in 400 s" 1 drv:1086:300:einfo
reset; UNTIL=2027-01-31T23:49; t "past the end of the slot" 1 "the slot ends in -60 s" 0 pre:1086
reset; UNTIL=2027-02-01T00:09; t "programming needs 20 minutes" 1 "it may take 1200 s" 0 "prog:1086:$J"
reset; UNTIL=23:59; t "a slot's end without its date" 2 "KIT_UNTIL must be" 0 pre:1086
reset; UNTIL=; t "no slot's end" 2 "KIT_UNTIL must be" 0 pre:1086
UNTIL=2027-02-01T09:00; reset; t "a step without its limit" 1 "no such step" 0 drv:1086:einfo
reset; t "a step without its mode" 1 "no such step" 0 drv:1086:300
reset; t "a wrong step later in the list: nothing is sent" 1 "no such step" 0 pre:1086 "vfio:1086:300:"
reset; t "a step the shell on bc2 would read as more" 1 "no such step" 0 'drv:1086:300:kat;reboot'
COMMIT=abc; reset; t "a short commit" 2 "bad commit" 0 pre:1086
COMMIT=$A; reset; : > "$T/reboot"; t "bc2 restarted between two steps" 1 "bc2 has restarted" 3 drv:1086:300:einfo drv:1086:300:kat
rm -rf "$T"
[ "$fails" = 0 ] || { echo "kit-session_test: $fails case(s) failed"; exit 1; }
echo "kit-session_test: every case passed"
