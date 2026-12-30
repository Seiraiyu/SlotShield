#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# s_client.sh <n> <openssl> <CA file>: n connections to 127.0.0.1:8443 with `openssl s_client`, each
# fetching the test page. Each must show X25519MLKEM768, a verified certificate and the page. Prints
# the line that tls-gate.sh reads.
set -u
N=$1 O=$2 CA=$3
T=$(mktemp) || exit 2
trap 'rm -f "$T"' EXIT
ok=0 i=0
while [ $i -lt "$N" ]; do
  i=$((i + 1))
  printf 'GET / HTTP/1.0\r\n\r\n' | timeout 10 "$O" s_client -connect 127.0.0.1:8443 -servername localhost \
    -verify_hostname localhost -verify_return_error -CAfile "$CA" -ign_eof > "$T" 2>&1
  if grep -q 'Negotiated TLS1.3 group: X25519MLKEM768' "$T" && grep -q 'Verify return code: 0 (ok)' "$T" &&
     grep -q 'SlotShield: X25519MLKEM768' "$T"; then ok=$((ok + 1)); elif [ $((i - ok)) = 1 ]; then cat "$T"; fi
done
[ $ok -gt 0 ] && G=X25519MLKEM768 || G=none
echo "TLS_RESULT client=openssl-s_client handshakes=$ok failed=$((N - ok)) group=$G"
[ $ok = "$N" ]
