#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# vpn-load.sh <openvpn> <client config prefix> <pairs> <sessions> <renegotiations>: TLS sessions with OpenVPN
# servers (plan 8.D). For each pair k it runs `openvpn --config <prefix><k>.conf` again and again: a new
# session, that many renegotiations, end. <sessions> is for all pairs together. The clients read the
# OpenSSL configuration VPN_CONF (default: none, so OpenSSL's own ML-KEM); VPN_ENV adds settings to their
# environment. A handshake counts when OpenVPN logs its "Control Channel" line, with the group. One that
# doesn't come within VPN_WAIT seconds (10) is failed. VPN_KEEP=<file> keeps every client's whole log in <file>.<k>,
# also when nothing failed: OpenVPN can repeat a handshake by itself, and then none is missing here. Its last line
# is what tls-gate.sh reads:
#   TLS_RESULT client=openvpn handshakes=<n> failed=<n> group=<name> sessions=<n> renegotiations=<n> ...
set -u
[ $# = 5 ] || { echo "usage: vpn-load.sh <openvpn> <client config prefix> <pairs> <sessions> <renegotiations>" >&2; exit 2; }
O=$1 C=$2 K=$3 N=$4 REN=$5
W=$(mktemp -d "${TMPDIR:-/tmp}/vpn.XXXXXX") || exit 2
P=
trap 'for p in $P; do kill "$p" 2>/dev/null; done; wait; rm -rf "$W"' EXIT
trap 'exit 143' TERM INT HUP
groups() { sed -n 's/.*Control Channel: .*key agreement: \([^,]*\).*/\1/p' "$1"; }
pair() { # pair <k> <sessions>
  c=
  trap '[ -z "$c" ] || { kill -KILL $c; wait $c; } 2>/dev/null; exit 1' TERM
  s=0
  at=$(printf ':%04X 00000000:0000' "$(sed -n 's/^rport //p' "$C$1.conf")")
  while [ $s -lt "$2" ]; do
    # A client says goodbye when it ends, and the server then opens its port anew, a second later. A client that
    # comes before that loses its first packet, gives up after hand-window and starts again, with a new key pair
    i=0
    while ! grep -q "$at" /proc/net/udp && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
    : > "$W/$1.log" # now, not when the client starts: the first look must not find the last client's log
    # shellcheck disable=SC2086
    env ${VPN_ENV:-} OPENSSL_CONF="${VPN_CONF:-/dev/null}" "$O" --config "$C$1.conf" --machine-readable-output > "$W/$1.log" 2>&1 &
    c=$! i=0
    while [ "$(groups "$W/$1.log" | wc -l)" -le "$REN" ] && [ $i -lt $((${VPN_WAIT:-10} * 10)) ] && kill -0 $c 2>/dev/null; do
      sleep 0.1
      i=$((i + 1))
    done
    sleep 0.2 # the server gets this end's last message, and then its goodbye, which takes a second
    up=yes
    kill -TERM $c 2>/dev/null || up=no
    wait $c
    rc=$?
    c=
    groups "$W/$1.log" > "$W/$1.now"
    [ -z "${VPN_KEEP:-}" ] || sed "s/^/pair $1, session $s: /" "$W/$1.log" >> "$VPN_KEEP.$1"
    if [ "$(wc -l < "$W/$1.now")" -le "$REN" ]; then # one block, so that two pairs can't mix their lines
      printf '%s\n' "$(echo "vpn-load: pair $1, session $s: still running: $up, exit $rc, after $i tries. Its log ends:"; tail -n 25 "$W/$1.log")" >&2
    fi
    cat "$W/$1.now" >> "$W/$1.all"
    n=$(wc -l < "$W/$1.now")
    echo "$n $((n > REN ? 0 : REN + 1 - n)) $((n > 0))" >> "$W/$1.count"
    s=$((s + 1))
  done
}
t0=$(date +%s%3N)
k=0
while [ $k -lt "$K" ]; do
  : > "$W/$k.all"
  pair $k $((N / K + (k < N % K))) &
  P="$P $!"
  k=$((k + 1))
done
for p in $P; do wait "$p"; done
P=
G=$(cat "$W"/*.all | sort -u | tr '\n' '+')
cat "$W"/*.count | awk -v g="${G%+}" -v ms=$(($(date +%s%3N) - t0)) '{ h += $1; f += $2; s += $3 }
  END { printf "TLS_RESULT client=openvpn handshakes=%d failed=%d group=%s sessions=%d renegotiations=%d seconds=%.1f\n", h, f, g == "" ? "none" : g, s, h - s, ms / 1000 }'
