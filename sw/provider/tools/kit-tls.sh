#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# kit-tls.sh <step>: ss 8.C's checks of the provider on the real card (design 1829, "On the kit"). It
# runs on the bench host from run-driver.sh's tls-<step> modes, which have unpacked the archive, loaded
# the driver and checked the link; ci/host/tls-kit.sh rehearses every step on the card fake.
#   probe    what kind of machine is this? Reads only: CPU, clock, idle states, libraries, load
#   nist     every NIST ML-KEM-768 case and 1,000 random chains through OpenSSL, on the driver's count too
#   hands    N handshakes from each of the four clients, through the gate
#   ubuntu   Ubuntu's own nginx and OpenSSL, 1,000 handshakes through the gate (NGINX_DEB=<version>:<sha256>)
#   load     handshakes/s with 1, 2 and 4 workers on one core, for the card, liboqs and OpenSSL's ML-KEM
#   cost     CPU time per encapsulation, for the same three; and liboqs's speed against the 35,000 cycles
#            that the design allows the baseline
#   sleep    does a longer sleep before an encapsulation make it dearer? For liboqs and the card
#   kills    100 workers killed under load
#   reloads  20 reloads of nginx under load
#   resets   (debug driver) 100 card resets under load, with both policies
#   gone     the card taken away under load: the same server processes use it again once it is back. Also away
#            while they were idle, and a server started without it. Both policies
#   limit    (debug driver) how long a held card can hold up one operation, when signals arrive too
#   short    HAProxy with 8 threads, and OpenVPN with the card at both ends: do many threads of one process, and two
#            programs at once, work on the real driver? And what a chroot without the device looks like (plan 8.D; no resets)
#   haproxy  8 threads through the gate, 20 reloads under load, and up to 256 new threads at once
#   tunnels  OpenVPN: 100 sessions with one renegotiation each, then the same with the card at both ends
#   happens  (debug driver) `resets` and `gone` for HAProxy
#   vpnpens  (debug driver) OpenVPN beside another program's jobs, which the resets hit, and `gone` for OpenVPN
# KIT_S is the unpacked archive, KIT_TOOL the command for slotshield-tool, KIT_HELPER the root helper's,
# KIT_KERNEL the command that prints the kernel log since the driver was loaded, KIT_LOST the pattern of the
# driver's lines about a card that must not be used again.
# KIT_DEV and KIT_N (the handshakes of `hands`; the other counts shrink with it) have defaults for the kit.
# Prints ok/CHECK FAILED lines, KITTLS lines with what was measured, and last
#   KITTLS_RESULT step=<step> result=pass|fail checks=<n> errors=<n>       Exit 0 only for pass.
set -u
STEP=$1
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
: "${KIT_S:?}" "${KIT_TOOL:?}"
S=$KIT_S
HELPER=${KIT_HELPER:-}
GATE_DEV=${KIT_DEV:-/dev/slotshield0}
MODULE=${KIT_MODULE:-$S/lib/slotshield.so}
SRV_ENV=${KIT_ENV:-}
FULL=${KIT_N:-10000}
NEED=2.34 # the archive's STACK_NEEDS
W=$(mktemp -d "${TMPDIR:-/tmp}/kit-tls.XXXXXX") || exit 2
export TMPDIR="$W" # the gate's and the clients' scratch files go with ours, even if a signal ends them
R=$W/run STATS=$W/stats CONF_CHECK=$W/provcheck.err
INFO="$KIT_TOOL info"
. "$ROOT/sw/provider/tools/tls-serve.sh"
fresh() { :; }
N=0 BAD=0 LOADER= BG=
quit() { # our load, nginx, the scratch directory: on every way out. Background jobs of dash ignore SIGINT
  trap '' TERM INT HUP
  # shellcheck disable=SC2046
  for j in $LOADER $BG; do kill $j $(kids $j) 2>/dev/null; done
  # shellcheck disable=SC2086
  [ -z "$LOADER$BG" ] || wait $LOADER $BG 2>/dev/null # one that holds the card must be gone before the driver is unloaded
  down
  rm -rf "$W"
}
trap quit EXIT
trap 'exit 143' TERM INT HUP
is() { # is <what> <got> <wanted>
  N=$((N + 1))
  if [ "$2" = "$3" ]; then echo "ok   $1: $2"; else BAD=$((BAD + 1)); echo "CHECK FAILED $1: got $2, want $3"; fi
}
most() { # most <what> <got> <limit>
  N=$((N + 1))
  if [ "${2:-x}" -le "$3" ] 2>/dev/null; then echo "ok   $1: $2, limit $3"; else BAD=$((BAD + 1)); echo "CHECK FAILED $1: ${2:-nothing}, limit $3"; fi
}
safe() { # before the card is disturbed on purpose, and before the next round of that: has everything been right so far?
  # is() and most() only count. A step that goes on after a failed check would hide the state in which it failed
  [ $BAD = 0 ] || { note "ends here, because a check has failed"; return 1; }
}
note() { echo "KITTLS step=$STEP $*"; }
part() { # part <n>: n of the 10,000, scaled down with KIT_N, but at least 20
  x=$(($1 * FULL / 10000))
  if [ $x -lt 20 ]; then echo 20; else echo $x; fi
}
field() { sed -n "s/.* $1=\([^ ]*\).*/\1/p" "$2" | tail -n 1; }
driver() { sh -c "$INFO" 2>/dev/null | sed -n "s/.*$1 \([0-9]*\).*/\1/p" | head -n 1; }
start() { up "$@" || { is "${APP:-nginx} starts" no yes; logs; return 1; }; }
logs() { tail -n 20 "$R/logs/error.log" 2>/dev/null; }
nap() { # nap <least ms> <most ms>
  sleep "$(awk -v a="$1" -v b="$2" -v s="$(od -An -N4 -tu4 /dev/urandom)" 'BEGIN { srand(s); printf "%.3f", (a + rand() * (b - a)) / 1000 }')"
}

# --- a load that runs until it is told to stop -------------------------------------------------------
busy() { # busy <processes> <what>: rounds of 500 handshakes, one TLS_RESULT line each in $W/rounds.
         # Fails unless a round with handshakes ends within 30 s. Later rounds may fail; that is what we look at
  rm -f "$W/stop" "$W/broke"
  : > "$W/rounds"
  ( while [ ! -e "$W/stop" ]; do
      $C_ON "${KIT_LOAD:-$S/bin/ss-tlsload}" -C "$R/certs/ca.crt" -n 500 -P "$1" > "$W/round" 2>> "$W/load.err"
      grep '^TLS_RESULT ' "$W/round" >> "$W/rounds" || { : > "$W/broke"; break; } # a client that doesn't run: don't start it for ever
      grep -q ' handshakes=0 ' "$W/round" && sleep 0.2
    done ) &
  LOADER=$!
  i=0
  while [ ! -s "$W/rounds" ] && [ $i -lt 300 ] && kill -0 $LOADER 2>/dev/null; do sleep 0.1; i=$((i + 1)); done
  is "$2: the load runs" "$(grep -c '^TLS_RESULT .* handshakes=[1-9]' "$W/rounds" | sed 's/^[1-9].*/yes/')" yes
  [ -s "$W/rounds" ] && return 0
  # shellcheck disable=SC2046
  kill $LOADER $(kids $LOADER) 2>/dev/null
  wait $LOADER 2>/dev/null
  LOADER=
  tail -n 5 "$W/load.err"
  return 1
}
worked() { # worked <what>: after calm. "None lost" says something only about a load that the card served
  is "$1: the load ran to the end" $LIVE yes
  is "$1: handshakes under load, and the card did encapsulations" \
    "$([ "$DONE" -gt 0 ] && echo yes) $([ -n "$(rose encaps)" ] && echo yes)" "yes yes"
}
calm() { # let the round finish, and add up: DONE, LOST, SLOWEST. LIVE: it was still running when we came
  [ -n "$LOADER" ] || return 0
  LIVE=no
  if [ ! -e "$W/broke" ] && kill -0 $LOADER 2>/dev/null; then LIVE=yes; fi
  : > "$W/stop"
  wait $LOADER
  LOADER=
  # shellcheck disable=SC2046
  set -- $(awk '/^TLS_RESULT/ { for (i = 2; i <= NF; i++) { split($i, a, "="); v[a[1]] = a[2] }
                  h += v["handshakes"]; f += v["failed"]; if (v["max_us"] + 0 > m) m = v["max_us"] } END { print h + 0, f + 0, m + 0 }' "$W/rounds")
  DONE=$1 LOST=$2 SLOWEST=$3
}

# --- the machine --------------------------------------------------------------------------------------
cpus() { # the performance cores' first threads, but not CPU 0, which takes interrupts: "2 4 6 8"
  p=$(cat /sys/devices/cpu_core/cpus 2>/dev/null || cat /sys/devices/system/cpu/online)
  for r in $(echo "$p" | tr , ' '); do
    for x in $(seq "${r%-*}" "${r#*-}"); do
      t=$(cat "/sys/devices/system/cpu/cpu$x/topology/thread_siblings_list" 2>/dev/null || echo "$x")
      if [ "${t%%[-,]*}" = "$x" ] && [ "$x" != 0 ]; then echo "$x"; fi
    done
  done
}
split() { # one core for the server, up to four for the clients
  # shellcheck disable=SC2046
  set -- $(cpus)
  S_CPU=${1:-0}
  shift
  C_CPUS=$(echo "${1:-0} ${2:-} ${3:-} ${4:-}" | xargs | tr ' ' ,)
  ON="taskset -c $S_CPU"
  C_ON="taskset -c $C_CPUS"
}
# The cores' load, from two samples right around the client. The time comes from a clock and a core's work from
# the scheduler's own count (/proc/schedstat, 7th figure: ns in which it ran a program), because /proc/stat lost
# seconds on bc2 when a core slept a lot (hw run 594). An interrupt that finds a core idle isn't in it
load_of() { # load_of <cpu>[,<cpu>...]: percent of the client's time in which those cores ran something
  awk -v l=",$1," '
    FNR == 1 { f++; t[f] = $1 }
    /^cpu[0-9]/ && index(l, "," substr($1, 4) ",") { r[f] += $8; if (f == 1) n++ }
    END { if (n && t[2] > t[1]) printf "%.0f\n", 100 * (r[2] - r[1]) / n / (t[2] - t[1]) }' "$W/before" "$W/after"
}
CARD_RATE=${KIT_CARD_RATE:-7819} # encapsulations/s of build 1050's one engine alone (hw run 557); another image has another
bound_by() { # bound_by <side> <server's core busy, %> <clients' cores busy, %> <rate> <rate with fewer clients, or 0>:
  # what sets this rate? The rule, and what each word means: docs/hw/runs/hw-ss-8c.md, "What sets a rate"
  if [ "$2" -ge 95 ]; then echo server
  elif [ "$3" -ge 80 ] || [ "$5" = 0 ] || [ $((100 * $4)) -ge $((105 * $5)) ]; then echo clients
  elif [ "$1" = A ] && [ $((10 * $4)) -ge $((9 * CARD_RATE)) ]; then echo card
  else echo waiting; fi
}
window_ms() { awk 'FNR == 1 { t[++f] = $1 } END { printf "%.0f\n", (t[2] - t[1]) / 1e6 }' "$W/before" "$W/after"; }
stat_ms() { # stat_ms <cpu>: the same window by /proc/stat's count of that core, busy and idle together
  awk -v c="cpu$1" -v h="$(getconf CLK_TCK)" 'FNR == 1 { f++ }
    $1 == c && NF > 10 { for (i = 2; i <= 9; i++) s[f] += $i } END { printf "%.0f\n", (s[2] - s[1]) * 1000 / h }' "$W/before.stat" "$W/after.stat"
}
host() { note "host_load=$(cut -d' ' -f1 /proc/loadavg) nice=$(nice) mem_available_kib=$(sed -n 's/^MemAvailable: *\([0-9]*\).*/\1/p' /proc/meminfo)"; }

probe() {
  grep -m1 'model name' /proc/cpuinfo
  note "avx2=$(grep -qw avx2 /proc/cpuinfo && echo yes || echo no) aes=$(grep -qw aes /proc/cpuinfo && echo yes || echo no) cores=$(cpus | xargs | tr ' ' ,) p_cpus=$(cat /sys/devices/cpu_core/cpus 2>/dev/null) e_cpus=$(cat /sys/devices/cpu_atom/cpus 2>/dev/null) server_cpu=$S_CPU client_cpus=$C_CPUS"
  c=/sys/devices/system/cpu/cpu$S_CPU
  note "governor=$(cat $c/cpufreq/scaling_governor 2>/dev/null) preference=$(cat $c/cpufreq/energy_performance_preference 2>/dev/null) khz=$(cat $c/cpufreq/scaling_min_freq 2>/dev/null)-$(cat $c/cpufreq/scaling_max_freq 2>/dev/null) turbo_off=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo 2>/dev/null)"
  for d in "$c"/cpuidle/state*; do
    [ -r "$d/name" ] || continue
    note "idle_state=$(cat "$d/name") wakes_in_us=$(cat "$d/latency") off=$(cat "$d/disable")"
  done
  g=$(getconf GNU_LIBC_VERSION)
  g=${g#* }
  is "glibc $g is new enough for the archive ($NEED)" "$(printf '%s\n%s\n' "$NEED" "$g" | sort -V | head -n 1)" "$NEED"
  is "the archive's nginx runs" "$("$S/bin/nginx" -v 2>&1)" "nginx version: nginx/1.30.9"
  is "AVX2, for the baseline" "$(grep -qw avx2 /proc/cpuinfo && echo yes)" yes
  note "openssl=\"$(openssl version 2>/dev/null)\" $(awk '{ print "perf_event_paranoid=" $1 }' /proc/sys/kernel/perf_event_paranoid) schedstat=$([ -r /proc/2/schedstat ] && echo readable || echo no)"
  if command -v apt-cache > /dev/null; then
    apt-cache policy nginx | sed -n 's/^  Candidate: /KITTLS step=probe ubuntu_nginx=/p'
    apt-cache show nginx 2>/dev/null | grep -E '^(Version|SHA256|Depends):' | head -n 3
  fi
  if ss -Hltn 'sport = :8443' 2>/dev/null | grep -q .; then is "port 8443 is free" no yes; else is "port 8443 is free" yes yes; fi
  host
}

# --- does it work? --------------------------------------------------------------------------------------
nist() {
  mkdir "$W/t"
  a=$(driver submitted) b=$(driver completed)
  # shellcheck disable=SC2086
  env $SRV_ENV "$S/bin/ss-prov-test" kat "$MODULE" slotshield "$ROOT/verif/kat/vectors" "$W/t" > "$W/nist" 2>&1
  is "ss-prov-test kat: exit" $? 0
  tail -n 5 "$W/nist"
  STATS=$W/t/stats
  s=0
  for c in keygens encaps decaps checks selftests retries refused; do s=$((s + $(count $c))); done
  "$S/bin/slotshield-provstat" "$STATS" | xargs | sed "s/^/KITTLS step=nist /"
  is "the driver's submitted jobs are the provider's" $(($(driver submitted) - a)) $s
  is "and its completed ones" $(($(driver completed) - b)) $s
  is "no fallback, no retry" "$(count fallbacks) $(count retries)" "0 0"
}
through() { # through <what> <client...>
  w=$1
  shift
  gate "$@" > "$W/gate" 2>&1
  is "$w: the gate" $? 0
  grep -E '^(GATE|TLS)_RESULT' "$W/gate" || tail -n 20 "$W/gate"
}
hands() {
  start fail "$MODULE" || return
  through ss-tlsload "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n "$FULL" -P 4
  through s_client sh "$S/bin/s_client.sh" "$FULL" "$S/bin/openssl" "$R/certs/ca.crt"
  through Go "$S/bin/tlsgo" -ca "$R/certs/ca.crt" -n "$FULL"
  through oqs-provider "$S/bin/ss-tlsload34" -C "$R/certs/ca.crt" -n "$FULL" -P 4 -m "$S/lib34/oqsprovider" -l oqs-provider-0.12.0
}
ubuntu() { # a server that we didn't build; unpacked here, nothing installed
  if [ -z "${KIT_NGINX:-}" ]; then
    (cd "$W" && apt-get download "nginx=${NGINX_DEB%:*}" > apt.log 2>&1 && mv nginx_*.deb nginx.deb) || { is "apt-get download nginx" failed ok; cat "$W/apt.log"; return; }
    is "the package's sha256" "$(sha256sum < "$W/nginx.deb" | cut -d' ' -f1)" "${NGINX_DEB##*:}" 
    [ $BAD = 0 ] && dpkg -x "$W/nginx.deb" "$W/deb" || return
    KIT_NGINX=$W/deb/usr/sbin/nginx
  fi
  "$KIT_NGINX" -V 2>&1 | grep -E 'version|OpenSSL'
  mkdir "$R/tmp"
  cp -r "$S" "$W/stack" # its directories for temporary files are the system's: name our own
  { sed '/^http {/q' "$S/conf/nginx.conf"
    for x in client_body proxy fastcgi uwsgi scgi; do echo "    ${x}_temp_path tmp/$x;"; done
    sed '1,/^http {/d' "$S/conf/nginx.conf"; } > "$W/stack/conf/nginx.conf"
  A=$S S=$W/stack NGINX=$KIT_NGINX
  start fail "$MODULE" && through "Ubuntu's nginx" "$A/bin/ss-tlsload" -C "$R/certs/ca.crt" -n "$(part 1000)" -P 4
}

# --- how fast, and at what cost? ------------------------------------------------------------------------
sides() { # each side's name, policy, module and settings: A the card, B liboqs, C OpenSSL's own
  SET=
  case $1 in
    A) so=$MODULE prov=slotshield ;;
    B) so=${KIT_TWIN:-$S/lib/slotshield_swref.so} prov=slotshield_swref SET=${KIT_AVX2-require_avx2 = 1} ;;
    C) so=${KIT_NONE:-$W/none.so} prov=default ;; # no such module: OpenSSL goes on with its own ML-KEM
  esac
}
rates() {
  host
  # the cores' load must be the client's time only: the gate waits 2 s before it and up to 1 s after it
  cat > "$W/timed" <<END
cat /proc/stat > "$W/before.stat"
{ date +%s%N; cat "${KIT_SCHEDSTAT:-/proc/schedstat}"; } > "$W/before"
"\$@"
c=\$?
{ date +%s%N; cat "${KIT_SCHEDSTAT:-/proc/schedstat}"; } > "$W/after"
cat /proc/stat > "$W/after.stat"
exit \$c
END
  # is the scheduler's count there, and does it count? No other source would do (run 594)
  sh "$W/timed" taskset -c "$S_CPU" sh -c 'i=0; while [ $i -lt 300000 ]; do i=$((i + 1)); done'
  c=$(load_of "$S_CPU")
  is "the scheduler counts a busy core's time (/proc/schedstat)" "$([ "${c:-0}" -ge 50 ] && echo yes || echo "no: ${c:-nothing} percent")" yes
  [ "${c:-0}" -ge 50 ] || return
  for side in A B C; do
    sides $side
    for WORKERS in 1 2 4; do
      start fail "$so" || return
      load -n 50 -P 2 > /dev/null
      if [ $side = C ]; then # OpenSSL goes on without a provider that it can't load: so prove that ours isn't there
        check_start > "$W/check" && x=there || x="not there"
        [ ! -e "$STATS" ] || x="$x, and its counters are"
        is "side C: our provider isn't in it" "$x" "not there"
      fi
      was=
      if [ $WORKERS = 4 ]; then few="1 2 4 8"; else few="1 3 6 12"; fi # the last step doubles, to show whether the rate still rises
      for p in $few; do
        [ $side = C ] || mark
        if [ $side = A ]; then G=gate; else G=; fi # every rate of the card's has the gate's word for it
        # shellcheck disable=SC2086
        $G sh "$W/timed" $C_ON "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n "$(part 10000)" -P $p > "$W/rate" 2>&1
        is "side $side, $WORKERS workers, $p clients" $? 0
        if [ $side = B ]; then # and here that liboqs is, because OpenSSL's own would look just as good
          is "side B, $WORKERS workers, $p clients: liboqs did each one" "$(rose encaps fallbacks failures)" "encaps+$(field handshakes "$W/rate")"
        fi
        r=$(field per_s "$W/rate")
        c=$(load_of "$C_CPUS")
        # the cores' load says something only if it was taken while the client ran, on every side
        m=$(window_ms)
        d=$(awk -v m="$m" -v s="$(field seconds "$W/rate")" 'BEGIN { d = m - s * 1000; printf "%.0f", d < 0 ? -d : d }')
        most "side $side, $WORKERS workers, $p clients: ms between the client's time and the window of the cores' load" "$d" "${KIT_SLACK_MS:-500}"
        v=$(load_of "$S_CPU")
        case ${r:-x}${c:-x}${v:-x} in *[!0-9]*) is "a rate and the cores' load were measured" "$r $c $v" "numbers"; return ;; esac
        k=$(bound_by $side "$v" "$c" "$r" "${was:-0}")
        used=
        if [ $side = A ]; then used=" card_used=$((100 * r / CARD_RATE))%"; fi
        note "side=$side workers=$WORKERS clients=$p per_s=$r p50_us=$(field p50_us "$W/rate") p99_us=$(field p99_us "$W/rate") server_core_busy=$v% client_cores_busy=$c%$used limit=$k window_ms=$m by_proc_stat_ms=$(stat_ms "$S_CPU") moved=\"$([ $side = C ] || rose)\""
        was=$r
      done
      down
    done
  done
  host
}
clock() { # clock <side> <cpu>: the KEMCOST_RESULT line, with what helps to judge it.
  # net_ns = busy_ns - idle_ns, what the whole machine did more than in a pause: with the hard interrupts, which
  # host_ns leaves out. fastest_ghz is the core's; clock=low if the measured one is over 15% below it: then the
  # core was slower, or a multiplication takes this CPU more than the 3 cycles that ghz and cycles rest on.
  # No cycles for the card's side: the driver's threads may have run on cores with another clock
  m=${KIT_MAX_KHZ:-$(cat "/sys/devices/system/cpu/cpu$2/cpufreq/scaling_max_freq" 2>/dev/null)}
  awk -v side="$1" -v m="${m:-0}" '/^KEMCOST_RESULT/ {
    for (i = 2; i <= NF; i++) { split($i, a, "="); v[a[1]] = a[2]; if (side != "A" || a[1] != "cycles") l = l " " $i }
    print l, "net_ns=" v["busy_ns"] - v["idle_ns"], "fastest_ghz=" m / 1e6, "clock=" (!m ? "unknown" : v["ghz"] < 0.85 * m / 1e6 ? "low" : "ok") }' "$W/cost"
}
cost() {
  host
  for round in 1 2 3; do
    for side in A B C; do
      sides $side
      conf fail "$so"
      for p in 1 4; do
        n=$(part 40000)
        [ $side = A ] || n=$((n * 10))
        [ $side$p != A4 ] || n=$((n / 4))
        [ $p = 1 ] && at="taskset -c $S_CPU" || at="taskset -c $C_CPUS"
        # shellcheck disable=SC2086
        $at env $SRV_ENV OPENSSL_CONF="$R/conf/openssl.cnf" "$S/bin/ss-kemcost" -e $prov -n $n -P $p > "$W/cost" 2>&1
        is "side $side, $p at a time, round $round" $? 0
        clock $side "${at##*[ ,]}" | sed "s/^/KITTLS step=cost side=$side round=$round/"
        grep -q '^KEMCOST_RESULT' "$W/cost" || tail -n 5 "$W/cost"
        # The limit comes from SUPERCOP's figures for the bare library call (design 1829), so it is held against
        # that call. The KITTLS line above has the cycles of the whole path: OpenSSL, our provider, getrandom()
        if [ $side$p = B1 ]; then
          $at "$S/bin/ss-kemraw" -n $n > "$W/raw" 2>&1
          is "the bare liboqs call, round $round" $? 0
          sed -n "s/^KEMRAW_RESULT/KITTLS step=cost side=raw round=$round/p" "$W/raw"
          grep -q '^KEMRAW_RESULT' "$W/raw" || tail -n 5 "$W/raw"
          is "the code that liboqs chose, round $round" "$(field path "$W/raw")" "${KIT_PATH:-x86_64}"
          most "liboqs's cycles per bare encapsulation, round $round" "$(field cycles "$W/raw")" "${KIT_CYCLES:-35000}"
        fi
        if [ $side = A ] && [ -z "$SRV_ENV" ]; then is "both of the driver's threads were counted" "$(field threads "$W/cost")" 2; fi
      done
    done
  done
  host
}

sleep_cost() { # the tests of docs/hw/runs/hw-ss-8c.md, "What does sleeping cost?": <side> <processes> <us asleep>
  host
  for round in 1 2 3; do
    for x in "A 1 0" "A 4 0" "A 1 140" "A 1 512" "B 1 0" "B 1 140" "B 1 512" "B 4 140" "B 4 512"; do
      # shellcheck disable=SC2086
      set -- $x
      sides "$1"
      conf fail "$so"
      [ "$2" = 1 ] && at="taskset -c $S_CPU" || at="taskset -c $C_CPUS"
      # shellcheck disable=SC2086
      $at env $SRV_ENV OPENSSL_CONF="$R/conf/openssl.cnf" "$S/bin/ss-kemcost" -e $prov -n "$(part 4000)" -P "$2" -w "$3" > "$W/cost" 2>&1
      is "side $1, $2 at a time, $3 us asleep, round $round" $? 0
      clock "$1" "${at##*[ ,]}" | sed "s/^/KITTLS step=sleep side=$1 round=$round/"
      grep -q '^KEMCOST_RESULT' "$W/cost" || tail -n 5 "$W/cost"
    done
  done
  host
}

# --- what if something breaks? --------------------------------------------------------------------------
clean() { # clean <what>: is everything as before? the same nginx, and a run that the gate accepts
  through "$1, a clean run afterwards" "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n "$(part 1000)" -P 4
}
kills() {
  WORKERS=4
  start fail "$MODULE" || return
  load -n 50 -P 4 > /dev/null
  mark
  r=$(driver resets) t=$(driver timeouts)
  busy 3 kills || return
  k=0 tries=$(part 100)
  while [ $k -lt "$tries" ] && kill -0 $SERVER 2>/dev/null; do
    nap 20 100
    kill -KILL "$(workers | shuf -n 1)" 2>/dev/null && k=$((k + 1))
  done
  calm
  sleep 1
  note "killed=$k handshakes=$DONE failed=$LOST slowest_us=$SLOWEST moved=\"$(rose)\""
  is "workers killed" $k "$tries"
  worked kills
  most "connections lost, three clients with one each" "$LOST" $((3 * k))
  is "faults that the provider saw" "$(rose fallbacks retries busy slow failures downs)" ""
  is "the driver's resets and timeouts" "$(($(driver resets) - r)) $(($(driver timeouts) - t))" "0 0"
  is "nginx has its workers" "$(workers | wc -l)" 4
  is "nginx's log has every kill" "$(grep -c 'exited on signal 9' "$R/logs/error.log")" "$k"
  clean kills
}
reloads() {
  WORKERS=4 want=4 said='signal 1 (SIGHUP) received'
  if [ "${APP:-nginx}" = haproxy ]; then want=1 said='Reloading HAProxy'; fi
  start fail "$MODULE" || return
  load -n 50 -P 4 > /dev/null
  mark
  busy 3 reloads || return
  k=0
  while [ $k -lt 20 ]; do
    reload > "$W/reload" 2>&1 ||
      { is "reload $k" failed ok; cat "$W/reload"; }
    k=$((k + 1))
    nap 200 500
  done
  calm
  i=0
  while [ "$(workers | wc -l)" != $want ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  note "reloads=$k handshakes=$DONE failed=$LOST slowest_us=$SLOWEST moved=\"$(rose)\""
  worked reloads
  is "faults that the provider saw" "$(rose fallbacks retries busy slow failures downs)" ""
  is "the server reloaded each time" "$(grep -c "$said" "$R/logs/error.log")" 20
  is "only the new workers are left" "$(workers | wc -l)" $want
  clean reloads
}
resets() {
  WORKERS=4
  for policy in fail software; do
    safe || return
    start $policy "$MODULE" || return
    load -n 50 -P 4 > /dev/null
    mark
    busy 3 "$policy" || return
    $KIT_TOOL nudge "$(part 100)" > "$W/nudge" 2>&1
    is "$policy: slotshield-tool nudge" $? 0
    cat "$W/nudge"
    calm
    note "policy=$policy handshakes=$DONE failed=$LOST slowest_us=$SLOWEST moved=\"$(rose)\""
    worked "$policy"
    is "$policy: some jobs were on the card at a reset" "$([ -n "$(rose retries)" ] && echo yes)" yes
    if [ $policy = fail ]; then
      # the server can't answer without the card's half, so each of these is one alert and nothing else
      is "fail: handshakes lost are those whose retry failed too" "failures+$LOST" "$(x=$(rose failures); echo "${x:-failures+0}")"
      is "fail: no fallback" "$(rose fallbacks)" ""
    else
      is "software: no handshake lost" "$LOST" 0
      is "software: no failure" "$(rose failures)" ""
      last=$(sed -n 's/.*fallbacks=\([0-9]*\) so far.*/\1/p' "$R/logs/error.log" | tail -n 1)
      most "software: the log's last count of fallbacks" "${last:-0}" "$(count fallbacks)"
    fi
    clean "$policy: resets"
    down
  done
}
sound() { # may the card be used again? Only if the kernel log can be read and has none of the driver's lines about a lost card
  sleep 1 # the log catches up
  sh -c "$KIT_KERNEL" > "$W/kernel" 2>/dev/null
  if grep -E "$KIT_LOST" "$W/kernel"; then return 1; fi
  grep -q 'slotshield[0-9]*: SSPC v' "$W/kernel"
}
back() { # the card returns. If it can't, nothing may touch it again: the step ends
  sound
  c=$?
  is "$1: the driver let go of the card cleanly" $c 0
  [ $c = 0 ] || return 1
  $HELPER rescan > "$W/helper" 2>&1 && $HELPER drv-bind >> "$W/helper" 2>&1
  c=$?
  is "$1: the card is back" $c 0
  [ $c = 0 ] || { cat "$W/helper"; return 1; }
  i=0
  while [ ! -e "$GATE_DEV" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  sleep 1.5 # a card that was marked down is looked at again after a second
}
again() { # again <what> <process ids>: a clean run through the gate, by the same processes
  # with threads, one of them tries the card, and the policy serves the others until it has its answer
  if [ "${APP:-nginx}" != nginx ]; then load -n 1 > /dev/null; fi
  clean "$1"
  same "$1" "$2"
}
same() { # same <what> <process ids before>: did the server live on? A restart would hide what we want to see
  is "$1: the same server processes" "$(serving)" "$2"
}
# shellcheck disable=SC2046
serving() { echo "$SERVER" $(workers | sort -n); }
gone() {
  : "${KIT_KERNEL:?}" "${KIT_LOST:?}"
  WORKERS=4
  for policy in fail software; do
    start $policy "$MODULE" || return
    clean "$policy: before"
    safe || return
    pids=$(serving)
    mark
    busy 3 "$policy" || return
    $HELPER remove > "$W/helper" 2>&1
    is "$policy: the card is taken away under load" $? 0
    sleep 2
    t0=$(date +%s%3N)
    load -n 20 > "$W/without" 2>&1
    ms=$((($(date +%s%3N) - t0) / 20))
    calm
    note "policy=$policy handshakes=$DONE failed=$LOST slowest_us=$SLOWEST ms_each_without_card=$ms moved=\"$(rose)\""
    worked "$policy"
    if [ $policy = fail ]; then
      is "fail: handshakes without the card" "$(field handshakes "$W/without")" 0
      is "fail: what the client gets" "$(grep -o 'alert illegal parameter' "$W/without" | head -n 1)" "alert illegal parameter"
    else
      is "software: handshakes without the card" "$(field handshakes "$W/without")" 20
      is "software: none lost, not even at the moment itself" "$LOST" 0
      is "software: no failure" "$(rose failures)" ""
      most "software: the slowest handshake, us" "$SLOWEST" 400000
      gate "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n 20 > "$W/gate" 2>&1
      is "software: the gate rejects a run without the card" $? 1
      is "software: and says why" "$(grep '^GATE_RESULT' "$W/gate" | grep -oE 'no driver counters|20 fell back to software' | head -n 1 | sed 's/.*/yes/')" yes
      grep '^GATE_RESULT' "$W/gate"
    fi
    most "$policy: ms for a handshake without the card" "$ms" 250
    back "$policy" || return
    again "$policy: the card back after the load" "$pids"
    safe || return
    if [ $policy = fail ]; then # with software, the client would never notice
      $HELPER remove > "$W/helper" 2>&1
      is "fail: the card is taken away from an idle server" $? 0
      back "fail, idle" || return
      mark
      load -n 200 > "$W/idle" 2>&1
      is "fail: the card was away while the server was idle: handshakes" "$(field handshakes "$W/idle") $(field failed "$W/idle")" "200 0"
      is "fail: and the provider never took it for lost" "$(rose fallbacks failures downs)" ""
      again "fail: the card back after the idle time" "$pids"
      safe || return
    fi
    down
    $HELPER remove > "$W/helper" 2>&1
    is "$policy: the card is taken away, and no server runs" $? 0
    # a server starts while there is no card
    start $policy "$MODULE" || return
    check_start > "$W/check"
    is "$policy: slotshield-provcheck without the card" $? $([ $policy = fail ] && echo 1 || echo 0)
    load -n 20 > "$W/without" 2>&1
    is "$policy: handshakes of ${APP:-nginx} started without the card" "$(field handshakes "$W/without")" $([ $policy = fail ] && echo 0 || echo 20)
    pids=$(serving)
    back "$policy, started without it" || return
    again "$policy: started without the card, which then came" "$pids"
    safe || return
    down
  done
}
limit() { # the provider's promise is 150 ms for one operation, retries included
  for sig in none plain restart; do
    safe || return
    conf software "$MODULE"
    $KIT_TOOL hold > "$W/hold" 2>&1 &
    h=$!
    BG=$h
    sleep 0.2
    # shellcheck disable=SC2086
    env $SRV_ENV OPENSSL_CONF="$R/conf/openssl.cnf" "$S/bin/ss-kemcost" -e slotshield -n 2000 $([ $sig = none ] || echo "-s $sig") > "$W/cost" 2>&1
    is "signals $sig: exit" $? 0
    wait $h
    c=$?
    BG=
    is "signals $sig: the card was held, and the driver reset it" $c 0
    sed -n 's/^KEMCOST_RESULT/KITTLS step=limit/p' "$W/cost"
    # nginx's own handlers don't have SA_RESTART. A program whose handlers do waits until the driver gives up, after 1 s
    if [ $sig = restart ]; then most "signals restart: the slowest, us" "$(field max_us "$W/cost")" 1500000
    else most "signals $sig: the slowest, us" "$(field max_us "$W/cost")" 170000; fi
  done
  safe || return
  WORKERS=1
  start software "$MODULE" || return
  load -n 50 > /dev/null
  ( while [ ! -e "$W/enough" ] && kill -0 $SERVER; do kill -USR1 $(workers); sleep 0.01; done ) 2>/dev/null & # "reopen your logs"
  u=$!
  BG=$u
  $KIT_TOOL hold > "$W/hold" 2>&1 &
  h=$!
  BG="$u $h"
  sleep 0.2
  load -n 2000 > "$W/held" 2>&1
  is "nginx, signals: handshakes" $? 0
  wait $h
  c=$?
  BG=$u
  is "nginx, signals: the card was held, and the driver reset it" $c 0
  : > "$W/enough"
  wait $u
  BG=
  note "nginx signals=USR1 slowest_us=$(field max_us "$W/held") p50_us=$(field p50_us "$W/held")"
  most "nginx, signals: the slowest handshake, us" "$(field max_us "$W/held")" 200000
  clean limit
}

# --- HAProxy and OpenVPN (plan 8.D) -----------------------------------------------------------------------
BOTH="encaps keygens decaps"
threads() { # threads <n>: n new threads, and n clients that each do one handshake, all starting at the same moment
  # One server core can't show this: it does fewer handshakes a second than the card, so jobs would never queue. For
  # this one burst, well under a second, the server may use every core
  was=$ON clients=${KIT_CLIENTS:-$1}
  THREADS=$1 ON=
  start fail "$MODULE"
  c=$?
  THREADS=8 ON=$was
  [ $c = 0 ] || return
  mark
  first=$(count selftests)
  rm -f "$W/stop"
  ( while [ ! -e "$W/stop" ]; do sh -c "$INFO"; done > "$W/seen" 2>&1 ) &
  BG=$!
  $C_ON "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n "$clients" -P "$clients" > "$W/cold" 2>&1
  c=$?
  : > "$W/stop"
  wait $BG
  BG=
  is "$1 threads: ss-tlsload" $c 0
  first=$(($(count selftests) - first)) # a thread tests itself once, before its first handshake
  note "threads=$1 clients=$clients first_handshakes=$first within_s=$(field seconds "$W/cold") card_jobs_at_once=$(sed -n 's/.*inflight \([0-9]*\).*/\1/p' "$W/seen" | sort -n | tail -n 1) looks=$(grep -c inflight "$W/seen") p99_us=$(field p99_us "$W/cold") max_us=$(field max_us "$W/cold") moved=\"$(rose)\""
  # Whether they queued at the card, only card_jobs_at_once can say. The card fake holds one job at most, so there it
  # says nothing. The two checks below only reject a run that can't have been a burst:
  # - Half of the threads. If connections went to threads by pure chance, n of them would reach 63% of n threads on
  #   average (1 - 1/e), and any run may be a little below that. Half is 3 standard deviations below it for 64 threads and
  #   6 for 256, so a miss isn't chance: the clients were too few or HAProxy kept to a few threads
  # - A second. The card needs 65 ms for 256 threads' 512 jobs. Spread over more than a second, they would hardly meet
  is "$1 threads: at least half of them did a first handshake" "$([ $((2 * first)) -ge "$1" ] && echo yes || echo "$first")" yes
  most "$1 threads: ms for all of them" "$(awk -v s="$(field seconds "$W/cold")" 'BEGIN { if (s != "") printf "%.0f", 1000 * s }')" "${KIT_BURST_MS:-1000}"
  is "$1 threads: faults that the provider saw" "$(rose fallbacks retries busy slow failures downs)" ""
  down
}
haproxy() {
  APP=haproxy
  start fail "$MODULE" || return
  through "HAProxy, 8 threads" "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n "$FULL" -P 4
  down
  reloads
  down
  bursts
}
bursts() { for n in ${KIT_THREADS:-64 256}; do threads "$n"; done; }
tunnel() { # tunnel <what> <sessions>: with one renegotiation each
  rm -f "$W"/vpn-logs.*
  t_bad=$BAD
  t_from=$(($(wc -l < "$R/logs/error.log") + 1))
  VPN_KEEP="$W/vpn-logs"
  export VPN_KEEP
  through "$1" vpn "$2" 1
  unset VPN_KEEP
  if [ $BAD != $t_bad ]; then # OpenVPN repeats a handshake by itself: only its logs say which one, and why
    echo "== the servers' log from the start of this gate"
    tail -n "+$t_from" "$R/logs/error.log" | cut -c1-220
    echo "== the clients' logs"
    cat "$W"/vpn-logs.* | cut -c1-220
    echo "== the end of the logs"
  fi
  is "$1: new sessions and renegotiations" "$(sed -n 's/.* sessions=\([0-9]*\) renegotiations=\([0-9]*\) .*/\1 \2/p' "$W/gate")" "$2 $2"
}
tunnels() {
  APP=openvpn
  start fail "$MODULE" || return
  tunnel "OpenVPN, the card at the servers" "$(part 100)"
  is "the servers log each handshake" "$(grep -c 'Control Channel: .* agreement: X25519MLKEM768' "$R/logs/error.log")" $((2 * $(part 100)))
  VPN_CONF=$R/conf/openssl.cnf SS_GATE_OPS=$BOTH
  tunnel "OpenVPN, the card at both ends" "$(part 100)"
  VPN_CONF='' SS_GATE_OPS=''
}
short() {
  APP=haproxy
  start fail "$MODULE" || return
  through "HAProxy, 8 threads" "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n "$FULL" -P 4
  down
  bursts
  APP=openvpn
  start fail "$MODULE" || return
  VPN_CONF=$R/conf/openssl.cnf SS_GATE_OPS=$BOTH
  tunnel "OpenVPN, the card at both ends" 20
  VPN_CONF='' SS_GATE_OPS=''
  down
  for APP in haproxy openvpn; do hidden || return; done
}
hidden() { # what a chroot does to the device: it was there at the start, and a thread's first handshake can't find it.
           # A chroot needs root here, so the device's name is a link that goes away (the real chroot: tls-apps)
  ln -sf "$GATE_DEV" "$W/node"
  SET="device = $W/node"
  start fail "$MODULE" || { SET=; return 1; }
  SET=
  check_start
  is "$APP, the device's name is there at the start: slotshield-provcheck" $? 0
  rm "$W/node"
  if [ $APP = haproxy ]; then set -- load -n 4; else set -- vpn 4 0; fi
  VPN_WAIT=3 "$@" > "$W/hidden" 2>&1
  is "$APP, then it is gone: handshakes" "$(field handshakes "$W/hidden")" 0
  is "$APP: its log says why" "$(grep -o 'card down (No such file or directory)' "$R/logs/error.log" | head -n 1)" "card down (No such file or directory)"
  ln -s "$GATE_DEV" "$W/node"
  sleep 1.5 # the provider looks again once a second
  "$@" > "$W/hidden" 2>&1
  is "$APP, and back again: failed" "$(field failed "$W/hidden")" 0
  down
}
happens() {
  APP=haproxy
  resets
  safe && gone
}
vpn_busy() { # vpn_busy <sessions> <s>: in the background, each handshake within so many seconds
  ( VPN_WAIT=$2 vpn "$1" 1 > "$W/vpn" 2>&1 ) &
  LOADER=$!
}
vpn_done() { # LIVE: was it still running when we came?
  LIVE=no
  if kill -0 $LOADER 2>/dev/null; then LIVE=yes; fi
  wait $LOADER
  LOADER=
  DONE=$(field handshakes "$W/vpn") LOST=$(field failed "$W/vpn")
}
vpnpens() {
  : "${KIT_KERNEL:?}" "${KIT_LOST:?}"
  APP=openvpn
  few=$(part 40)
  for policy in fail software; do
    safe || return
    # Another program keeps the card busy beside OpenVPN, with counters of its own, so that the resets hit jobs. They
    # are its jobs: OpenVPN has one on the card for some 0.2 ms now and then, and resets come 5 to 50 ms apart. This shows
    # that OpenVPN works beside another program's resets, not that one of its own handshakes survives a reset. The line
    # says if one did meet a reset (retries)
    start $policy "$MODULE" || return
    sed "s|$STATS|$W/beside.stats|; s/^on_card_failure = fail/on_card_failure = software/" "$R/conf/openssl.cnf" > "$W/beside.cnf"
    mark
    r=$(driver resets)
    # shellcheck disable=SC2086
    $C_ON env $SRV_ENV OPENSSL_CONF="$W/beside.cnf" "$S/bin/ss-kemcost" -e slotshield -n 10000000 > "$W/beside" 2>&1 &
    BG=$!
    vpn_busy "$few" 10
    sleep 1
    $KIT_TOOL nudge "$(part 100)" > "$W/nudge" 2>&1
    is "$policy: slotshield-tool nudge" $? 0
    # shellcheck disable=SC2046
    kill $BG $(kids $BG) 2>/dev/null
    wait $BG 2>/dev/null
    BG=
    vpn_done
    note "policy=$policy resets=$(($(driver resets) - r)) handshakes=$DONE failed=$LOST retries=$(($(count retries) - m_retries)) moved=\"$(rose)\""
    is "$policy: sessions beside the resets" "$([ "${DONE:-0}" -gt 0 ] && echo yes)" yes
    if [ $policy = fail ]; then most "fail: handshakes lost, one per failure at most" "$LOST" "$(($(count failures) - m_failures))"
    else is "software: no handshake lost" "$LOST" 0; fi
    tunnel "$policy: after the resets" 20
    safe || return

    pids=$(serving)
    # The servers renegotiate after 3 s. A client that waits only 3 s for that can be stopped just before the answer comes,
    # which counts as lost (host run 36075). With fail most sessions wait in vain, so there the wait is short, and
    # nothing is concluded from the number lost. But in 8 s OpenVPN can also repeat a handshake that broke, and the client
    # would count the second one only. So with software the servers' work must be exactly one per handshake
    mark
    if [ $policy = software ]; then vpn_busy "$few" 8; else vpn_busy "$few" 3; fi
    sleep 3
    $HELPER remove > "$W/helper" 2>&1
    is "$policy: the card is taken away under load" $? 0
    vpn_done
    is "$policy: the sessions ran on" $LIVE yes
    note "policy=$policy without_card handshakes=$DONE failed=$LOST moved=\"$(rose)\""
    if [ $policy = software ]; then
      is "software: none lost, not even at the moment itself" "$LOST" 0
      is "software: none repeated either: encapsulations on the card and the CPU" "$(($(count encaps) - m_encaps + $(count fallbacks) - m_fallbacks))" "$DONE"
      is "software: no failure" "$(rose failures)" ""
      [ "$LOST" = 0 ] || tail -n 40 "$W/vpn"
    fi
    VPN_WAIT=3 vpn 4 0 > "$W/without" 2>&1
    is "$policy: handshakes without the card" "$(field handshakes "$W/without")" $([ $policy = fail ] && echo 0 || echo 4)
    back "$policy" || return
    tunnel "$policy: the card back" 20
    same "$policy: the card back" "$pids"
    down
  done
}

# scratch: why did host sim 36766 count 43 encapsulations for 40 handshakes?
why_logs() {
  echo "-- servers"; tail -n "+$t_from" "$R/logs/error.log" | grep -E 'Initial packet|soft reset|Control Channel|TLS Error|SIG|estart|card was|Inactiv' | cut -c1-200
  echo "-- clients"; grep -hE 'Initial packet|soft reset|Control Channel|TLS Error|SIG|estart|Inactiv' "$W"/vpn-logs.* | cut -c1-200
  echo "-- end"
}
why_clients() { for x in $(grep -l "$R/conf/openvpn-client-" /proc/[0-9]*/cmdline 2>/dev/null); do [ "$(readlink "${x%cmdline}exe")" = "$S/bin/openvpn" ] && x=${x#/proc/} && echo "${x%/cmdline}"; done; }
why() { # why <name> <times> <lost: yes|no> <none|hogs|servers|clients>
  j=0
  while [ $j -lt "$2" ]; do
    [ $(($(date +%s) - WHY0)) -lt 1200 ] || { echo "WHY no time left for $1 $j"; return; }
    start software "$MODULE" || return
    pids=$(serving)
    if [ "$3" = yes ]; then
      VPN_WAIT=3 vpn 4 0 > "$W/x" 2>&1; $HELPER remove; sleep 1; VPN_WAIT=3 vpn 4 0 > "$W/x" 2>&1
      back software || return
    fi
    H=
    case $4 in
      hogs) x=0; while [ $x -lt $((CPUS * 2)) ]; do sh -c 'while :; do :; done' & H="$H $!"; x=$((x + 1)); done ;;
      servers | clients) # aim: the pause begins 0 to 25 ms after a server sees a handshake begin, at most once in 6 s
        n0=$(($(wc -l < "$R/logs/error.log") + 1))
        ( tail -n "+$n0" -f "$R/logs/error.log" & T=$!; trap 'kill $T; exit' TERM; wait $T ) > "$W/tail" 2>/dev/null & TL=$!
        ( last=0 seen=0
          while :; do
            m=$(grep -cE 'Initial packet|soft reset' "$W/tail")
            now=$(date +%s)
            if [ "$m" -gt $seen ] && [ $((now - last)) -ge 6 ]; then
              nap 0 25
              if [ "$4" = servers ]; then p=$(workers); else p=$(why_clients); fi
              kill -STOP $p 2>/dev/null; echo "PAUSE $4 $(date +%s.%N | cut -c1-14) $(echo $p)"
              sleep 2.5; kill -CONT $p 2>/dev/null; last=$(date +%s)
              m=$(grep -cE 'Initial packet|soft reset' "$W/tail")
            fi
            seen=$m
            sleep 0.005
          done ) & H="$! $TL" ;;
    esac
    echo "WHY case=$1 lost=$3 with=$4 round=$j cpus=$CPUS of $(nproc) load=$(cut -d' ' -f1-3 /proc/loadavg | tr ' ' /) start=$(date +%s.%N | cut -c1-14)"
    tunnel "$1 $j" 20
    [ -z "$H" ] || { kill $H; wait $H; } 2>/dev/null; kill -CONT $(workers) $(why_clients) 2>/dev/null
    why_logs
    down
    j=$((j + 1))
  done
}
vpnwhy() {
  APP=openvpn
  WHY0=$(date +%s)
  # the processor share we really have: a container's quota, not the machine's cores
  CPUS=$(awk '$1 != "max" { n = int($1 / $2 + 0.5); print n < 1 ? 1 : n }' /sys/fs/cgroup/cpu.max 2>/dev/null)
  CPUS=${CPUS:-$(nproc)}
  [ "$CPUS" -le 8 ] || CPUS=8
  echo "WHY cpu.max=$(cat /sys/fs/cgroup/cpu.max 2>&1) nproc=$(nproc)"
  # no card goes away here. A client that ends right after its one handshake, then a gap, then the gate (2 s quiet + clients)
  for round in 1 2 3; do
    for d in 0 0.5 1 1.5 2 2.5 4; do
      [ $(($(date +%s) - WHY0)) -lt 1200 ] || { echo "WHY no time left"; return; }
      start software "$MODULE" || return
      from=$(($(wc -l < "$R/logs/error.log") + 1))
      vpn 4 0 > "$W/x" 2>&1
      echo "WHY case=gap-$d lost=no with=none round=$round start=$(date +%s.%N | cut -c1-14)"
      sleep $d
      tunnel "gap $d $round" 20
      t_from=$from
      why_logs
      down
    done
  done
}

split
mkdir -p "$R/conf" "$R/certs" "$R/html" "$R/logs"
if [ "$STEP" != probe ]; then
  OPENSSL=$S/bin/openssl sh "$S/bin/tls-certs.sh" "$R/certs" localhost > "$W/certs.log" 2>&1 || { cat "$W/certs.log"; exit 2; }
  echo "SlotShield: X25519MLKEM768" > "$R/html/index.html"
fi
case $STEP in
  probe | nist | hands | ubuntu | cost | kills | reloads | resets | gone | limit | short | haproxy | tunnels | happens | vpnpens | vpnwhy) $STEP ;;
  load) rates ;;
  sleep) sleep_cost ;;
  *) echo "kit-tls.sh: no step $STEP"; exit 2 ;;
esac
[ $BAD = 0 ] || logs
if [ $BAD = 0 ] && [ $N -gt 0 ]; then V=pass; else V=fail; fi
echo "KITTLS_RESULT step=$STEP result=$V checks=$N errors=$BAD"
[ $V = pass ]
