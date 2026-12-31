# shellcheck shell=sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/tls-lib.sh: what the tls-* host jobs share (plan 8.B). Sourced after `set -u` and JOB=<name>.
#   tls_setup <what prov-deps.sh builds...>   build everything, lay out $S, make certificates
#   clients                                   the other TLS clients, into $S (needs oqsclient and go)
# and, from sw/provider/tools/tls-serve.sh, which the bench uses too: up, down, gate, load, count.
# $S is the directory that goes to the bench host: bin/, lib/, conf/. $R is nginx's own directory.
# The card is the fake: $FAKE is the provider built on it, and `ctl` turns its knobs.
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
out() { echo "REPO_CHECK name=$JOB result=$1${2:+ detail=$2}"; }
die() { out "$1" "$2"; exit 1; }
W=$(mktemp -d "${TMPDIR:-/tmp}/$JOB.XXXXXX") || die error "mktemp failed"
S=$W/stack R=$W/run CTL=$W/ctl STATS=$W/stats SERVER=
trap 'down; rm -rf "$W"' EXIT
T0=$(date +%s)
at() { echo "== $(($(date +%s) - T0)) s: $*"; }

tls_setup() {
  sh "$ROOT/ci/host/prov-deps.sh" "$W/deps" "$@" || die error "the downloads or their builds"
  at "built the software from outside"
  D=$W/deps B=$W/out FAKE=$W/out/fake/slotshield.so
  case " $* " in *" oqs "*) OQS_DIR=$D/oqs/b; export OQS_DIR ;; esac
  # shellcheck disable=SC2016 # the linker expands $ORIGIN
  OPENSSL_DIR=$D/ossl SS_OUT=$B SS_LDFLAGS='-Wl,-rpath,$ORIGIN/../lib' sh "$ROOT/sw/provider/build.sh" test ||
    die fail "sw/provider doesn't build cleanly"
  mkdir -p "$S/bin" "$S/lib" "$S/conf" "$R/conf" "$R/certs" "$R/html" "$R/logs"
  cp "$D/nginx/objs/nginx" "$D/ossl/apps/openssl" "$B/slotshield-provstat" "$B/slotshield-provcheck" "$B/ss-tlsload" "$B/ss-kemcost" \
    "$ROOT/sw/provider/tools/tls-gate.sh" "$ROOT/sw/provider/tools/tls-certs.sh" \
    "$ROOT/sw/provider/tools/slotshield-start.sh" "$ROOT/sw/provider/tools/vpn-load.sh" "$S/bin/"
  cp "$D/ossl/libssl.so.3" "$D/ossl/libcrypto.so.3" "$B/slotshield.so" "$S/lib/"
  case " $* " in *" haproxy "*) cp "$D/haproxy/haproxy" "$S/bin/" || die error "no haproxy" ;; esac
  case " $* " in *" openvpn "*) cp "$D/openvpn/src/openvpn/openvpn" "$S/bin/" && cp "$D/capng/lib/libcap-ng.so.0" "$S/lib/" || die error "no openvpn" ;; esac
  [ -z "${OQS_DIR:-}" ] || { cp "$B/slotshield_swref.so" "$S/lib/" && cp "$B/ss-kemraw" "$S/bin/"; }
  cp "$ROOT/sw/provider/conf/"* "$S/conf/"
  OPENSSL=$S/bin/openssl sh "$S/bin/tls-certs.sh" "$R/certs" localhost > "$W/certs.log" 2>&1 ||
    { cat "$W/certs.log"; die fail "no certificates"; }
  tail -n 1 "$W/certs.log"
  echo "SlotShield: X25519MLKEM768" > "$R/html/index.html"
  at "built ours"
}
clients() {
  (cd "$ROOT/sw/provider/test/go" && GOFLAGS=-mod=readonly GOTOOLCHAIN=local GOPROXY=off GOCACHE=$W/gocache CGO_ENABLED=0 \
    "$D/go/bin/go" build -o "$S/bin/tlsgo" .) || die error "the Go client doesn't build"
  # the same load client on OpenSSL 3.4.8, for oqs-provider, with its libraries in a directory of its own
  mkdir -p "$S/lib34"
  # shellcheck disable=SC2016 # the linker expands $ORIGIN
  cc -std=c11 -D_GNU_SOURCE -O2 -Wall -Wextra -Werror "-I$D/ossl34/include" -o "$S/bin/ss-tlsload34" \
    "$ROOT/sw/provider/tools/ss_tlsload.c" "-L$D/ossl34" '-Wl,-rpath,$ORIGIN/../lib34' -lssl -lcrypto ||
    die error "ss-tlsload on OpenSSL 3.4.8"
  cp "$D/ossl34/libssl.so.3" "$D/ossl34/libcrypto.so.3" "$S/lib34/"
  cp -L "$D/oqsprov/b/lib/oqsprovider.so" "$S/lib34/" || die error "no oqsprovider.so"
  cp "$ROOT/sw/provider/test/s_client.sh" "$S/bin/"
  at "built the clients"
}
ctl() { "$B/ss-fakectl" "$CTL" "$@"; }
fresh() { ctl new; }       # every start of nginx gets a card without faults
SRV_ENV="SS_FAKE_CTL=$CTL" # and so do slotshield-provcheck and ss-kemcost
CONF_CHECK=$W/provcheck.err
. "$ROOT/sw/provider/tools/tls-serve.sh"
INFO="$W/out/ss-fakectl $CTL info"
logs() { echo "-- nginx's error log"; tail -n 40 "$R/logs/error.log" 2>/dev/null; }
