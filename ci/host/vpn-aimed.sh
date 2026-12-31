#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/vpn-aimed.sh <server's log> <ss-fakectl> <control file> <client...>: starts an OpenVPN client so that its
# handshake is under way when time runs out for an attempt that the server made before, with a client that is gone.
# OpenVPN notes the time in whole seconds: an attempt that begins at 7.3 with hand-window 2 ends at 9.0. So the client
# starts at 8.5, and the card fake answers after 0.9 s. The server then breaks the handshake off although the card did
# its part, and makes it again: what host run 37072 showed by chance (ci/README.md, "ss 8.D results"). If the server
# makes no attempt within 7 s, there is nothing to aim at, and the client just starts.
set -u
LOG=$1 TOOL=$2 CTL=$3
shift 3
from=$(($(wc -l < "$LOG") + 1)) i=0 f=
while [ -z "$f" ] && [ $i -lt 140 ]; do # a new attempt begins where the last one failed
  sleep 0.05
  f=$(tail -n "+$from" "$LOG" | sed -n 's/^\([0-9]*\)\.[0-9]* .*TLS handshake failed.*/\1/p' | tail -n 1)
  i=$((i + 1))
done
if [ -z "$f" ]; then
  echo "vpn-aimed: the server calls nobody"
  exec "$@"
fi
sleep "$(date +%s.%N | awk -v f="$f" '{ s = f + 1.5 - $1; print (s > 0 ? s : 0) }')"
echo "vpn-aimed: attempt since $f, the client starts at $(date +%s.%N)"
jobs() { "$TOOL" "$CTL" info | sed -n 's/.*submitted \([0-9]*\).*/\1/p' | head -n 1; }
was=$(jobs)
"$TOOL" "$CTL" set lag_ms 900 || exit 2
"$@" &
P=$!
i=0
while [ "$(jobs)" = "$was" ] && [ $i -lt 200 ]; do sleep 0.01; i=$((i + 1)); done
"$TOOL" "$CTL" set lag_ms 0 # only the one answer that is on its way
wait $P
