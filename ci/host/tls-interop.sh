#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/tls-interop.sh: do other implementations agree with ours? (design 1829, "Interoperability").
# nginx serves through the provider on the card fake, and every run goes through tls-gate.sh:
#   ss-tlsload             OpenSSL 3.5.10's own ML-KEM
#   openssl s_client       the most common client, with an HTTP request, so nginx logs the group too
#   Go                     its own TLS, X25519 and ML-KEM
#   OpenSSL 3.4.8 with oqs-provider    liboqs's ML-KEM and oqs-provider's hybrid. It has to be an
#                          OpenSSL before 3.5: from 3.5 on, oqs-provider switches its X25519MLKEM768 off
# Then liboqs and the provider meet with no TLS between them, 10,000 random rounds each way.
# Subaya host lane, nightly. Ends with one line: REPO_CHECK name=tls-interop result=pass|fail|error
set -u
JOB=tls-interop
. "$(dirname "$0")/tls-lib.sh"
tls_setup oqs nginx oqsclient go
clients

BAD=
try() { # try <what> <client...>
  w=$1
  shift
  if gate "$@"; then at "$w: pass"; else BAD="$BAD $w"; logs; fi
}
up fail "$FAKE" || die fail "nginx didn't start"
try ss-tlsload "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n 1000 -P 4
try s_client sh "$S/bin/s_client.sh" 20 "$S/bin/openssl" "$R/certs/ca.crt"
n=$(grep -c '^TLSv1.3 X25519MLKEM768 .* 200$' "$R/logs/access.log")
[ "$n" = 20 ] || { BAD="$BAD access-log($n)"; tail -n 3 "$R/logs/access.log"; }
try go "$S/bin/tlsgo" -ca "$R/certs/ca.crt" -n 200
try oqs-provider "$S/bin/ss-tlsload34" -C "$R/certs/ca.crt" -n 200 -m "$S/lib34/oqsprovider" -l oqs-provider-0.12.0
down

conf fail "$FAKE"
ctl new
OPENSSL_CONF=$R/conf/openssl.cnf SS_FAKE_CTL=$CTL LD_LIBRARY_PATH=$S/lib "$B/ss-oqs-interop" 10000 || BAD="$BAD liboqs"
at "liboqs without TLS"
[ -z "$BAD" ] || die fail "$(echo $BAD)"
out pass
