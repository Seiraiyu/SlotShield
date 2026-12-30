#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/ct-harness.sh: the ct-harness check (design 1827, "Verifying the harness on Subaya"; plan
# CT.A). Whole timing comparisons on the fake card with its made-up clock, on Subaya's host lane. No
# kernel, no hardware. ss-ct-test's two parts run side by side:
#   clean    the comparisons pass, and the controls find their delays;
#   spoiled  leaks, noise, wrong keys and wrong answers are each named for what they are.
# Ends with one line: REPO_CHECK name=ct-harness result=pass|fail|error
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
O=$ROOT/sw/lib/out
SEED=${CI_SEED:-1}
out() { echo "REPO_CHECK name=ct-harness result=$1${2:+ detail=$2}"; }

CC=$(command -v cc || command -v gcc || command -v clang || true)
if [ -z "$CC" ]; then
  out error "no C compiler (cc, gcc or clang) on the host image"
  exit 1
fi
TMP=$(mktemp -d "${TMPDIR:-/tmp}/ct-harness.XXXXXX") || { out error "mktemp failed"; exit 1; }
if ! CC=$CC sh "$ROOT/sw/lib/build.sh"; then
  out fail "sw/lib does not build cleanly"
  exit 1
fi
for p in clean spoiled; do
  { "$O/ss-ct-test" "$p" "$TMP" "$SEED" > "$TMP/$p.txt" 2>&1; echo $? > "$TMP/$p.rc"; } &
done
wait
BAD=
for p in clean spoiled; do
  cat "$TMP/$p.txt"
  if [ "$(cat "$TMP/$p.rc")" != 0 ] || ! grep -q "^CT_RESULT part=$p .*errors=0\$" "$TMP/$p.txt"; then BAD="$BAD $p"; fi
done
if [ -n "$BAD" ]; then
  out fail "ss-ct-test$BAD (seed $SEED)"
  exit 1
fi
rm -rf "$TMP"
out pass
