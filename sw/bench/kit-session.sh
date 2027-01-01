#!/bin/bash
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# kit-session.sh: a session on the kit, from any box with suya (plan 7.E). It sends one bench run at a time, with a
# read-only preflight before each, and stops at the first thing that isn't a pass.
#   KIT_COMMIT=<40 hex> KIT_LOGS=<dir> KIT_UNTIL=<time> kit-session.sh <step>...
# A step is one of
#   prog:<build>:<sha256 of its .job>          gate on the hash, take the card off the bus, program, find it again
#   drv:<build>:<seconds>:<mode>[:<word>...]   run-driver.sh <mode> with the driver, library and tool of KIT_COMMIT
#   vfio:<build>:<seconds>:<mode>[:<arg>...]   run-mlkem-kat.sh <mode>
#   pre:<build>                                the preflight alone
# KIT_COMMIT must be on a branch or tag of the repository: Subaya checks it out on bc2 (suya hw run --script-ref), and
# the root helper builds the driver from it. KIT_UNTIL=<YYYY-MM-DDTHH:MM, UTC> is the end of
# the slot: a step starts only if its preflight and its own time limit still fit before it.
# KIT_BOOT=<bc2's boot id>: a session on a box that has restarted since stops. The first call needs it; later ones
# with the same KIT_LOGS read it from KIT_LOGS/boot.
# KIT_LOGS/runs.txt gets a line for each run: step, run id, end time, sha256 of the log. What suya itself printed is
# in hw-<n>-<step>.txt beside it. Each run prints a token drawn here, and only a log with that token is taken for
# ours: bc2's runs come from several people. A dropped connection is not a failed run: read `suya hw history`
# before anything is sent again. Its test is kit-session_test.sh.
set -u
export SUBAYA_PROJECT=360
SUYA=${SUYA:-suya}
C=${KIT_COMMIT:?} D=${KIT_LOGS:?}
case ${KIT_UNTIL:-} in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]) ;; *) echo "KIT_STOP: KIT_UNTIL must be YYYY-MM-DDTHH:MM (UTC)"; exit 2 ;; esac
UNTIL=$(date -u -d "$KIT_UNTIL" +%s) || exit 2
mkdir -p "$D"
case $C in *[!0-9a-f]*) echo "KIT_STOP: bad commit"; exit 2 ;; esac
[ ${#C} = 40 ] || { echo "KIT_STOP: bad commit"; exit 2; }
BOOT=${KIT_BOOT:-$(cat "$D/boot" 2> /dev/null)}
[ -n "$BOOT" ] || { echo "KIT_STOP: KIT_BOOT must be bc2's boot id (/proc/sys/kernel/random/boot_id)"; exit 2; }

N=0
stop() { echo "KIT_STOP at $1 $(date -u +%T)"; exit 1; }
runs() { "$SUYA" hw history | awk -F'\t' '$2 == "splash-a" && $1 ~ /^[0-9]+$/ { print $1 }'; }
# What every script starts with. $TOKEN is the run's
guard() {
  echo "echo KIT_TOKEN $TOKEN; . sw/bench/kit-run.sh; grep . /proc/pressure/*; grep MemAv /proc/meminfo; echo BOOT \$(cat /proc/sys/kernel/random/boot_id); $1"
}
# For the preflight's log: the kernel's preemption model and its tick. They decide when a woken program gets a busy CPU (run 741)
KERNEL='echo KERNEL $(uname -rv) $(grep -hE "^CONFIG_(PREEMPT[A-Z_]*|HZ)=" /boot/config-$(uname -r)) $(grep -o "preempt=[a-z]*" /proc/cmdline || echo preempt=unset)'
token() { TOKEN=$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n'); [ ${#TOKEN} = 24 ] || stop "$1: no token"; }

# hw <name> <build> <flags>: one run, waited for. Leaves suya's exit status in RC, the run's id in R, its log in L
hw() {
  name=$1 b=$2
  shift 2
  N=$((N + 1))
  out=$D/hw-$(date -u +%H%M%S)-$N-$name.txt
  was=$(runs | head -n 1)
  [ -n "$was" ] || stop "$name: the history can't be read, so nothing was sent"
  RC=0
  "$SUYA" hw run --runner polarfire-bench-1 --board splash-a --build "$b" --script-ref "$C" --capture 'out/*' --wait "$@" > "$out" 2>&1 || RC=$?
  R=
  for r in $(runs | head -n 20); do # ours is newer than the newest one before it, and has our token
    [ "$r" -gt "$was" ] || break
    L=$D/run-$r-$name.log
    "$SUYA" hw logs "$r" > "$L" 2>&1
    if grep -q "^KIT_TOKEN $TOKEN\$" "$L"; then R=$r; break; fi
    rm -f "$L"
  done
  [ -n "$R" ] || stop "$name: suya exit $RC, and no run in the history has our token ($out)"
  echo "$name run=$R $(date -u +%FT%TZ) suya_exit=$RC log_sha256=$(sha256sum < "$L" | cut -d' ' -f1)" | tee -a "$D/runs.txt"
  grep -E '^(KIT_[A-SU-Z]|KERNEL |SS[A-Z]*_RESULT|\[bench\] .* repeated [0-9]+ more times)' "$L" | cut -c1-400
  boot=$(sed -n 's/^BOOT //p' "$L" | sort -u)
  [ -n "$boot" ] || stop "$name (run $R, suya exit $RC): the log has no boot id"
  [ "$boot" = "$BOOT" ] || stop "$name (run $R): bc2 has restarted: $boot, not $BOOT"
  echo "$BOOT" > "$D/boot"
}
pass() { # pass <pattern>...: the log has a line for each
  for p in "$@"; do grep -Eq "$p" "$L" || return 1; done
}
fits() { # fits <seconds> <name>: they are left before the end of the slot
  now=$(date -u +%s)
  if [ $((now + $1)) -gt "$UNTIL" ]; then stop "$2: it may take $1 s, and the slot ends in $((UNTIL - now)) s"; fi
}

for s in "$@"; do # look at all of them before the first is sent
  IFS=: read -r kind b x y rest <<< "$s"
  case $s in *[!a-zA-Z0-9:=.,_-]*) stop "$s: no such step" ;; esac
  case $b in '' | *[!0-9]*) stop "$s: no such step" ;; esac
  case $kind in
    pre) ;;
    prog) [[ $x =~ ^[0-9a-f]{64}$ ]] || stop "$s: no such step" ;;
    drv | vfio) [[ $x =~ ^[0-9]+$ && -n $y ]] || stop "$s: no such step" ;;
    *) stop "$s: no such step" ;;
  esac
done
for s in "$@"; do
  IFS=: read -r kind b x y rest <<< "$s"
  step=$kind-$b${y:+-$y}${rest:+-${rest//:/-}}
  case $kind in # the longest the step itself can take, in seconds; the preflight comes on top
    pre) most=0 ;;
    prog) most=1080 ;; # both scripts, and the programming
    *) most=$((x + 180)) ;;
  esac
  fits $((most + 120)) "$step"
  echo "== $s"
  token "$step"
  hw "pre-$step" "$b" --script-timeout 120 --script "$(guard "$KERNEL; kit_preflight")"
  [ "$RC" = 0 ] || stop "the preflight of $step (run $R, suya exit $RC)"
  sh "$(dirname "$0")/kit-ready.sh" < "$L" || stop "the preflight of $step (run $R)"
  [ "$kind" != pre ] || continue
  fits "$most" "$step" # again: the preflight may have waited for another run on bc2
  token "$step"
  case $kind in
    prog)
      hw "$step" "$b" --program splash-a --pre-script-timeout 120 --script-timeout 420 \
        --pre-script "$(guard "kit_gate $x && kit_run remove 60 sh sw/bench/run-loopback.sh remove")" \
        --script "$(guard 'kit_run enum 300 sh sw/bench/run-mlkem-kat.sh enum')"
      pass "^KIT_GATE result=pass .*sha256=$x" '^KIT_RESULT step=enum result=pass' || stop "$step (run $R, suya exit $RC)" ;;
    drv)
      hw "$step" "$b" --script-timeout "$most" \
        --script "$(guard "kit_run $y $x sh sw/driver/run-driver.sh $y $C ${rest//:/ }")"
      pass "^KIT_RESULT step=$y result=pass .*kernel_bad=0" "^SSDRV_RESULT mode=$y result=pass .*dmar=0" || stop "$step (run $R, suya exit $RC)" ;;
    vfio)
      hw "$step" "$b" --script-timeout "$most" \
        --script "$(guard "kit_run kat-$y $x sh sw/bench/run-mlkem-kat.sh $y ${rest//:/ }")"
      pass "^KIT_RESULT step=kat-$y result=pass .*kernel_bad=0" '^SSBENCH_RESULT .*result=pass' || stop "$step (run $R, suya exit $RC)" ;;
  esac
  [ "$RC" = 0 ] || stop "$step (run $R, suya exit $RC)"
done
echo "KIT_SESSION result=pass steps=$#"
