#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# tls-gate.sh: did the card do the ML-KEM work of this run? (design 1829, "Proof that the card did the
# work"). It runs a TLS client and compares three counts that come from three places:
#   the client     H handshakes, all with X25519MLKEM768, none failed
#   the provider   card encaps + H exactly, software fallbacks + 0 (slotshield-provstat). With the card at
#                  both ends (SS_GATE_OPS), the client's keygens and decaps + H too
#   the driver     submitted and completed + H for each of those operations + the provider's self-tests and retries, exactly
# A run in which the driver reset the card is rejected and says so, even when the provider's one retry hid
# it from the client: the driver doesn't count the jobs that a reset fails as completed, so the counts
# can't agree, and a card that needed a reset is something to look at.
# The driver counts every process's jobs, so the card must be ours alone: the gate wants it quiet for
# 2 s first, and looks once a second for other processes that have the device open.
#
#   SS_GATE_STATS=<stats file> SS_GATE_SERVER=<server's pid> SS_GATE_INFO=<command> [SS_GATE_DEV=<node>]
#   [SS_GATE_OPS="encaps keygens decaps"]
#   tls-gate.sh <client> [argument...]
# SS_GATE_INFO prints the driver's counters: "slotshield-tool info". The client's output must have one
# line "TLS_RESULT client=... handshakes=<n> failed=<n> group=<name>". slotshield-provstat is looked for
# beside this script, then in PATH.
# Last line: GATE_RESULT result=pass|reject handshakes=... reason=...   Exit 0, or 1 when rejected.
set -u
OPS=${SS_GATE_OPS:-encaps}
: "${SS_GATE_STATS:?}" "${SS_GATE_SERVER:?}" "${SS_GATE_INFO:?}"
DEV=${SS_GATE_DEV:-/dev/slotshield0}
[ $# -gt 0 ] || { echo "usage: tls-gate.sh <client> [argument...]"; exit 2; }
PATH=$(cd "$(dirname "$0")" && pwd):$PATH
W=$(mktemp -d "${TMPDIR:-/tmp}/gate.XXXXXX") || exit 2
P=
quit() { # a cancelled run: a client may have the card open. It is a background job, so it ignores SIGINT, and gets a SIGTERM from us
  trap '' TERM INT HUP
  [ -z "$P" ] || { kill -TERM $P; wait $P; } 2>/dev/null
  rm -rf "$W"
}
trap quit EXIT
trap 'exit 143' TERM INT HUP
H=0
WHY=
no() { WHY="$WHY${WHY:+; }$*"; }
finish() {
  if [ -z "$WHY" ]; then R=pass; else R=reject; fi
  echo "GATE_RESULT result=$R handshakes=$H${FIG:+ $FIG}${WHY:+ reason=\"$WHY\"}"
  [ $R = pass ]
  exit
}
num() { # num <text before the number> <file>: "" unless it is there
  sed -n "s/.*$1\([0-9][0-9]*\).*/\1/p" "$2" | head -n 1
}
driver() { # driver <file>: "submitted completed timeouts resets inflight"
  sh -c "$SS_GATE_INFO" > "$1" 2>&1
  l=
  for w in submitted completed timeouts resets inflight; do
    v=$(num "$w " "$1")
    [ -n "$v" ] || return 1
    l="$l $v"
  done
  echo "${l# }"
}
stat_of() { sed -n "s/^$1=\([0-9][0-9]*\)$/\1/p" "$2"; }
ours() { # ours <pid>: the server, one of its children, or part of this gate
  p=$1
  while [ "${p:-0}" -gt 1 ]; do
    if [ "$p" = "$SS_GATE_SERVER" ] || [ "$p" = $$ ]; then return 0; fi
    q=$p p=
    while read -r k v; do
      if [ "$k" = PPid: ]; then p=$v; break; fi
    done 2>/dev/null < "/proc/$q/status"
  done
  return 1
}
foreign() { # another process with the device open? We see only processes that we may look into.
  # One find for all of /proc: this runs every second beside the load, and beside ss 9's power meter
  for l in $(find /proc/[0-9]*/fd -lname "$DEV" 2>/dev/null); do
    o=${l#/proc/}; o=${o%%/*}
    ours "$o" || { echo "$o"; return; }
  done
}

A=$(driver "$W/i") || { no "no driver counters: $(head -n 1 "$W/i")"; finish; }
sleep 2
B=$(driver "$W/i") || B=
[ "$A" = "$B" ] && [ "${B##* }" = 0 ] || { no "the card isn't quiet before the run ($A, then $B)"; finish; }
F=$(foreign)
[ -z "$F" ] || { no "process $F has $DEV open"; finish; }
slotshield-provstat "$SS_GATE_STATS" > "$W/s0" || { no "no provider counters"; finish; }

"$@" > "$W/client" 2>&1 &
P=$!
while kill -0 $P 2>/dev/null; do
  F=$(foreign)
  [ -z "$F" ] || { no "process $F opened $DEV during the run"; break; }
  sleep 1
done
wait $P
RC=$?
P=
cat "$W/client"
i=0
C=$(driver "$W/i") || C="0 0 0 0 0"
while [ "${C##* }" != 0 ] && [ $i -lt 20 ]; do sleep 0.1; i=$((i + 1)); C=$(driver "$W/i") || C="0 0 0 0 0"; done
slotshield-provstat "$SS_GATE_STATS" > "$W/s1" || cp "$W/s0" "$W/s1"

rose() { echo $(($(stat_of "$1" "$W/s1") - $(stat_of "$1" "$W/s0"))); }
[ "$(grep -c '^TLS_RESULT ' "$W/client")" = 1 ] || { no "the client gave no single result line"; finish; }
grep '^TLS_RESULT ' "$W/client" > "$W/r"
H=$(num ' handshakes=' "$W/r")
H=${H:-0}
E=$(rose encaps) G=$(rose keygens) D=$(rose decaps) S=$(rose selftests) T=$(rose retries) K=$(rose fallbacks)
# shellcheck disable=SC2086
set -- $B $C
SUB=$(($6 - $1)) CMP=$(($7 - $2)) TMO=$(($8 - $3)) RST=$(($9 - $4))
FIG="card_encaps=$E card_keygens=$G card_decaps=$D fallbacks=$K selftests=$S retries=$T driver_submitted=$SUB driver_completed=$CMP timeouts=$TMO resets=$RST"
[ $RC = 0 ] || no "the client exited $RC"
[ "$H" -gt 0 ] || no "no handshakes"
[ "$(num ' failed=' "$W/r")" = 0 ] || no "handshakes failed"
grep -q ' group=X25519MLKEM768\( \|$\)' "$W/r" || no "not X25519MLKEM768"
WANT=$((S + T))
for o in encaps keygens decaps; do
  n=$(rose $o) w=0
  case " $OPS " in *" $o "*) w=$H ;; esac
  WANT=$((WANT + w))
  [ "$n" = "$w" ] || no "the provider's card did $n $o$([ $w = "$H" ] || echo ", not $w")"
done
[ "$K" = 0 ] || no "$K fell back to software"
if [ $RST != 0 ] || [ $TMO != 0 ]; then no "the driver reset the card: resets +$RST, timeouts +$TMO"
elif [ $SUB != $WANT ] || [ $CMP != $WANT ]; then no "the driver should have $WANT jobs"; fi
finish
