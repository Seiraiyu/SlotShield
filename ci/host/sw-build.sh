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
#   4. slotshield-tool --fake in every mode (recover: plan 6.C's debug hold on the fake), and one red (kat on a loopback card must fail).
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
loopback recover
engine latency 50
engine cycles 30
engine reset 20
engine kill 5
engine procs 4 chains 20
engine ct-sweep 2
EOF
# ct and ct-judge: a run and its repeat with another seed are judged; a "repeat" with the same is refused
for s in "$SEED" "$((SEED + 1))"; do
  mkdir "$TMP/ct-$s"
  # shellcheck disable=SC2086
  $T --seed "$s" --fake engine --out "$TMP/ct-$s" ct dec > "$TMP/ct-$s.txt" 2>&1 & # side by side: about 10 s each
done
wait
for s in "$SEED" "$((SEED + 1))"; do
  if ! grep '^SSLIB_RESULT mode=ct cmp=dec seed='"$s"' .*verdict=pass errors=0$' "$TMP/ct-$s.txt"; then
    cat "$TMP/ct-$s.txt"
    out fail "slotshield-tool --fake engine --seed $s ct dec"
    exit 1
  fi
done
A=$TMP/ct-$SEED/ct-dec.raw
if ! "$O/slotshield-tool" ct-judge "$A" "$TMP/ct-$((SEED + 1))/ct-dec.raw" > "$TMP/ct.txt" 2>&1 \
   || ! grep '^SSLIB_RESULT mode=ct-judge cmp=dec runs=2 verdict=pass errors=0$' "$TMP/ct.txt"; then
  cat "$TMP/ct.txt"
  out fail "ct-judge on a run and its repeat"
  exit 1
fi
if "$O/slotshield-tool" ct-judge "$A" "$A" > "$TMP/ct.txt" 2>&1 || ! grep 'so the second is no repeat$' "$TMP/ct.txt"; then
  cat "$TMP/ct.txt"
  out fail "ct-judge took the same seed twice"
  exit 1
fi
# The red: a loopback card cannot do ML-KEM, so kat has to fail, through the result line and the exit
if $T --fake loopback kat > "$TMP/red.txt" 2>&1 || grep -q '^SSLIB_RESULT mode=kat .*errors=0$' "$TMP/red.txt"; then
  cat "$TMP/red.txt"
  out fail "kat on a loopback card passed: the checks cannot fail"
  exit 1
fi
echo "red: kat on a loopback card failed, as it must"
if ! sh "$ROOT/sw/driver/run-driver_test.sh"; then
  out fail "run-driver_test.sh"
  exit 1
fi
rm -rf "$TMP"
out pass
