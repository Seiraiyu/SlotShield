# shellcheck shell=sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# tls-serve.sh: start, stop and question a server that uses the provider: nginx, or with APP=haproxy or
# APP=openvpn one of those. Sourced by the host jobs
# (ci/host/tls-lib.sh, the card fake) and by the bench script (kit-tls.sh, the card), so that both test
# the same way.
#   up <fail|software> <module> [slot_wait_ms]  start the server with that provider and fresh counters
#   down                                        stop it
#   check_start                                 slotshield-provcheck, as a service's start step runs it
#   gate <client...>                            run a client through tls-gate.sh
#   load <arguments>                            ss-tlsload
#   count <name>, mark, rose [name...]          a counter of the provider's; how far they rose since mark
#   workers                                     the process IDs of the server's workers
#   reload                                      new workers with the same configuration (not OpenVPN)
#   vpn <sessions> <renegotiations>             sessions with the OpenVPN servers: a client for gate
#   forget                                      OpenVPN's servers end their sessions, as after a client's goodbye.
#                                               The processes stay. Fails if their log doesn't say within 10 s that all did
#   log_end, broken <log_end>                   the last line of the server's log; how many handshakes OpenVPN's
#                                               servers have broken off since that line
#   checked <command...>                        that command behind slotshield-start.sh, for 5 s at most
# The caller sets S (the unpacked archive), R (nginx's directory, with certs/), STATS (the counters'
# file), INFO (the command that prints the driver's counters) and CONF_CHECK (provcheck's messages), and
# defines fresh(), which runs before each start. Optional: WORKERS (2), KEEP=1 (keep the counters),
# SRV_ENV (settings for nginx's environment), ON (a prefix such as "taskset -c 3"), NGINX (another nginx),
# SET (more lines for the provider's settings), GATE_DEV; THREADS (8) and MORE (more lines for the global
# section, HAProxy); PAIRS (4), one server and one port pair each, and MORE (more lines, OpenVPN's servers); START
# (a prefix for the server, such as slotshield-start.sh); NS (a prefix such as "unshare -r").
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
  up_${APP:-nginx}
  SERVER=$!
  i=0
  while ! ready_${APP:-nginx}; do
    kill -0 $SERVER 2>/dev/null && [ $i -lt 100 ] || { cat "$R/logs/out" >&2; down; return 1; }
    sleep 0.1
    i=$((i + 1))
  done
}
up_nginx() {
  # shellcheck disable=SC2086
  ${ON:-} env ${SRV_ENV:-} OPENSSL_CONF="$R/conf/openssl.cnf" "${NGINX:-$S/bin/nginx}" -p "$R" -e logs/error.log -c conf/nginx.conf \
    > "$R/logs/out" 2>&1 &
}
ready_nginx() { [ -s "$R/logs/nginx.pid" ]; }
up_haproxy() { # exec: $! must be haproxy, not a shell whose end would leave it running beside the next one
  cat "$R/certs/server.crt" "$R/certs/server.key" > "$R/certs/server.pem"
  sed "s|/path/to/server.pem|$R/certs/server.pem|; s|^    nbthread 8|    nbthread ${THREADS:-8}\\n${MORE:-}|" "$S/conf/haproxy.cfg" > "$R/conf/haproxy.cfg"
  # shellcheck disable=SC2086
  (exec ${ON:-} ${NS:-} env ${SRV_ENV:-} OPENSSL_CONF="$R/conf/openssl.cnf" ${START:-} "$S/bin/haproxy" -W -f "$R/conf/haproxy.cfg") \
    > "$R/logs/error.log" 2>&1 &
  cp /dev/null "$R/logs/out"
}
ready_haproxy() { [ "$(loaded)" -gt 0 ]; }
loaded() { cat "$R/logs/error.log" 2>/dev/null | grep -c 'Loading success'; } # one line for the start and one per reload
up_openvpn() { # one server per pair, all children of one shell, which is $SERVER
  k=0
  while [ $k -lt "${PAIRS:-4}" ]; do
    for e in server client; do
      sed "s|/path/to/|$R/certs/|; s/^\\(.port\\) 1600\\([01]\\)/\\1 160$k\\2/" "$S/conf/openvpn-$e.conf" > "$R/conf/openvpn-$e-$k.conf"
    done
    printf '%b' "${MORE:-}" >> "$R/conf/openvpn-server-$k.conf"
    k=$((k + 1))
  done
  ( k=0
    while [ $k -lt "${PAIRS:-4}" ]; do
      # shellcheck disable=SC2086
      ${ON:-} ${NS:-} env ${SRV_ENV:-} OPENSSL_CONF="$R/conf/openssl.cnf" ${START:-} "$S/bin/openvpn" --config "$R/conf/openvpn-server-$k.conf" --machine-readable-output \
        >> "$R/logs/error.log" 2>&1 &
      k=$((k + 1))
    done
    wait ) > "$R/logs/out" 2>&1 &
}
ready_openvpn() { # its log may not be there yet, and then grep counts nothing at all
  n=$(grep -c 'link local (bound)' "$R/logs/error.log" 2>/dev/null)
  [ "${n:-0}" -ge "${PAIRS:-4}" ]
}
vpn() {
  # shellcheck disable=SC2086
  VPN_ENV=${SRV_ENV:-} VPN_CONF=${VPN_CONF:-} ${C_ON:-} sh "$S/bin/vpn-load.sh" "$S/bin/openvpn" "$R/conf/openvpn-client-" "${PAIRS:-4}" "$@"
}
forget() {
  # A server that missed the goodbye (the client left before the server was fully up, or just vanished) wants new keys
  # after reneg-sec and calls the client again and again. A new client then lands in such an attempt, and if that one's
  # time runs out, the server makes the handshake twice. SIGUSR1 is the restart that a goodbye causes too
  again=$(settled) || return 1 # a server in its pause of 1 s after a goodbye could miss the signal
  # shellcheck disable=SC2046
  kill -USR1 $(workers) && [ "$(settled $((again + ${PAIRS:-4})))" = $((again + ${PAIRS:-4})) ]
}
settled() { # settled [n]: wait until all servers listen, after n restarts or more; print how many it were
  i=0
  while [ $i -lt 100 ]; do
    a=$(grep -c 'process restarting' "$R/logs/error.log")
    if [ "$a" -ge "${1:-0}" ] && [ "$(grep -c 'link local (bound)' "$R/logs/error.log")" = $((a + ${PAIRS:-4})) ]; then
      echo "$a"
      return
    fi
    sleep 0.1
    i=$((i + 1))
  done
  return 1
}
log_end() { wc -l < "$R/logs/error.log"; }
broken() { tail -n "+$(($1 + 1))" "$R/logs/error.log" | grep -c 'TLS handshake failed'; }
reload() {
  case ${APP:-nginx} in
    nginx)
      # shellcheck disable=SC2086
      env ${SRV_ENV:-} OPENSSL_CONF="$R/conf/openssl.cnf" "$S/bin/nginx" -p "$R" -e logs/error.log -c conf/nginx.conf -s reload ;;
    haproxy) # the master starts itself anew, and says when the new worker is ready
      n=$(loaded) i=0
      kill -USR2 $SERVER || return 1
      while [ "$(loaded)" -le "$n" ]; do
        [ $i -lt 100 ] || return 1
        sleep 0.1
        i=$((i + 1))
      done ;;
  esac
}
checked() { # the start step in front of a server that must not start
  # shellcheck disable=SC2086
  env ${SRV_ENV:-} OPENSSL_CONF="$R/conf/openssl.cnf" timeout 5 sh "$S/bin/slotshield-start.sh" "$@"
}
down() {
  [ -n "$SERVER" ] || return 0
  case ${APP:-nginx} in
    nginx) kill -QUIT $SERVER 2>/dev/null ;;
    haproxy) kill -TERM $SERVER 2>/dev/null ;;
    # shellcheck disable=SC2046
    openvpn) kill -TERM $(workers) 2>/dev/null ;;
  esac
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
gate() { # the gate is another process, which can't call vpn
  if [ "$1" = vpn ]; then
    shift
    set -- ${C_ON:-} sh "$S/bin/vpn-load.sh" "$S/bin/openvpn" "$R/conf/openvpn-client-" "${PAIRS:-4}" "$@"
  fi
  VPN_ENV=${SRV_ENV:-} VPN_CONF=${VPN_CONF:-} SS_GATE_OPS=${SS_GATE_OPS:-} SS_GATE_STATS=$STATS SS_GATE_SERVER=$SERVER SS_GATE_INFO=$INFO SS_GATE_DEV=${GATE_DEV:-/dev/slotshield0} \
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
