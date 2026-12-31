#!/bin/bash
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# kit-session.sh: a session on the kit, from any box with suya (plan 7.E). It sends one bench run at a time, with a
# read-only preflight before each, and stops at the first thing that isn't a pass.
#   KIT_COMMIT=<40 hex> KIT_LOGS=<dir> kit-session.sh <step>...
# A step is one of
#   prog:<build>:<sha256 of its .job>          gate on the hash, take the card off the bus, program, find it again
#   drv:<build>:<seconds>:<mode>[:<word>...]   run-driver.sh <mode> with the driver, library and tool of KIT_COMMIT
#   vfio:<build>:<seconds>:<mode>[:<arg>...]   run-mlkem-kat.sh <mode>
#   pre:<build>                                the preflight alone
# KIT_COMMIT must be on a branch or tag of the repository: Subaya checks it out on bc2 (suya hw run --script-ref), and
# the root helper builds the driver from it. KIT_UNTIL=<HH:MM, UTC, today>: no step starts after that.
# KIT_LOGS/runs.txt gets a line for each run: step, run id, end time, sha256 of the log. A dropped connection is not
# a failed run: read `suya hw history` before anything is sent again. Its test is kit-session_test.sh.
set -u
export SUBAYA_PROJECT=360
SUYA=${SUYA:-suya}
C=${KIT_COMMIT:?} D=${KIT_LOGS:?}
UNTIL=${KIT_UNTIL:-23:59}
mkdir -p "$D"
case $C in *[!0-9a-f]*) echo "KIT_STOP: bad commit"; exit 2 ;; esac
[ ${#C} = 40 ] || { echo "KIT_STOP: bad commit"; exit 2; }

hw() { # hw <build> <flags>: one run, waited for
  b=$1
  shift
  "$SUYA" hw run --runner polarfire-bench-1 --board splash-a --build "$b" --script-ref "$C" --capture 'out/*' --wait "$@"
}
last() { "$SUYA" hw history | awk -F'\t' '$2 == "splash-a" { print $1; exit }'; }
stop() { echo "KIT_STOP at $1 $(date -u +%T)"; exit 1; }
keep() { # keep <name> <the newest run before this one>: the run's log
  r=$(last)
  if [ -z "$r" ] || [ "$r" = "$2" ]; then stop "$1: no new run in the history"; fi
  L=$D/run-$r-$1.log
  "$SUYA" hw logs "$r" > "$L" 2>&1
  echo "$1 run=$r $(date -u +%FT%TZ) log_sha256=$(sha256sum < "$L" | cut -d' ' -f1)" | tee -a "$D/runs.txt"
  grep -E '^(KIT_|SS[A-Z]*_RESULT)' "$L" | cut -c1-400
}
pass() { # pass <pattern>...: the log has a line for each
  for p in "$@"; do grep -Eq "$p" "$L" || return 1; done
}
guard() { echo ". sw/bench/kit-run.sh; grep . /proc/pressure/*; grep MemAv /proc/meminfo; echo BOOT \$(cat /proc/sys/kernel/random/boot_id); $1"; }

pre() { # pre <build> <name>
  was=$(last)
  hw "$1" --script-timeout 120 --script "$(guard kit_preflight)" > /dev/null 2>&1
  keep "pre-$2" "$was"
  sh "$(dirname "$0")/kit-ready.sh" < "$L" || stop "the preflight of $2"
  boot=$(sed -n 's/^BOOT //p' "$L")
  if [ -n "${BOOT:-}" ] && [ "$boot" != "$BOOT" ]; then stop "$2: bc2 has restarted"; fi
  BOOT=$boot
}

for s in "$@"; do
  IFS=: read -r kind b x y rest <<< "$s"
  name=$kind-$b${y:+-$y}${rest:+-${rest//:/-}}
  if [[ $(date -u +%H:%M) > $UNTIL ]]; then stop "$name: it is past $UNTIL"; fi
  echo "== $s"
  pre "$b" "$name"
  was=$(last)
  rc=0
  case $kind in
    pre) continue ;;
    prog)
      hw "$b" --program splash-a --pre-script-timeout 120 --script-timeout 420 \
        --pre-script "$(guard "kit_gate $x && kit_run remove 60 sh sw/bench/run-loopback.sh remove")" \
        --script "$(guard 'kit_run enum 300 sh sw/bench/run-mlkem-kat.sh enum')" > /dev/null 2>&1 || rc=$?
      keep "$name" "$was"
      pass "^KIT_GATE result=pass .*sha256=$x" '^KIT_RESULT step=enum result=pass' || rc=1 ;;
    drv)
      hw "$b" --script-timeout $((x + 180)) \
        --script "$(guard "kit_run $y $x sh sw/driver/run-driver.sh $y $C ${rest//:/ }")" > /dev/null 2>&1 || rc=$?
      keep "$name" "$was"
      pass "^KIT_RESULT step=$y result=pass .*kernel_bad=0" "^SSDRV_RESULT mode=$y result=pass .*dmar=0" || rc=1 ;;
    vfio)
      hw "$b" --script-timeout $((x + 180)) \
        --script "$(guard "kit_run kat-$y $x sh sw/bench/run-mlkem-kat.sh $y ${rest//:/ }")" > /dev/null 2>&1 || rc=$?
      keep "$name" "$was"
      pass "^KIT_RESULT step=kat-$y result=pass .*kernel_bad=0" '^SSBENCH_RESULT .*result=pass' || rc=1 ;;
    *) stop "$s: no such step" ;;
  esac
  [ "$rc" = 0 ] || stop "$name (run $r)"
done
echo "KIT_SESSION result=pass steps=$#"
