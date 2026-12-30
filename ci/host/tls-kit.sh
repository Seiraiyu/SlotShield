#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/tls-kit.sh: the bench script's rehearsal (plan 8.C). Every step of sw/provider/tools/kit-tls.sh
# runs here on the card fake with smaller counts, so that a kit session isn't the first time its lines are
# run. ss-fakectl stands in for slotshield-tool, and a script for the root helper. Then three runs that must
# fail. What it can't rehearse: speeds, AVX2, Ubuntu's nginx, the driver's threads, and a signal that
# restarts a system call. Subaya host lane, nightly.
# Ends with one line: REPO_CHECK name=tls-kit result=pass|fail|error
set -u
JOB=tls-kit
. "$(dirname "$0")/tls-lib.sh"
tls_setup oqs nginx oqsclient go
clients
cp "$B/ss-prov-test" "$S/bin/"
ctl new
: > "$W/device"
cat > "$W/helper" <<END
#!/bin/sh
c() { "$B/ss-fakectl" "$CTL" "\$@"; }
case \$1 in
  remove) c set open_err 2; c set mode 4; c set losses "\$(date +%s)"; rm -f "$W/device" ;; # the node goes: ENOENT
  rescan) ;;
  drv-bind) c set mode 0; c set open_err 0; : > "$W/device" ;;
esac
END
step() { # step <step> [setting...]
  s=$1
  shift
  env KIT_S="$S" KIT_TOOL="$B/ss-fakectl $CTL" KIT_HELPER="sh $W/helper" KIT_DEV="$W/device" KIT_MODULE="$FAKE" \
    KIT_ENV="SS_FAKE_CTL=$CTL" KIT_N=200 KIT_AVX2= KIT_CYCLES=10000000 KIT_NGINX="$S/bin/nginx" "$@" \
    sh "$ROOT/sw/provider/tools/kit-tls.sh" "$s" > "$W/$s.txt" 2>&1
}
BAD=
for x in nist hands ubuntu load cost kills reloads resets gone limit; do
  step $x || BAD="$BAD $x"
  cat "$W/$x.txt"
  at "$x"
done
step probe # this machine may lack AVX2 and be older than the bench host; nothing else may be wrong
cat "$W/probe.txt"
if grep '^CHECK FAILED' "$W/probe.txt" | grep -qv 'AVX2'; then BAD="$BAD probe"; fi
grep -q '^KITTLS_RESULT step=probe' "$W/probe.txt" || BAD="$BAD probe"
# a shell error in the bench script, such as sums on a number that isn't one, must not hide in a pass
if grep -E 'kit-tls.sh: ([0-9]+|line)' "$W"/*.txt; then BAD="$BAD shell-errors"; fi
red() { # red <what> <step> <the check that must fail> [setting...]
  w=$1 x=$2 c=$3
  shift 3
  if step "$x" "$@"; then echo "RED $w: passed"; BAD="$BAD red-$x"
  elif grep -q "^CHECK FAILED $c" "$W/$x.txt"; then echo "red: $w: $(grep -m1 "^CHECK FAILED $c" "$W/$x.txt")"
  else echo "RED $w: failed for another reason"; tail -n 20 "$W/$x.txt"; BAD="$BAD red-$x"; fi
}
cat > "$W/deaf" <<END
#!/bin/sh
echo "inflight 0"; echo "submitted 5, completed 5, timeouts 0, resets 0"
END
red "jobs that the driver never saw" nist "the driver's submitted jobs" KIT_TOOL="sh $W/deaf"
red "a card that never went away" gone "fail: handshakes without the card" KIT_HELPER=true
red "a nudge that did nothing" resets "fail: some jobs were on the card" KIT_TOOL="sh $W/deaf"
at "done"
[ -z "$BAD" ] || die fail "$(echo $BAD)"
out pass
