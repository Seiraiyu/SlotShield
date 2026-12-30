# shellcheck shell=sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/tls-lib.sh: what the tls-* host jobs share (plan 8.B). Sourced after `set -u` and JOB=<name>.
#   tls_setup <what prov-deps.sh builds...>   build everything, lay out $S, make certificates
#   up <fail|software> <module> [setting]     start nginx with that provider and fresh counters
#   down                                      stop it
#   gate <client...>                          run a client through tls-gate.sh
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
  cp "$D/nginx/objs/nginx" "$D/ossl/apps/openssl" "$B/slotshield-provstat" "$B/slotshield-provcheck" "$B/ss-tlsload" \
    "$ROOT/sw/provider/tools/tls-gate.sh" "$ROOT/sw/provider/tools/tls-certs.sh" "$S/bin/"
  cp "$D/ossl/libssl.so.3" "$D/ossl/libcrypto.so.3" "$B/slotshield.so" "$S/lib/"
  [ -z "${OQS_DIR:-}" ] || cp "$B/slotshield_swref.so" "$S/lib/"
  cp "$ROOT/sw/provider/conf/"* "$S/conf/"
  OPENSSL=$S/bin/openssl sh "$S/bin/tls-certs.sh" "$R/certs" localhost > "$W/certs.log" 2>&1 ||
    { cat "$W/certs.log"; die fail "no certificates"; }
  tail -n 1 "$W/certs.log"
  echo "SlotShield: X25519MLKEM768" > "$R/html/index.html"
  at "built ours"
}
ctl() { "$B/ss-fakectl" "$CTL" "$@"; }
conf() { # conf <policy> <module> [slot_wait_ms]: openssl-card.cnf as an operator would fill it in
  sed "s|/path/to/slotshield.so|$2|; s|/path/to/slotshield.stats|$STATS|; s|^on_card_failure = fail |on_card_failure = $1 |; s|^slot_wait_ms = 50|slot_wait_ms = ${3:-50}|" \
    "$S/conf/openssl-card.cnf" > "$R/conf/openssl.cnf"
  case $2 in *_swref.so) sed -i 's/provider=slotshield$/provider=slotshield_swref/' "$R/conf/openssl.cnf" ;; esac
}
up() { # KEEP=1 leaves the counters of the run before; WORKERS is 2 unless set
  conf "$@"
  [ -n "${KEEP:-}" ] || rm -f "$STATS"
  ctl new
  { [ "$(id -u)" != 0 ] || echo "user root;"
    sed "s/^worker_processes 2;/worker_processes ${WORKERS:-2};/" "$S/conf/nginx.conf"; } > "$R/conf/nginx.conf"
  rm -f "$R/logs/"*
  OPENSSL_CONF=$R/conf/openssl.cnf SS_FAKE_CTL=$CTL "$S/bin/nginx" -p "$R" -c conf/nginx.conf || return 1
  i=0
  while [ ! -s "$R/logs/nginx.pid" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  SERVER=$(cat "$R/logs/nginx.pid")
}
down() {
  [ -n "$SERVER" ] || return 0
  kill -QUIT "$SERVER" 2>/dev/null
  i=0
  while kill -0 "$SERVER" 2>/dev/null && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  SERVER=
}
check_start() { # slotshield-provcheck, as a service's start step runs it
  OPENSSL_CONF=$R/conf/openssl.cnf SS_FAKE_CTL=$CTL "$S/bin/slotshield-provcheck" 2> "$W/provcheck.err"
}
gate() {
  SS_GATE_STATS=$STATS SS_GATE_SERVER=$SERVER SS_GATE_INFO="$B/ss-fakectl $CTL info" SS_GATE_DEV=${GATE_DEV:-/dev/slotshield0} \
    sh "$S/bin/tls-gate.sh" "$@"
}
load() { "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" "$@"; }
count() { "$S/bin/slotshield-provstat" "$STATS" | sed -n "s/^$1=//p"; } # one of the provider's counters
logs() { echo "-- nginx's error log"; tail -n 40 "$R/logs/error.log" 2>/dev/null; }
