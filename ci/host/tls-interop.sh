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
G=$W/tlsgo
(cd "$ROOT/sw/provider/test/go" && GOFLAGS=-mod=readonly GOTOOLCHAIN=local GOPROXY=off GOCACHE=$W/gocache CGO_ENABLED=0 \
  "$D/go/bin/go" build -o "$G" .) || die error "the Go client doesn't build"
# the same load client on OpenSSL 3.4.8
cc -std=c11 -D_GNU_SOURCE -O2 -Wall -Wextra -Werror "-I$D/ossl34/include" -o "$W/tlsload34" \
  "$ROOT/sw/provider/tools/ss_tlsload.c" "-L$D/ossl34" "-Wl,-rpath,$D/ossl34" -lssl -lcrypto || die error "ss-tlsload on OpenSSL 3.4.8"
at "built the clients"

BAD=
try() { # try <what> <client...>
  w=$1
  shift
  if gate "$@"; then at "$w: pass"; else BAD="$BAD $w"; logs; fi
}
up fail "$FAKE" || die fail "nginx didn't start"
try ss-tlsload "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n 1000 -P 4
try s_client sh "$ROOT/sw/provider/test/s_client.sh" 20 "$S/bin/openssl" "$R/certs/ca.crt"
n=$(grep -c '^TLSv1.3 X25519MLKEM768 .* 200$' "$R/logs/access.log")
[ "$n" = 20 ] || { BAD="$BAD access-log($n)"; tail -n 3 "$R/logs/access.log"; }
try go "$G" -ca "$R/certs/ca.crt" -n 200
try oqs-provider "$W/tlsload34" -C "$R/certs/ca.crt" -n 200 -m "$D/oqsprov/b/lib/oqsprovider" -l oqs-provider-0.12.0
down

conf fail "$FAKE"
ctl new
OPENSSL_CONF=$R/conf/openssl.cnf SS_FAKE_CTL=$CTL LD_LIBRARY_PATH=$S/lib "$B/ss-oqs-interop" 10000 || BAD="$BAD liboqs"
at "liboqs without TLS"
[ -z "$BAD" ] || die fail "$(echo $BAD)"
out pass
