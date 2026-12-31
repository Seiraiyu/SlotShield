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
# a run is a number in $F/n and a log made from the script it was given
case $2 in
  history) n=$(cat "$F/n"); printf '%s\tsplash-a\n' "$n" ;;
  logs) cat "$F/log-$3" ;;
  run)
    echo "$*" >> "$F/calls"
    if [ -e "$F/dropped" ]; then exit 1; fi
    n=$(($(cat "$F/n") + 1))
    echo "$n" > "$F/n"
    {
      echo "BOOT $(cat "$F/boot")"
      case $* in
        *kit_preflight*) cat "$F/ready" ;;
        *kit_gate*) echo "KIT_GATE result=$(cat "$F/gate") jobs=1 sha256=$(printf '%064d' 7)"; echo "KIT_RESULT step=enum result=pass rc=0 kernel_bad=0" ;;
        *run-driver.sh*) a="$*"; m=${a##*run-driver.sh }; m=${m%% *}
          echo "SSDRV_RESULT mode=$m result=$(cat "$F/drv") x dmar=0"; echo "KIT_RESULT step=$m result=pass rc=0 kernel_bad=0" ;;
        *) echo "SSBENCH_RESULT mode=nist result=pass"; echo "KIT_RESULT step=kat-nist result=pass rc=0 kernel_bad=0" ;;
      esac
    } > "$F/log-$n" ;;
esac
EOS
chmod +x "$T/suya"
ready() {
  printf '%s\n' '/proc/pressure/cpu:some avg10=0.00 avg60=1.00 avg300=1.00 total=1' '/proc/pressure/memory:full avg10=0.00 avg60=0.00 avg300=0.00 total=1' \
    '/proc/pressure/io:full avg10=0.00 avg60=0.00 avg300=0.00 total=1' 'MemAvailable:   20000000 kB' "KIT_PRE result=$1" > "$T/ready"
}
reset() { echo 700 > "$T/n"; echo b1 > "$T/boot"; echo pass > "$T/gate"; echo pass > "$T/drv"; ready pass; rm -f "$T/calls" "$T/dropped"; rm -rf "$T/logs"; }
t() { # t <name> <exit status> <text in the output> <runs sent> <step>...
  n=$1 want=$2 text=$3 runs=$4
  shift 4
  rc=0
  F=$T SUYA=$T/suya KIT_COMMIT=${COMMIT:-$A} KIT_LOGS=$T/logs KIT_UNTIL=${UNTIL:-23:59} bash "$D/kit-session.sh" "$@" > "$T/out" 2>&1 || rc=$?
  got=$(cat "$T/calls" 2> /dev/null | wc -l | tr -d ' ')
  if [ "$rc" = "$want" ] && grep -qF -- "$text" "$T/out" && [ "$got" = "$runs" ]; then echo "ok   $n"
  else echo "FAIL $n: exit $rc, $got runs"; sed 's/^/     | /' "$T/out"; fails=$((fails + 1)); fi
}
reset; t "program, driver, VFIO: a preflight before each" 0 "KIT_SESSION result=pass steps=3" 6 "prog:1086:$J" drv:1086:300:einfo vfio:1086:300:nist
grep -q -- "--script-ref $A" "$T/calls" || { echo "FAIL no --script-ref"; fails=$((fails + 1)); }
[ "$(wc -l < "$T/logs/runs.txt")" = 6 ] || { echo "FAIL runs.txt"; fails=$((fails + 1)); }
reset; echo fail > "$T/drv"; t "a failed step stops the session" 1 "KIT_STOP at drv-1086-kat" 2 drv:1086:300:kat drv:1086:300:chains
reset; t "words go to run-driver.sh" 0 "steps=1" 2 drv:1086:600:eload:min=100000
grep -q "run-driver.sh eload $A min=100000" "$T/calls" || { echo "FAIL the words"; fails=$((fails + 1)); }
reset; echo fail > "$T/gate"; t "a bitstream with another hash stops it" 1 "KIT_STOP at prog-1086" 2 "prog:1086:$J" drv:1086:300:einfo
reset; ready fail; t "a preflight that fails: nothing more is sent" 1 "KIT_STOP at the preflight" 1 drv:1086:300:einfo
reset; : > "$T/dropped"; t "no new run in the history: an old log isn't read for it" 1 "no new run" 1 drv:1086:300:einfo
reset; UNTIL=00:00; [ "$(date -u +%H:%M)" = 00:00 ] || t "past the end of the slot" 1 "it is past 00:00" 0 drv:1086:300:einfo
UNTIL=23:59 COMMIT=abc; reset; t "a short commit" 2 "bad commit" 0 pre:1086
COMMIT=$A; reset; sed 's/> "\$F\/log-\$n" ;;/> "$F\/log-$n"; [ "$n" != 702 ] || echo b2 > "$F\/boot" ;;/' "$T/suya" > "$T/suya2" && mv "$T/suya2" "$T/suya" && chmod +x "$T/suya"
t "bc2 restarted between two steps" 1 "bc2 has restarted" 3 drv:1086:300:einfo drv:1086:300:kat
rm -rf "$T"
[ "$fails" = 0 ] || { echo "kit-session_test: $fails case(s) failed"; exit 1; }
echo "kit-session_test: every case passed"
