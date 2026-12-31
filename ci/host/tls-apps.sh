#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/tls-apps.sh: unmodified HAProxy and OpenVPN with the provider on the card fake (design 1829, "HAProxy
# and OpenVPN"; plan 8.D). Every handshake must be X25519MLKEM768, and the gate must find each one in three
# counts. Then what goes wrong: no module, no card, a broken file, a chroot, too many threads at once.
# Subaya host lane, nightly. Ends with one line: REPO_CHECK name=tls-apps result=pass|fail|error
set -u
JOB=tls-apps
. "$(dirname "$0")/tls-lib.sh"
tls_setup nginx haproxy openvpn
N=0 BAD=0
# The fake is so slow that eight new threads at once can use up the default 100 ms when the lane is busy. The card isn't
conf_ms() { sed -i "s/^answer_wait_ms = [0-9]*/answer_wait_ms = $1/" "$S/conf/openssl-card.cnf"; }
conf_ms 2000
t() { # t <what> <got> <wanted>
  N=$((N + 1))
  if [ "$2" = "$3" ]; then echo "ok   $1: $2"; else BAD=$((BAD + 1)); echo "CHECK FAILED $1: got $2, want $3"; fi
}
start() { up "$@" || { logs; die fail "$APP didn't start"; }; }
through() { # through <what> <client...>: the gate accepts it
  w=$1
  shift
  gate "$@" > "$W/gate" 2>&1
  t "$w: the gate" $? 0
  grep -E '^(GATE|TLS)_RESULT' "$W/gate" || tail -n 20 "$W/gate"
}
reject() { # reject <what> <in the reason> <client...>
  w=$1 r=$2
  shift 2
  gate "$@" > "$W/gate" 2>&1
  t "$w: the gate rejects it" $? 1
  t "$w: and says why" "$(grep '^GATE_RESULT result=reject' "$W/gate" | grep -oF "$r" | head -n 1)" "$r"
}
free() { # is a TCP port of ours free?
  python3 -I -c "import socket,sys; s=socket.socket(); sys.exit(s.connect_ex(('127.0.0.1',$1))==0)" && echo free || echo taken
}
said() { [ "$(grep -c "$1" "$R/logs/error.log")" -gt 0 ] && echo yes || echo no; }

echo "== HAProxy"
APP=haproxy
"$S/bin/haproxy" -v | head -n 1
start fail "$FAKE"
through "8 threads" "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n 800 -P 8
# HAProxy drops a log line when another thread is writing one, so its log can't count the handshakes. The gate does
echo "     log lines for 800 handshakes: $(grep -c 'HS curve=' "$R/logs/error.log")"
t "its log names our group, and no other" "$(grep -o 'HS curve=[^ ]*' "$R/logs/error.log" | sort -u)" "HS curve=X25519MLKEM768"
t "a request is answered" "$(printf 'GET / HTTP/1.0\r\n\r\n' | timeout 5 "$S/bin/openssl" s_client -connect 127.0.0.1:8443 -groups X25519MLKEM768 -CAfile "$R/certs/ca.crt" -quiet -ign_eof 2>/dev/null | tail -n 1 | tr -d '\r')" "SlotShield: X25519MLKEM768"
load -n 5 -g X25519 > "$W/hs" 2>&1
t "a client without X25519MLKEM768 gets nothing" "$(sed -n 's/.* handshakes=\([0-9]*\) .*/\1/p' "$W/hs" | tail -n 1)" 0
# the gate wants the card quiet for 2 s first, and a new worker's self-test would be a job
( sleep 2.5; for i in 1 2 3 4 5; do reload && echo done; sleep 0.3; done ) > "$W/reloads" 2>&1 &
RP=$!
through "reloads under load" "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n 2000 -P 4
kill -0 $RP 2>/dev/null && echo "     the load ended before the last reload"
wait $RP
t "reloads" "$(grep -c done "$W/reloads")" 5
down
t "no HAProxy is left" "$(free 8443)" free

echo "== HAProxy with many threads at once"
# A thread's first handshake is two jobs, its self-test and its own, within slot_wait_ms + answer_wait_ms. The fake
# computes one job at a time, 2 to 3 ms each, so 32 new threads at once can use that time up (host run 35326)
for n in 32 64; do
  THREADS=$n SET="slot_wait_ms = 1000"
  conf_ms 2000
  start fail "$FAKE"
  mark
  load -n 800 -P $n | tail -n 1 > "$W/hs"
  t "$n threads with time enough: failed" "$(sed -n 's/.* failed=\([0-9]*\).*/\1/p' "$W/hs")" 0
  t "$n threads with time enough: faults" "$(rose fallbacks retries busy slow failures downs)" ""
  down
  conf_ms 100
  SET=
  start fail "$FAKE"
  mark
  load -n 800 -P $n | tail -n 1 > "$W/hs"
  f=$(sed -n 's/.* failed=\([0-9]*\).*/\1/p' "$W/hs")
  echo "     $n threads at the default limits: failed=$f moved=\"$(rose)\""
  t "$n threads at the default limits: each failure is counted with its reason, and the card stays up" \
    "$(count failures) $(($(count slow) + $(count busy))) $(count downs)" "$f $f 0"
  down
done
conf_ms 2000
THREADS=8

echo "== a start that must not happen"
for APP in haproxy openvpn; do
  case $APP in
    haproxy) set -- "$S/bin/haproxy" -W -f "$R/conf/haproxy.cfg" ;;
    openvpn) set -- "$S/bin/openvpn" --config "$R/conf/openvpn-server-0.conf" ;;
  esac
  start fail "$W/none.so" # first without the start step: this is the fault that nobody would notice
  t "$APP without slotshield.so and without the start step: its log says nothing" "$(said slotshield)" no
  if [ $APP = haproxy ]; then reject "$APP without slotshield.so" "no provider counters" "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n 20
    load -n 20 > "$W/hs" 2>&1
  else reject "$APP without slotshield.so" "no provider counters" vpn 4 0
    vpn 4 0 > "$W/hs" 2>&1
  fi
  t "$APP without slotshield.so: the CPU serves" "$(sed -n 's/.* failed=\([0-9]*\).*/\1/p' "$W/hs" | tail -n 1)" 0
  down
  for x in "no slotshield.so" "no card" "a bad setting" "a broken file"; do
    ctl new
    conf fail "$FAKE"
    case $x in
      "no slotshield.so") conf fail "$W/none.so" ;;
      "no card") ctl set open_err 2 ;;
      "a bad setting") sed -i 's/^slot_wait_ms = 50/slot_wait_ms = 99999999/' "$R/conf/openssl.cnf" ;;
      "a broken file") echo '[broken' >> "$R/conf/openssl.cnf" ;;
    esac
    checked "$@" > "$W/start" 2>&1
    t "$APP, $x: slotshield-start.sh" $? 1
    t "$APP, $x: it says so, and the server never ran" "$(grep -c 'not started$' "$W/start") $(grep -cE 'Loading|OpenVPN 2' "$W/start")" "1 0"
  done
  ctl new
  conf fail "$FAKE"
  checked "$@" > "$W/start" 2>&1
  t "$APP, all well: it starts, and only our 5 s end it" "$? $(grep -cE 'Loading success|link local .bound' "$W/start")" "124 1"
done

echo "== no card"
for APP in haproxy openvpn; do
  for POL in fail software; do
    start $POL "$FAKE"
    if [ $APP = haproxy ]; then set -- load -n 8; else set -- vpn 8 0; fi
    ctl set open_err 2; ctl set losses 1
    sleep 0.2
    VPN_WAIT=3 "$@" > "$W/hs" 2>&1
    t "$APP, $POL, the card is gone: handshakes" "$(sed -n 's/.* handshakes=\([0-9]*\) .*/\1/p' "$W/hs" | tail -n 1)" $([ $POL = fail ] && echo 0 || echo 8)
    t "$APP, $POL: its log names the cause" "$(said 'slotshield.*card down')" yes
    if [ $APP = openvpn ]; then # before the card returns: the servers must find it by themselves
      forget
      t "$APP, $POL: the servers forget these clients" $? 0
    fi
    ctl set open_err 0
    sleep 1.5
    if [ $APP = haproxy ]; then through "$APP, $POL: the same server with the card back" "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n 50
    else
      from=$(log_end)
      through "$APP, $POL: the same servers with the card back" vpn 8 1 # a client that stays for new keys can say goodbye
      t "$APP, $POL: handshakes that the servers broke off" "$(broken "$from")" 0
    fi
    down
  done
done

echo "== chroot"
if unshare -r true 2>/dev/null; then
  NS="unshare -r"
  J=$W/jail SET="device = $W/node"
  mkdir -p "$J$W" "$J/tmp"
  : > "$W/node"
  for APP in haproxy openvpn; do
    PAIRS=1
    if [ $APP = haproxy ]; then MORE="    chroot $J"; set -- load -n 4; else MORE="chroot $J\n"; set -- vpn 2 0; fi
    rm -f "$J$W/node"
    start fail "$FAKE"
    t "$APP in a chroot: the start-up check passes, so the provider looked before it" "$(said 'ML-KEM-768 on the card')" yes
    VPN_WAIT=3 "$@" > "$W/hs" 2>&1
    t "$APP in a chroot without the device: handshakes" "$(sed -n 's/.* handshakes=\([0-9]*\) .*/\1/p' "$W/hs" | tail -n 1)" 0
    t "$APP in a chroot without the device: the log line" "$(grep -o 'card down (No such file or directory)' "$R/logs/error.log" | head -n 1)" "card down (No such file or directory)"
    : > "$J$W/node"
    sleep 1.5
    "$@" > "$W/hs" 2>&1
    t "$APP in a chroot with the device in it: failed" "$(sed -n 's/.* failed=\([0-9]*\).*/\1/p' "$W/hs" | tail -n 1)" 0
    down
  done
  NS='' MORE='' SET='' PAIRS=4
else
  t "this lane lets a normal user make a chroot (unshare -r)" no yes
fi

echo "== OpenVPN"
APP=openvpn
"$S/bin/openvpn" --version | head -n 1
start fail "$FAKE"
through "sessions and renegotiations" vpn 16 1
t "16 sessions, 16 renegotiations" "$(sed -n 's/.* sessions=\([0-9]*\) renegotiations=\([0-9]*\) .*/\1 \2/p' "$W/gate")" "16 16"
t "the servers log as many" "$(grep -c 'Control Channel: .* agreement: X25519MLKEM768' "$R/logs/error.log")" 32
VPN_CONF=$R/conf/openssl.cnf SS_GATE_OPS="encaps keygens decaps"
through "the card at both ends" vpn 16 1
VPN_CONF=
reject "the client's half on the CPU" "the provider's card did 0 keygens" vpn 8 0
forget # or a handshake made twice would be a 9th decaps
t "the servers forget these clients" $? 0
VPN_CONF=$R/conf/openssl.cnf SS_GATE_OPS=encaps
reject "operations that the gate wasn't told of" "the provider's card did 8 decaps, not 0" vpn 8 0
unset VPN_CONF SS_GATE_OPS
down

echo "== OpenVPN clients that leave without a goodbye"
# The server keeps such a client's session, wants new keys after reneg-sec and calls it again and again. Who comes then
# lands in one of these attempts, and if that one's time runs out, the server makes the handshake twice (host run 37072)
PAIRS=1
start fail "$FAKE"
through "a first client, which says goodbye" vpn 1 1 # with the thread's self-test, so that the next ones have none
vanish() {
  # The last client said goodbye, or forget ran: a restart. A client that comes in the server's pause after it loses its first
  # packet, and then needs 6 to 13 s for its session instead of 1 (host run 37257)
  settled 1 > /dev/null
  t "the server listens again" $? 0
  n=$(grep -c 'Initialization Sequence Completed' "$R/logs/error.log") i=0
  OPENSSL_CONF=/dev/null "$S/bin/openvpn" --config "$R/conf/openvpn-client-0.conf" > "$W/vanish" 2>&1 &
  c=$!
  while [ "$(grep -c 'Initialization Sequence Completed' "$R/logs/error.log")" -le "$n" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  t "a session, and then its client vanishes" "$([ $i -lt 100 ] && echo yes)" yes
  [ $i -lt 100 ] || { tail -n 40 "$R/logs/error.log"; tail -n 40 "$W/vanish"; } | cut -c1-200
  kill -KILL $c
  wait $c 2>/dev/null
}
set -- sh "$ROOT/ci/host/vpn-aimed.sh" "$R/logs/error.log" "$B/ss-fakectl" "$CTL" \
  sh "$S/bin/vpn-load.sh" "$S/bin/openvpn" "$R/conf/openvpn-client-" 1 1 1
vanish
reject "a gate that starts in the server's attempt" "the provider's card did 3 encaps" "$@"
grep '^vpn-aimed' "$W/gate"
forget
t "the server forgets" $? 0
vanish
forget
t "the server forgets that client" $? 0
from=$(log_end)
through "after that, the same gate" "$@"
grep '^vpn-aimed' "$W/gate"
t "after that: handshakes that the server broke off" "$(broken "$from")" 0
down
PAIRS=4
logs > /dev/null
at "done"
echo "$N checks, $BAD failed"
[ $BAD = 0 ] || die fail "$BAD of $N checks"
out pass
