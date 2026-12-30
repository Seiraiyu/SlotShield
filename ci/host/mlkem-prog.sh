#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/mlkem-prog.sh: the mlkem-prog check (design 1738, "Program-level KAT"; plan ss 5.A).
# Runs on Subaya's host lane, with no simulator and no hardware:
#   1. rtl/mlkem/tools/mlkem_prog.py --selftest: the static checks refuse twelve bad programs and schedules;
#      then --check: the program and its wait masks pass, and the files it generates equal a fresh run;
#   2. the golden model and the interpreter build (our files with -Wall -Wextra -Werror, and no -I:
#      their includes are relative, as the DPI build in ss 5.B's jobs needs);
#   3. ss-mlkem-prog-test: every NIST ML-KEM-768 case, 1000 random chains (seed 1), the framing
#      errors, the cycle model, and the wait masks under random unit times (plan 7.B).
# --corrupt runs step 3 with one micro-op corrupted (job neg-mlkem-prog), which must fail.
# Ends with one line: REPO_CHECK name=<job> result=pass|fail|error
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
NAME=mlkem-prog
CORRUPT=
if [ "${1:-}" = "--corrupt" ]; then
  NAME=neg-mlkem-prog
  CORRUPT=--corrupt
fi
out() { echo "REPO_CHECK name=$NAME result=$1${2:+ detail=$2}"; }

GEN=$ROOT/rtl/mlkem/tools/mlkem_prog.py
if [ ! -f "$GEN" ]; then
  out fail "no rtl/mlkem/tools/mlkem_prog.py yet"
  exit 1
fi
CC=$(command -v cc || command -v gcc || command -v clang || true)
if [ -z "$CC" ]; then
  out error "no C compiler (cc, gcc or clang) on the host image"
  exit 1
fi
echo "compiler: $CC: $("$CC" --version 2>&1 | head -n 1)"
echo "python: $(python3 --version 2>&1)"
if ! python3 "$GEN" --selftest; then
  out fail "mlkem_prog.py --selftest: a static check accepted a bad program"
  exit 1
fi
if ! python3 "$GEN" --check; then
  out fail "mlkem_prog.py --check: the program or a generated file"
  exit 1
fi
TMP=$(mktemp -d "${TMPDIR:-/tmp}/mlkem-prog.XXXXXX") || { out error "mktemp failed"; exit 1; }
G=$ROOT/verif/golden
P=$ROOT/verif/mlkem/prog
# The golden model is ss 1's verification C (also built for DPI); only our new files get -Werror.
for f in ss_mlkem ss_fips202; do
  if ! "$CC" -std=c11 -O2 -c -o "$TMP/$f.o" "$G/$f.c"; then
    out fail "verif/golden/$f.c does not build"
    exit 1
  fi
done
if ! "$CC" -std=c11 -O2 -Wall -Wextra -Werror -I"$G" -I"$P" -I"$ROOT/sw/include" \
     -o "$TMP/ss-mlkem-prog-test" "$P/ss_mlkem_prog_test.c" "$P/ss_mlkem_prog_exec.c" \
     "$TMP/ss_mlkem.o" "$TMP/ss_fips202.o"; then
  out fail "the interpreter or its test does not build cleanly"
  exit 1
fi
"$TMP/ss-mlkem-prog-test" "$ROOT/verif/kat/vectors" 1000 1 $CORRUPT > "$TMP/test.txt" 2>&1
RC=$?
cat "$TMP/test.txt"
if [ "$RC" -ne 0 ] || ! grep -q '^PROG_RESULT .* errors=0$' "$TMP/test.txt"; then
  out fail "ss-mlkem-prog-test (exit $RC)"
  exit 1
fi
rm -rf "$TMP"
out pass
