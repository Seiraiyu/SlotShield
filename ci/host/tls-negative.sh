#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/tls-negative.sh: what a TLS client sees when something is wrong (design 1829, "Failure
# policy" and "Proof that the card did the work"). nginx runs with one worker on the card fake.
#   1. At start, under both policies: a good card, no card, a bad setting, no module, a wrong path
#   2. In service, under both policies: every fault of the design's failure table
#   3. Key shares that no real client sends: each refused, and none of them blamed on the card
#   4. Runs that the gate must reject
#   5. The load client when it can't start all its processes, when it is killed, and when nginx is silent
# Subaya host lane, nightly. Ends with one line: REPO_CHECK name=tls-negative result=pass|fail|error
set -u
JOB=tls-negative
. "$(dirname "$0")/tls-lib.sh"
tls_setup oqs nginx
WORKERS=1
N=0 BAD=0
t() { # t <what> <got> <wanted>
  N=$((N + 1))
  if [ "$2" = "$3" ]; then echo "ok   $1: $2"; else BAD=$((BAD + 1)); echo "CHECK FAILED $1: got $2, want $3"; fi
}
hs() { # hs <n>: n handshakes one after another: "<done>/<n>"
  load -n "$1" > "$W/hs" 2>&1
  echo "$(sed -n 's/^TLS_RESULT .* handshakes=\([0-9]*\) .*/\1/p' "$W/hs")/$1"
}
mark() { for c in encaps fallbacks retries busy slow refused failures downs; do eval "m_$c=\$(count $c)"; done; }
rose() { # the counters that moved since mark, in one line
  l=
  for c in encaps fallbacks retries busy slow refused failures downs; do
    d=$(($(count $c) - $(eval "echo \$m_$c")))
    [ $d = 0 ] || l="$l $c+$d"
  done
  echo "${l# }"
}

echo "== 1. at start"
echo "not a module" > "$W/text.so"
start() { # start <policy> <what> <module> <slot_wait_ms> <provcheck: 0 or 1> <handshakes of 2> <counters>
  up "$1" "$3" "$4" 2>/dev/null || { t "$1, $2: nginx starts" no yes; return; }
  check_start > "$W/pc"
  t "$1, $2: slotshield-provcheck" $? "$5"
  if [ -s "$STATS" ]; then mark; fi
  t "$1, $2: handshakes" "$(hs 2)" "$6/2"
  if [ -s "$STATS" ]; then t "$1, $2: counters" "$(rose)" "$7"; else t "$1, $2: counters" "no file" "$7"; fi
  down
}
start fail "a good card" "$FAKE" 50 0 2 "encaps+2"
start software "a good card" "$FAKE" 50 0 2 "encaps+2"
start fail "no card" "$S/lib/slotshield.so" 50 1 0 "failures+2"
start software "no card" "$S/lib/slotshield.so" 50 0 2 "fallbacks+2"
for p in fail software; do
  start $p "a bad setting" "$FAKE" 0 1 0 "failures+2"
  start $p "no module" "$W/none.so" 50 1 2 "no file"      # OpenSSL's own ML-KEM, without a word
  start $p "not a module" "$W/text.so" 50 1 2 "no file"
done

echo "== 2. in service"
fault() { # fault <what> <handshakes> <under fail: done, counters> <under software: done, counters>
  if [ $POL = fail ]; then d=$3 c=$4; else d=$5 c=$6; fi
  t "$POL, $1: handshakes" "$(hs "$2")" "$d/$2"
  t "$POL, $1: counters" "$(rose)" "$c"
}
EIO=5
for POL in fail software; do
  up $POL "$FAKE" || die fail "nginx didn't start"
  hs 1 > /dev/null # the worker's context is open now
  mark; ctl set op_err $EIO; ctl set op_err_n 1
  fault "one reset (or one engine fault that the library couldn't hide)" 1 1 "encaps+1 retries+1" 1 "encaps+1 retries+1"
  mark; ctl set op_err_n 2
  fault "two in a row" 1 0 "retries+1 failures+1" 1 "fallbacks+1 retries+1"
  if [ $POL = fail ]; then t "fail: the alert the client gets" "$(grep -o 'alert illegal parameter' "$W/hs" | head -n 1)" "alert illegal parameter"; fi
  mark; ctl set op_err_n 1000
  fault "every job reset" 3 0 "retries+3 failures+3" 3 "fallbacks+3 retries+3"
  mark; ctl set op_err_n 0
  fault "and then none: the card is used at once" 1 1 "encaps+1" 1 "encaps+1"
  mark; ctl set garble_n 1
  fault "an answer with a broken header" 1 1 "encaps+1 retries+1" 1 "encaps+1 retries+1"
  mark; ctl set mode 1
  fault "a full ring" 2 0 "busy+2 failures+2" 2 "fallbacks+2 busy+2"
  mark; ctl set mode 2
  fault "a slow card" 2 0 "slow+2 failures+2" 2 "fallbacks+2 slow+2"
  mark; ctl set mode 0
  fault "load is over: the card is used at once" 1 1 "encaps+1" 1 "encaps+1"
  mark; ctl set mode 3
  fault "a stuck card" 1 0 "failures+1 downs+1" 1 "fallbacks+1 downs+1"
  mark
  fault "while it is down" 5 0 "failures+5" 5 "fallbacks+5"
  ctl set mode 0; sleep 1.1; mark
  fault "it works again a second later" 1 1 "encaps+1" 1 "encaps+1"
  mark; ctl set losses 1
  fault "a lost card" 1 0 "failures+1 downs+1" 1 "fallbacks+1 downs+1"
  sleep 1.1; mark
  fault "a card in its place" 1 1 "encaps+1" 1 "encaps+1"
  down
done

echo "== 3. bad key shares"
for POL in fail software; do
  up $POL "$FAKE" || die fail "nginx didn't start"
  hs 1 > /dev/null
  while read -r name want count; do
    mark
    t "$POL, share $name" "$(python3 -I "$ROOT/sw/provider/test/bad_share.py" 8443 "$name" | sed 's/.*answer=//')" "$want"
    sleep 0.1
    t "$POL, share $name: counters" "$(rose)" "$count"
  done <<END
good serverhello encaps+1
coefficient_q alert:47 refused+1
all_ones alert:47 refused+1
one_short alert:47
one_long alert:47
mlkem_only alert:47
x25519_only alert:47
empty alert:50
x25519_zero alert:47 encaps+1
other_group alert:40
END
  mark
  fault "a real client afterwards" 1 1 "encaps+1" 1 "encaps+1"
  down
done

echo "== 4. runs that the gate must reject"
WORKERS=2
reject() { # reject <what> <in the reason> <client...>
  w=$1 r=$2
  shift 2
  gate "$@" > "$W/gate" 2>&1
  t "gate, $w: exit" $? 1
  grep '^GATE_RESULT' "$W/gate"
  t "gate, $w: reason" "$(grep '^GATE_RESULT result=reject' "$W/gate" | grep -oF "$r" | head -n 1)" "$r"
}
sent() { ctl info | sed -n 's/^submitted \([0-9]*\),.*/\1/p'; }
started() { # wait until the gate's client is 20 handshakes in; not a fixed time, for a busy host's sake
  s0=$(sent)
  i=0
  while [ "$(sent)" -lt $((s0 + 20)) ] && [ $i -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
}
L="$S/bin/ss-tlsload -C $R/certs/ca.crt"
up software "$FAKE"; hs 1 > /dev/null
gate $L -n 20 > "$W/gate" 2>&1
t "gate, a clean run first" "$(grep -o 'result=pass handshakes=20' "$W/gate")" "result=pass handshakes=20"
(started; ctl set op_err $EIO; ctl set op_err_n 2) &
reject "one fallback in the middle" "1 fell back to software" $L -n 400
wait
(started; ctl set op_err $EIO; ctl set op_err_n 1) &
reject "a reset that the retry hid from the client" "the driver reset the card: resets +1, timeouts +0" $L -n 400
wait
t "and the client saw nothing of it" "$(grep -o 'handshakes=400 failed=0' "$W/gate")" "handshakes=400 failed=0"
(started; "$B/ss-fakectl" "$CTL" visit 3) &
reject "another process's jobs" "the driver should have 400 jobs" $L -n 400
wait
: > "$W/device"
GATE_DEV=$W/device
(started; exec sleep 3 < "$W/device") &
reject "another process with the device open" "opened $W/device during the run" $L -n 3000
wait
sleep 6 < "$W/device" &
reject "the same before the run" "has $W/device open" $L -n 20
wait
GATE_DEV=
reject "a client that fails" "handshakes failed" $L -n 20 -N otherhost
reject "a client that says nothing" "no single result line" true
down
KEEP=1
up fail "$W/none.so"
reject "no module: OpenSSL's own ML-KEM did it" "the provider's card did 0 encaps" $L -n 20
down
up fail "$S/lib/slotshield_swref.so"
reject "the software twin" "the driver should have" $L -n 20
down
KEEP=

echo "== 5. the load client itself"
# the third fork fails, or the parent dies in it: two processes have started and wait for the others
cat > "$W/third.c" <<'END'
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <signal.h>
#include <stdlib.h>
#include <unistd.h>
pid_t fork(void) {
  static int n;
  pid_t (*real)(void) = (pid_t (*)(void))dlsym(RTLD_NEXT, "fork");
  if (++n < 3) return real();
  usleep(500000); /* the two are at the barrier */
  if (getenv("DIE")) kill(getpid(), SIGKILL);
  errno = EAGAIN;
  return -1;
}
END
cc -shared -fPIC -o "$W/third.so" "$W/third.c" -ldl || die error "the fork shim doesn't build"
up software "$FAKE"; hs 1 > /dev/null
for die in "" 1; do
  a=$(sent)
  env ${die:+DIE=1} LD_PRELOAD="$W/third.so" $L -n 200 -P 4 > "$W/third" 2>&1
  t "ss-tlsload $([ -n "$die" ] && echo killed || echo "a failed fork"): exit" $? "$([ -n "$die" ] && echo 137 || echo 2)"
  sleep 2
  t "ss-tlsload $([ -n "$die" ] && echo killed || echo "a failed fork"): handshakes that its processes made" $(($(sent) - a)) 0
done
down
python3 -I -c '
import socket, time
s = socket.create_server(("127.0.0.1", 8444))
time.sleep(20)' &
MUTE=$!
sleep 0.5
timeout 10 $L -p 8444 -n 1 -T 1 > "$W/mute" 2>&1
t "ss-tlsload, a silent server: exit" $? 1
t "ss-tlsload, a silent server: why" "$(grep -o 'no answer from the server in time' "$W/mute")" "no answer from the server in time"
t "ss-tlsload, a silent server: result" "$(grep -o 'handshakes=0 failed=1' "$W/mute")" "handshakes=0 failed=1"
kill $MUTE
wait $MUTE 2>/dev/null

echo "TLS_NEGATIVE checks=$N errors=$BAD"
at "done"
[ $BAD = 0 ] || { logs; die fail "$BAD of $N checks"; }
out pass
