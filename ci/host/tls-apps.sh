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


APP=openvpn PAIRS=1
start fail "$FAKE"
up_n() { grep -c 'Initialization Sequence Completed' "$R/logs/error.log"; }
for r in 1 2 3; do
for d in 0 0.2 0.4 0.6 0.8 1 1.2 1.4 1.6 1.8 2; do
  forget || echo "VAN forget failed"
  from=$(log_end)
  vpn 1 1 > "$W/first" 2>&1
  sleep $d
  n=$(up_n) i=0 t0=$(date +%s.%N)
  OPENSSL_CONF=/dev/null "$S/bin/openvpn" --config "$R/conf/openvpn-client-0.conf" --machine-readable-output > "$W/vanish" 2>&1 &
  c=$!
  while [ "$(up_n)" -le "$n" ] && [ $i -lt 200 ]; do sleep 0.1; i=$((i + 1)); done
  kill -0 $c 2>/dev/null && alive=yes || alive=no
  kill -KILL $c 2>/dev/null
  wait $c 2>/dev/null
  echo "VAN round=$r gap=$d tenths=$i alive=$alive start=$t0 init_before=$n"
  if [ $i -gt 40 ]; then
    echo "-- server"; tail -n "+$((from + 1))" "$R/logs/error.log" | cut -c1-170
    echo "-- client"; cut -c1-170 "$W/vanish"; echo "-- end"
  fi
done
done
down
out fail scratch
