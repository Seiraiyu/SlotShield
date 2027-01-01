#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/tls-kit.sh: the bench script's rehearsal (plan 8.C). Every step of sw/provider/tools/kit-tls.sh
# runs here on the card fake with smaller counts, so that a kit session isn't the first time its lines are
# run. ss-fakectl stands in for slotshield-tool, and a script for the root helper. Then the runs that must
# fail. `tls-kit.sh apps` does it for the HAProxy and OpenVPN steps (plan 8.D).
# What it can't rehearse: speeds, AVX2, Ubuntu's nginx, the driver's threads, and a signal that
# restarts a system call. Subaya host lane, nightly.
# Ends with one line: REPO_CHECK name=tls-kit[-apps] result=pass|fail|error
set -u
JOB=tls-kit${1:+-$1}
. "$(dirname "$0")/tls-lib.sh"
if [ "${1:-}" = apps ]; then tls_setup nginx haproxy openvpn
else
  tls_setup oqs nginx oqsclient go
  clients
fi
cp "$B/ss-prov-test" "$S/bin/"
ctl new
: > "$W/device"
cat > "$W/helper" <<END
#!/bin/sh
c() { "$B/ss-fakectl" "$CTL" "\$@"; }
echo "\$1" >> "$W/helper-calls"
case \$1 in
  remove) c set open_err 2; c set mode 4; c set losses "\$(date +%s)"; rm -f "$W/device" ;; # the node goes: ENOENT
  rescan) ;;
  drv-bind) [ ! -e "$W/no-bind" ] || exit 1; c set mode 0; c set open_err 0; : > "$W/device" ;;
esac
END
K='bc2 kernel: slotshield 0000:85:00.0:'
echo "$K slotshield0: SSPC v4, engine image, 256 slots, interrupt mode, hold-off 20 us" > "$W/kernel"
if grep -qw avx2 /proc/cpuinfo; then LIBPATH=x86_64; else LIBPATH=c; fi # which code liboqs should choose here
eval "$(grep -E '^(WARN|OOPS)=' "$ROOT/sw/driver/run-driver.sh")" # the kit's own pattern
[ -n "$OOPS" ] || die error "no OOPS in run-driver.sh"
step() { # step <step> [setting...]
  s=$1
  shift
  : > "$W/helper-calls"
  env KIT_KERNEL="cat $W/kernel" KIT_LOST='slotshield .*: the card did not come back' KIT_OOPS="$OOPS" KIT_S="$S" KIT_TOOL="$B/ss-fakectl $CTL" KIT_HELPER="sh $W/helper" KIT_DEV="$W/device" KIT_MODULE="$FAKE" \
    KIT_ENV="SS_FAKE_CTL=$CTL" KIT_N=200 KIT_AVX2= KIT_CYCLES=10000000 KIT_SLACK_MS=1000 KIT_PATH=$LIBPATH KIT_NGINX="$S/bin/nginx" "$@" \
    sh "$ROOT/sw/provider/tools/kit-tls.sh" "$s" > "$W/$s.txt" 2>&1
}
red() { # red <what> <step> <the check that must fail> [setting...]
  w=$1 x=$2 c=$3
  shift 3
  if step "$x" "$@"; then echo "RED $w: passed"; BAD="$BAD red-$x"
  elif grep -q "^CHECK FAILED $c" "$W/$x.txt"; then echo "red: $w: $(grep -m1 "^CHECK FAILED $c" "$W/$x.txt")"
  else echo "RED $w: failed for another reason"; tail -n 20 "$W/$x.txt"; BAD="$BAD red-$x"; fi
}
removals() { # removals <what> <wanted>: after a check has failed, a step must not disturb the card again
  n=$(grep -c '^remove$' "$W/helper-calls")
  if [ "$n" = "$2" ]; then echo "red: $1: the card was taken away $n times"; else echo "RED $1: the card was taken away $n times, not $2"; BAD="$BAD red-removals"; fi
}
cat > "$W/deaf" <<END
#!/bin/sh
echo "inflight 0"; echo "submitted 5, completed 5, timeouts 0, resets 0"
END
cat > "$W/share" <<END
#!/bin/sh
case \$1 in
  nudge) "$B/ss-fakectl" "$CTL" "\$@" | sed "s/ with_jobs_in_flight=.*/\$(cat "$W/share-says")/" ;;
  *) exec "$B/ss-fakectl" "$CTL" "\$@" ;;
esac
END
shares() { # shares <step>: the log must say, for both policies, how many resets found a job (kit run 840 didn't)
  n=$(grep -c ' mode=nudge .* with_jobs_in_flight=[0-9]' "$W/$1.txt")
  if [ "$n" != 2 ]; then echo "RED $1: the share of resets that found a job is in the log $n times, not twice"; BAD="$BAD $1-share"; fi
}
BAD=
if [ "${1:-}" = apps ]; then
  # the fake is so slow that eight new threads at once can use up the default 100 ms, which the kit's card can't. And
  # 256 threads need 512 jobs, over a second
  sed -i 's/^answer_wait_ms = 100/answer_wait_ms = 10000/' "$S/conf/openssl-card.cnf"
  grep -q '^answer_wait_ms = 10000' "$S/conf/openssl-card.cnf" || die error "no answer_wait_ms to raise"
  for x in short haproxy tunnels happens vpnpens; do
    step $x KIT_THREADS="16 256" KIT_BURST_MS=10000 || BAD="$BAD $x"
    cat "$W/$x.txt"
    at "$x"
  done
  shares happens
  shares vpnpens
  : > "$W/share-says"
  red "resets without the figure" vpnpens "fail: at least 1 in 20 resets found a job on the card: got no figure" KIT_TOOL="sh $W/share"
  echo " with_jobs_in_flight=0" > "$W/share-says"
  red "resets that all met an empty card" happens "fail: at least 1 in 20 resets found a job on the card: got 0" KIT_TOOL="sh $W/share"
  red "no program beside OpenVPN" vpnpens "fail: the other program used the card during the resets" KIT_BESIDE=false
  "$B/ss-fakectl" "$W/dead" new && "$B/ss-fakectl" "$W/dead" set open_err 2 || die error "no fake card that can't be opened"
  cat > "$W/cpu" <<END
#!/bin/sh
SS_FAKE_CTL="$W/dead" exec "$S/bin/ss-kemcost" "\$@"
END
  chmod +x "$W/cpu"
  red "a program beside OpenVPN that did it all on the CPU" vpnpens "fail: the other program used the card during the resets" KIT_BESIDE="$W/cpu"
  n=$(grep '^KITTLS step=vpnpens policy=fail beside_' "$W/vpnpens.txt" | sed -n 's/.* beside_encaps=0 beside_fallbacks=\([0-9]*\).*/\1/p')
  if [ "${n:-0}" = 0 ]; then echo "RED: that program did nothing on the CPU either"; BAD="$BAD red-cpu"; fi
  # an error of the shell or of awk in the bench script must not hide in a pass
  if grep -E 'kit-tls.sh: ([0-9]+|line)|^[a-z]*awk: ' "$W"/*.txt; then BAD="$BAD shell-errors"; fi
  red "jobs that the driver never saw" tunnels "OpenVPN, the card at the servers: the gate" KIT_TOOL="sh $W/deaf"
  red "fewer clients than threads, so no burst" haproxy "16 threads: at least half of them" KIT_THREADS=16 KIT_CLIENTS=6
  red "handshakes spread out, so no burst" haproxy "16 threads: ms for all of them" KIT_THREADS=16 KIT_BURST_MS=1
  red "no provider, so the CPU did it" short "HAProxy, 8 threads: the gate" KIT_MODULE="$W/no.so"
  red "a card that never went away" vpnpens "fail: handshakes without the card" KIT_HELPER=true
  red "OpenVPN's gate fails" vpnpens "fail: after the resets: the gate" KIT_TOOL="sh $W/deaf"
  removals "OpenVPN's gate fails" 0
  # a cancelled run: SIGINT, which background jobs of a shell ignore, while OpenVPN's clients have the card open
  vpns() { # vpns [card]: our OpenVPN processes and what starts them; only clients that use the card
    for x in $(grep -lE "$W/kit-tls[.].*/openvpn-(client|server)-" /proc/[0-9]*/cmdline 2>/dev/null); do
      if [ "${1:-}" != card ]; then echo "$x"
      elif grep -q openvpn-client- "$x" 2>/dev/null; then tr '\0' '\n' 2>/dev/null < "${x%cmdline}environ" | grep '^OPENSSL_CONF=.*/openssl.cnf$'; fi
    done | wc -l
  }
  ctl new
  TMPDIR=$W KIT_S="$S" KIT_TOOL="$B/ss-fakectl $CTL" KIT_DEV="$W/device" KIT_MODULE="$FAKE" KIT_ENV="SS_FAKE_CTL=$CTL" KIT_N=200 \
    setsid env --default-signal=INT sh "$ROOT/sw/provider/tools/kit-tls.sh" tunnels > "$W/int.txt" 2>&1 &
  x=$!
  i=0
  while n=$(vpns card); [ "$n" = 0 ] && [ $i -lt 600 ] && kill -0 $x 2>/dev/null; do sleep 0.1; i=$((i + 1)); done
  if [ "$n" = 0 ]; then echo "RED: no OpenVPN client had the card"; BAD="$BAD red-no-client"; tail -n 20 "$W/int.txt"; fi
  kill -INT -$x
  wait $x
  n2=$(vpns)
  if [ "$n2" != 0 ]; then echo "RED: a cancelled run left $n2 OpenVPN processes"; BAD="$BAD red-cancel"; else echo "red: a cancelled run with $n clients on the card leaves nothing behind"; fi
  [ -z "$BAD" ] || die fail "$(echo $BAD)"
  out pass
  exit
fi
for x in nist hands ubuntu load cost sleep kills reloads resets gone limit; do
  step $x || BAD="$BAD $x"
  cat "$W/$x.txt"
  at "$x"
done
shares resets
step probe # this machine may lack AVX2 and be older than the bench host; nothing else may be wrong
cat "$W/probe.txt"
if grep '^CHECK FAILED' "$W/probe.txt" | grep -qv 'AVX2'; then BAD="$BAD probe"; fi
grep -q '^KITTLS_RESULT step=probe' "$W/probe.txt" || BAD="$BAD probe"
# an error of the shell or of awk in the bench script, such as sums on a number that isn't one, must not hide in a pass
if grep -E 'kit-tls.sh: ([0-9]+|line)|^[a-z]*awk: ' "$W"/*.txt; then BAD="$BAD shell-errors"; fi
red "jobs that the driver never saw" nist "the driver's submitted jobs" KIT_TOOL="sh $W/deaf"
# `gone` takes the card away from no server (fail, software), from an idle one, then under load (fail, software)
nth() { # nth <word>: how often the helper was called with it, in a script's text
  echo "\$(grep -c '^$1\$' '$W/helper-calls')"
}
cat > "$W/lazy" <<END
#!/bin/sh
[ "\$1" = remove ] && [ $(nth remove) -ge 3 ] && exit 0
sh "$W/helper" "\$1"
END
red "a card that never went away" gone "fail: handshakes without the card" KIT_HELPER="sh $W/lazy"
cat > "$W/restarts" <<END
#!/bin/sh
sh "$W/helper" "\$1" || exit
[ "\$1" = drv-bind ] && [ $(nth drv-bind) -ge 4 ] || exit 0
p=\$(for x in /proc/[0-9]*/exe; do [ "\$(readlink "\$x" 2>/dev/null)" = "$S/bin/nginx" ] && echo "\$x"; done | tr -dc '0-9\\n' | sort -n | tail -n 1)
kill -KILL "\$p" # the shell's own: this machine has no program of that name
END
red "a server that didn't live on" gone "fail: the card back after the load: the same server processes" KIT_HELPER="sh $W/restarts"
removals "a server that didn't live on" 4
red "a nudge that did nothing" resets "fail: some jobs were on the card" KIT_TOOL="sh $W/deaf"
red "liboqs that didn't load, so OpenSSL did its work" load "side B, 1 workers, 1 clients: liboqs did each one" KIT_TWIN="$W/no.so"
red "a side C that has our provider" load "side C: our provider isn't in it" KIT_NONE="$FAKE"
red "a load that doesn't run" kills "kills: the load runs" KIT_LOAD=false
red "the same with the card taken away" gone "fail: the load runs" KIT_LOAD=false
removals "a load that doesn't run" 3 # those with no server and an idle one; the fourth would be the first under load
: > "$W/still"
cat > "$W/halts" <<END
#!/bin/sh
[ -e "$W/halted" ] && exit 1 # one round, and then no more
: > "$W/halted"
exec "$S/bin/ss-tlsload" "\$@"
END
chmod +x "$W/halts"
red "a load that stops halfway" kills "kills: the load ran to the end" KIT_LOAD="$W/halts"
# a cancelled run: SIGINT reaches everything but the shell's background jobs, which ignore it
held() { grep -lz "^$CTL\$" /proc/[0-9]*/cmdline 2>/dev/null | while read -r x; do tr '\0' ' ' < "$x"; echo; done | grep -c ' hold $'; }
: > "$W/helper-calls"
KIT_S="$S" KIT_TOOL="$B/ss-fakectl $CTL" KIT_DEV="$W/device" KIT_MODULE="$FAKE" KIT_ENV="SS_FAKE_CTL=$CTL" KIT_N=200 KIT_AVX2='' \
  setsid env --default-signal=INT sh "$ROOT/sw/provider/tools/kit-tls.sh" limit > "$W/int.txt" 2>&1 &
x=$!
i=0
while [ "$(held)" = 0 ] && [ $i -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
if [ $i = 300 ]; then echo "RED: the card was never held"; BAD="$BAD red-hold"; fi
kill -INT -$x
wait $x
if [ "$(held)" != 0 ]; then echo "RED: a cancelled run left the program that holds the card"; BAD="$BAD red-cancel"; else echo "red: a cancelled run leaves nothing behind"; fi
ctl new
: > "$W/no-bind"
red "a card that can't be bound again" gone "fail, started without it: the card is back"
removals "a card that can't be bound again" 1
rm "$W/no-bind"
sh "$W/helper" drv-bind
sick() { # sick <the kernel's line> <remove|drv-bind> <n>: the line comes with the n-th of these calls. After it, nothing
         # may touch the card or its bus again (rev-8d2, B2)
  echo "$K slotshield0: SSPC v4, engine image, 256 slots, interrupt mode, hold-off 20 us" > "$W/kernel"
  sh "$W/helper" drv-bind
  cat > "$W/sick" <<END
#!/bin/sh
sh "$W/helper" "\$1" || exit
[ "\$1" != "$2" ] || [ $(nth "$2") != "$3" ] || echo "bc2 kernel: $1" >> "$W/kernel"
END
  red "$1, at $2 $3" gone ".*the kernel log is clean" KIT_HELPER="sh $W/sick"
  got=$(tail -n 1 "$W/helper-calls") n=$(grep -c "^$2\$" "$W/helper-calls")
  if [ "$got $n" != "$2 $3" ]; then echo "RED: after \"$1\" the card was touched again: $(tr '\n' ' ' < "$W/helper-calls")"; BAD="$BAD red-sick"; fi
}
sick 'slotshield 0000:85:00.0: the card did not come back from its soft reset (-110), STATUS 2' remove 1
sick 'BUG: kernel NULL pointer dereference, address: 0000000000000018' remove 1
sick 'WARNING: CPU: 3 PID: 77 at drivers/pci/remove.c:41 pci_stop_dev' drv-bind 3
sick 'Oops: general protection fault, probably for non-canonical address 0xdead' remove 4
sick 'INFO: task kit-tls blocked for more than 122 seconds.' drv-bind 4
echo "$K slotshield0: SSPC v4, engine image, 256 slots, interrupt mode, hold-off 20 us" > "$W/kernel"
sh "$W/helper" drv-bind
# what sets a rate? The rule of docs/hw/runs/hw-ss-8c.md, case by case
eval "$(sed -n '/^bound_by() {/,/^}/p' "$ROOT/sw/provider/tools/kit-tls.sh")"
CARD_RATE=7819
while read -r side v c r was want; do
  got=$(bound_by "$side" "$v" "$c" "$r" "$was")
  if [ "$got" = "$want" ]; then echo "ok   limit: $side $v $c $r $was: $got"; else echo "RED: limit: $side $v $c $r $was: $got, not $want"; BAD="$BAD limit"; fi
done <<END
B 99 75 4810 3750 server
B 95 85 4810 4800 server
B 94 60 4810 3750 clients
B 94 80 4810 4800 clients
B 60 40 1011 0 clients
B 60 40 1050 1000 clients
B 60 40 1049 1000 waiting
B 60 40 900 1000 waiting
A 60 40 3929 3900 waiting
A 60 40 7038 7000 card
A 60 40 7037 7000 waiting
A 96 40 7819 7800 server
END
red "a scheduler that doesn't count" load "the scheduler counts a busy core's time" KIT_SCHEDSTAT="$W/still"
red "a baseline that isn't fast enough" cost "liboqs's cycles per bare encapsulation" KIT_CYCLES=1000
red "a baseline without its AVX2 code" cost "the code that liboqs chose" KIT_PATH=other
step cost KIT_MAX_KHZ=99000000
grep -q ' side=B .*clock=low' "$W/cost.txt" || { echo "RED: a clock far below the core's fastest isn't flagged"; BAD="$BAD red-clock"; }
if grep ' side=A .* cycles=' "$W/cost.txt"; then echo "RED: a cycle count for the card's side"; BAD="$BAD red-cycles"; fi
n=$(grep -c '^KITTLS step=sleep .* sleep_us=512 ' "$W/sleep.txt")
[ "$n" = 9 ] || { echo "RED: $n lines with the long sleep, not 9"; BAD="$BAD sleep"; }
awk '/^KITTLS step=sleep .* processes=1 .* sleep_us=/ { for (i = 1; i <= NF; i++) if (split($i, a, "=") == 2) v[a[1]] = a[2]
  if (v["per_s"] * v["sleep_us"] > 1000000) { print "RED: it did not sleep: " $0; bad = 1 } } END { exit bad }' "$W/sleep.txt" || BAD="$BAD sleep"
at "done"
[ -z "$BAD" ] || die fail "$(echo $BAD)"
out pass
