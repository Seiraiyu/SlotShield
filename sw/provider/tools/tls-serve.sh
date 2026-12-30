# shellcheck shell=sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# tls-serve.sh: start, stop and question an nginx that uses the provider. Sourced by the host jobs
# (ci/host/tls-lib.sh, the card fake) and by the bench script (kit-tls.sh, the card), so that both test
# the same way.
#   up <fail|software> <module> [slot_wait_ms]  start nginx with that provider and fresh counters
#   down                                        stop it
#   check_start                                 slotshield-provcheck, as a service's start step runs it
#   gate <client...>                            run a client through tls-gate.sh
#   load <arguments>                            ss-tlsload
#   count <name>, mark, rose [name...]          a counter of the provider's; how far they rose since mark
#   workers                                     the process IDs of nginx's workers
# The caller sets S (the unpacked archive), R (nginx's directory, with certs/), STATS (the counters'
# file), INFO (the command that prints the driver's counters) and CONF_CHECK (provcheck's messages), and
# defines fresh(), which runs before each start. Optional: WORKERS (2), KEEP=1 (keep the counters),
# SRV_ENV (settings for nginx's environment), ON (a prefix such as "taskset -c 3"), NGINX (another nginx),
# SET (more lines for the provider's settings), GATE_DEV.
SERVER=
conf() { # openssl-card.cnf as an operator would fill it in
  sed "s|/path/to/slotshield.so|$2|; s|/path/to/slotshield.stats|$STATS|; s|^on_card_failure = fail |on_card_failure = $1 |; s|^slot_wait_ms = 50|slot_wait_ms = ${3:-50}|" \
    "$S/conf/openssl-card.cnf" > "$R/conf/openssl.cnf"
  [ -z "${SET:-}" ] || sed -i "s|^answer_wait_ms|$SET\nanswer_wait_ms|" "$R/conf/openssl.cnf"
  case $2 in *_swref.so) sed -i 's/provider=slotshield$/provider=slotshield_swref/; s/^slotshield = /slotshield_swref = /' "$R/conf/openssl.cnf" ;; esac
}
up() { # no daemon: nginx stays in our process group, so whatever ends us ends it too
  conf "$@"
  [ -n "${KEEP:-}" ] || rm -f "$STATS"
  fresh
  { [ "$(id -u)" != 0 ] || echo "user root;"
    echo "daemon off;"
    sed "s/^worker_processes 2;/worker_processes ${WORKERS:-2};/; s/listen 8443/listen 127.0.0.1:8443/" "$S/conf/nginx.conf"; } > "$R/conf/nginx.conf"
  rm -f "$R/logs/"*
  # shellcheck disable=SC2086
  ${ON:-} env ${SRV_ENV:-} OPENSSL_CONF="$R/conf/openssl.cnf" "${NGINX:-$S/bin/nginx}" -p "$R" -e logs/error.log -c conf/nginx.conf \
    > "$R/logs/out" 2>&1 &
  SERVER=$!
  i=0
  while [ ! -s "$R/logs/nginx.pid" ]; do
    kill -0 $SERVER 2>/dev/null && [ $i -lt 100 ] || { cat "$R/logs/out" >&2; down; return 1; }
    sleep 0.1
    i=$((i + 1))
  done
}
down() {
  [ -n "$SERVER" ] || return 0
  kill -QUIT $SERVER 2>/dev/null
  i=0
  while kill -0 $SERVER 2>/dev/null && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  # shellcheck disable=SC2046
  kill -0 $SERVER 2>/dev/null && kill -KILL $(workers) $SERVER 2>/dev/null
  wait $SERVER 2>/dev/null
  SERVER=
}
check_start() {
  # shellcheck disable=SC2086
  env ${SRV_ENV:-} OPENSSL_CONF="$R/conf/openssl.cnf" "$S/bin/slotshield-provcheck" 2> "$CONF_CHECK"
}
gate() {
  SS_GATE_STATS=$STATS SS_GATE_SERVER=$SERVER SS_GATE_INFO=$INFO SS_GATE_DEV=${GATE_DEV:-/dev/slotshield0} \
    sh "$S/bin/tls-gate.sh" "$@"
}
load() { "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" "$@"; }
count() { "$S/bin/slotshield-provstat" "$STATS" | sed -n "s/^$1=//p"; }
COUNTS="encaps fallbacks retries busy slow refused failures downs"
mark() { for c in $COUNTS; do eval "m_$c=\$(count $c)"; done; }
rose() { # "encaps+2 retries+1": the counters that moved
  l=
  for c in ${*:-$COUNTS}; do
    d=$(($(count $c) - $(eval "echo \$m_$c")))
    [ $d = 0 ] || l="$l $c+$d"
  done
  echo "${l# }"
}
workers() { kids "$SERVER"; }
kids() { # kids <pid>
  for x in /proc/[0-9]*/stat; do
    read -r p _ _ pp _ 2>/dev/null < "$x" && [ "$pp" = "$1" ] && echo "$p"
  done
  :
}
