#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/sw-build.sh: the sw-build check (design 1765, "Testing"; plan 6.A Task 20). Runs on
# Subaya's host lane, no hardware, no kernel:
#   1. sw/lib builds with -Wall -Wextra -Werror (sw/lib/build.sh): libslotshield.a and .so,
#      ss-ring-test, ss-lib-test and slotshield-tool;
#   2. ss-ring-test: the driver's ring core (sw/driver/ss_ring.c) on the card fake;
#   3. ss-lib-test: every NIST ML-KEM-768 case, 300 random chains and a batch through the
#      library, the ring core and ss 5's engine program (the fake engine);
#   4. slotshield-tool --fake in every mode (recover: plan 6.C's debug hold on the fake), and two reds: kat on a
#      loopback card, and hold with nobody else's jobs to hold.
#      ss-ct-test stats: the timing test's statistics (plan CT.A; the rest is ct-harness.sh).
#   5. sw/driver/run-driver_test.sh: the bench script and its bootstrap against fakes (plan 6.C).
# Ends with one line: REPO_CHECK name=sw-build result=pass|fail|error
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
O=$ROOT/sw/lib/out
SEED=${CI_SEED:-1}
out() { echo "REPO_CHECK name=sw-build result=$1${2:+ detail=$2}"; }

CC=$(command -v cc || command -v gcc || command -v clang || true)
if [ -z "$CC" ]; then
  out error "no C compiler (cc, gcc or clang) on the host image"
  exit 1
fi
echo "compiler: $CC: $("$CC" --version 2>&1 | head -n 1)"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/sw-build.XXXXXX") || { out error "mktemp failed"; exit 1; }

if ! CC=$CC sh "$ROOT/sw/lib/build.sh"; then
  out fail "sw/lib does not build cleanly"
  exit 1
fi
if ! "$O/ss-ring-test" > "$TMP/ring.txt" 2>&1 || ! grep -q '^RING_RESULT .*errors=0$' "$TMP/ring.txt"; then
  cat "$TMP/ring.txt"
  out fail "ss-ring-test"
  exit 1
fi
grep '^RING_RESULT' "$TMP/ring.txt"
if ! "$O/ss-lib-test" "$ROOT/verif/kat/vectors" 300 "$SEED" > "$TMP/lib.txt" 2>&1 \
   || ! grep -q '^LIB_RESULT .*errors=0$' "$TMP/lib.txt"; then
  cat "$TMP/lib.txt"
  out fail "ss-lib-test (seed $SEED)"
  exit 1
fi
grep '^LIB_RESULT' "$TMP/lib.txt"
# ss CT (design 1827): the timing harness's statistics. Whole comparisons are ct-harness's (nightly)
if ! "$O/ss-ct-test" stats "$TMP" "$SEED" > "$TMP/ct.txt" 2>&1 || ! grep -q '^CT_RESULT part=stats .*errors=0$' "$TMP/ct.txt"; then
  cat "$TMP/ct.txt"
  out fail "ss-ct-test stats"
  exit 1
fi
grep -E '^CT_RESULT|^no difference|^predicted' "$TMP/ct.txt"

T="$O/slotshield-tool --vectors $ROOT/verif/kat/vectors --seed $SEED"
n=0
while read -r fake mode arg; do
  n=$((n + 1))
  # shellcheck disable=SC2086
  if ! $T --fake "$fake" $mode $arg > "$TMP/tool-$n.txt" 2>&1 \
     || ! grep -q "^SSLIB_RESULT mode=${mode%% *} .*errors=0$" "$TMP/tool-$n.txt"; then
    cat "$TMP/tool-$n.txt"
    out fail "slotshield-tool --fake $fake $mode $arg"
    exit 1
  fi
  grep '^SSLIB_RESULT' "$TMP/tool-$n.txt"
done <<EOF
engine info
engine kat
engine chains 50
engine statuses
loopback loop 32
loopback rate 20000
engine rate 200
loopback latency 2000
loopback procs 2 rate 2000
loopback times 2000
loopback times-low 200
loopback holdoff 20
engine engines
engine engines-on 0x05
engine engine-reset 3
engine stream 200
engine stream 48 decaps
engine calls 200
engine alone 10
engine scale 4
engine engine-resets 12
engine engine-resets-lib 8
engine engine-resets-apart 12
engine engine-resets-idle 8
loopback idle 5
engine idle 2
loopback recover
engine latency 50
engine cycles 30
engine reset 20
engine nudge 5
engine kill 100
engine procs 4 chains 20
engine ct-sweep 2
EOF
# Cards with a fault: the mode must fail, and say why (plan 7.E)
while IFS='|' read -r fake mode text; do
  # shellcheck disable=SC2086
  if $T --fake "$fake" $mode > "$TMP/bad.txt" 2>&1 || ! grep -Eq "^CHECK FAILED .*$text" "$TMP/bad.txt"; then
    cat "$TMP/bad.txt"
    out fail "slotshield-tool --fake $fake $mode didn't fail with: $text"
    exit 1
  fi
  echo "ok   $fake $mode: $text"
done <<EOF
engine:miscount|engine-resets 12|the engines computed [0-9]+ answers, and the programs got
engine:miscount|scale 4|1 engines: [0-9]+ answers computed, [0-9]+ right ones
engine:harsh|engine-resets 12|12 resets, 0 of them of an engine without a job, failed 36 jobs
engine:harsh|engine-resets-apart 12|one engine reset failed 3 jobs, and an engine holds two
engine:neighbour|engine-resets-idle 8|8 resets, 0 of them of an engine without a job, failed 8 jobs
engine:harsh|engine-resets-lib 8|8 resets, 0 of them of an engine without a job, failed 24 jobs
EOF
# The two headline figures as they are printed: the rate against this script's own clock, and the quantiles against
# the times in the files
F=$TMP/figures
mkdir "$F"
W0=$(date +%s.%N)
$T --fake engine stream 1000 > "$F/stream.txt" 2>&1 || true
W1=$(date +%s.%N)
if ! awk -v a="$W0" -v b="$W1" '/^SSLIB_RESULT mode=stream .*jobs=1000 .*errors=0$/ {
       for (i = 1; i <= NF; i++) if (sub(/^jobs_per_s=/, "", $i)) s = 1000 / $i
       wall = b - a
       printf "FIGURES stream: %.2f s of traffic by its rate, %.2f s by the clock around it\n", s, wall
       ok = s <= wall && s >= 0.6 * wall } END { exit !ok }' "$F/stream.txt"; then
  cat "$F/stream.txt"
  out fail "stream's jobs_per_s doesn't fit the clock"
  exit 1
fi
$T --fake engine --out "$F" alone 100 > "$F/alone.txt" 2>&1 || true
for op in keygen encaps decaps; do
  sort -n "$F/alone-$op.txt" | awk 'NR == 51 { a = $1 } NR == 91 { b = $1 } NR == 100 { c = $1 }
    END { printf "p50_us=%.1f p90_us=%.1f p99_us=%.1f \n", a / 1000, b / 1000, c / 1000 }' > "$F/want.txt"
  if ! grep "^ALONE op=$op calls=100 " "$F/alone.txt" | grep -qF "$(cat "$F/want.txt")" \
     || ! grep '^SSLIB_RESULT mode=alone ' "$F/alone.txt" \
        | grep -qF "${op}_p50_us=$(sed 's/p50_us=\([^ ]*\) .*/\1/' "$F/want.txt") ${op}_p99_us=$(sed 's/.*p99_us=\([^ ]*\) .*/\1/' "$F/want.txt")"; then
    cat "$F/alone.txt" "$F/want.txt"
    out fail "alone's quantiles for $op aren't those of its times"
    exit 1
  fi
done
echo "ok   alone: the printed quantiles are those of the times it wrote"
# ct and ct-judge. Four runs side by side, about 10 s each: a comparison and its repeat; inject with
# dec's number written into its header, which makes it a dec run with a detection; and known, found
# but with nowhere to write its samples
for x in "a $SEED dec" "b $((SEED + 1)) dec" "leak $((SEED + 1)) inject" "nowhere $SEED known"; do
  # shellcheck disable=SC2086
  set -- $x
  D=$TMP/ct-$1
  if [ "$1" != nowhere ]; then mkdir "$D"; fi
  # shellcheck disable=SC2086
  $T --seed "$2" --fake engine --out "$D" ct "$3" > "$TMP/ct-$1.txt" 2>&1 &
done
wait
CTBAD=0
ct_case() { # ct_case <name> <0|1: errors> <file> <what one line must match>
  if grep -Eq "$4" "$3" && grep -Eq "^SSLIB_RESULT .*errors=$2\$" "$3"; then echo "ok   $1"
  else echo "FAIL $1"; cat "$3"; CTBAD=1; fi
}
judge() { "$O/slotshield-tool" ct-judge "$@" > "$TMP/judge.txt" 2>&1; }
poke() { # poke <from> <to> <offset> <octal byte>: a copy of a sample file with one header byte changed
  cp "$1" "$2"
  # shellcheck disable=SC2059
  printf "\\$4" | dd of="$2" bs=1 seek="$3" conv=notrunc 2> /dev/null
}
A=$TMP/ct-a/ct-dec.raw
B=$TMP/ct-b/ct-dec.raw
L=$TMP/leak.raw
ct_case "ct dec" 0 "$TMP/ct-a.txt" "^SSLIB_RESULT mode=ct cmp=dec seed=$SEED load=1 clk_mhz=100 .*verdict=pass"
ct_case "ct dec, the next seed" 0 "$TMP/ct-b.txt" "^SSLIB_RESULT mode=ct cmp=dec seed=$((SEED + 1)) .*verdict=pass"
ct_case "ct known: samples that can't be written aren't a missed control" 1 "$TMP/ct-nowhere.txt" '^SSLIB_RESULT .*verdict=detected'
ct_case "ct known: and are named a setup fault" 1 "$TMP/ct-nowhere.txt" '^CHECK FAILED known: setup fault: could not write'
poke "$TMP/ct-leak/ct-inject.raw" "$L" 8 001
judge "$A" "$B"; ct_case "ct-judge: a clean run and a clean repeat" 0 "$TMP/judge.txt" 'cmp=dec runs=2 verdict=pass'
judge "$L"; ct_case "ct-judge: one run with a detection" 0 "$TMP/judge.txt" 'cmp=dec runs=1 verdict=repeat'
judge "$L" "$A"; ct_case "ct-judge: a detection, then clean" 0 "$TMP/judge.txt" 'runs=2 verdict=inconclusive'
judge "$A" "$L"; ct_case "ct-judge: clean, then a detection" 0 "$TMP/judge.txt" 'runs=2 verdict=inconclusive'
judge "$A" "$A"; ct_case "ct-judge: the same seed twice is refused" 1 "$TMP/judge.txt" 'so the second is no repeat$'
for x in "000 aa" "004 known" "005 inject"; do
  poke "$A" "$TMP/ctl.raw" 8 "${x% *}"
  judge "$TMP/ctl.raw"; ct_case "ct-judge: ${x#* } is refused" 1 "$TMP/judge.txt" "^CHECK FAILED ct-judge: ${x#* } is judged in the run itself"
done
poke "$B" "$TMP/load.raw" 40 002
judge "$A" "$TMP/load.raw"; ct_case "ct-judge: another --load is refused" 1 "$TMP/judge.txt" '^CHECK FAILED ct-judge: the runs differ in load'
poke "$B" "$TMP/clk.raw" 38 130
judge "$A" "$TMP/clk.raw"; ct_case "ct-judge: another --clk-mhz is refused" 1 "$TMP/judge.txt" '^CHECK FAILED ct-judge: the runs differ in load .*clk_mhz 100 and 96'
$T --fake engine --load 0 ct next > "$TMP/load0.txt" 2>&1
ct_case "ct --load 0 says why" 1 "$TMP/load0.txt" '^CHECK FAILED next: setup fault: --load must be 1 to 63'
if [ "$CTBAD" != 0 ]; then
  out fail "slotshield-tool's ct modes"
  exit 1
fi
# The red: a loopback card cannot do ML-KEM, so kat has to fail, through the result line and the exit
if $T --fake loopback kat > "$TMP/red.txt" 2>&1 || grep -q '^SSLIB_RESULT mode=kat .*errors=0$' "$TMP/red.txt"; then
  cat "$TMP/red.txt"
  out fail "kat on a loopback card passed: the checks cannot fail"
  exit 1
fi
echo "red: kat on a loopback card failed, as it must"
# So does hold with no other program's jobs on the card: nothing can pass its deadline
if $T --fake engine hold 1 > "$TMP/hold.txt" 2>&1 || ! grep -q '^CHECK FAILED .*is there a load' "$TMP/hold.txt"; then
  cat "$TMP/hold.txt"
  out fail "slotshield-tool hold passed with nothing to hold"
  exit 1
fi
echo "red: hold with no load failed, as it must"
if ! sh "$ROOT/sw/driver/run-driver_test.sh"; then
  out fail "run-driver_test.sh"
  exit 1
fi
rm -rf "$TMP"
out pass
