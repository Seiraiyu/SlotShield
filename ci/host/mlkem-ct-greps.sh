#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/mlkem-ct-greps.sh: the coding standard's four constant-time greps over rtl/mlkem/,
# rtl/cluster/ (ss 7) and the engine image's user block, fpga/mlkem-image/SsPcieUser.sv, which carries the engine's _sec nets
# (docs/coding-standard.md, "Secret-carrying signals end in _sec"; design 1738, "How review checks
# it"; plan ss 5.B). The first three must print nothing. The fourth must print exactly the engine's
# two declassification points and nothing else:
#   D1  SsMlkemLoad:   hdr = i_tdata_sec & {64{hdr_beat}}        the header beat, public by contract
#   D2  SsMlkemHashIo: xof_pub = i_out_data_sec & {64{is_sample}} SampleNTT's stream, a function of rho
# The greps are a review aid, not a proof (instance ports need the PR's hand trace).
# Ends with one line: REPO_CHECK name=mlkem-ct-greps result=pass|fail
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT" || exit 1
out() { echo "REPO_CHECK name=mlkem-ct-greps result=$1${2:+ detail=$2}"; }
FILES=""
for p in 'rtl/mlkem/*.sv' 'rtl/cluster/*.sv' fpga/mlkem-image/SsPcieUser.sv; do
  # shellcheck disable=SC2086
  f=$(ls $p 2>/dev/null)
  if [ -z "$f" ]; then   # one ls over all three would only skip what is missing
    out fail "no $p"
    exit 1
  fi
  FILES="$FILES $f"
done
FAIL=0
run() {  # name, then the command's output
  name=$1
  shift
  echo "== $name"
  printf '%s\n' "$@" | sed '/^$/d'
}
G1=$(grep -nE '\b(if|case|unique|priority)\b[^;]*_sec' $FILES)
G2=$(grep -nE '_sec[^;?]*\?' $FILES)
G3=$(grep -nE '\[[^]]*_sec[^]]*\]' $FILES)
G4=$(grep -nE '^\s*(assign\s+)?[a-z_][a-z0-9_]*(_q|_d)?\s*(<=|=)[^;]*_sec' $FILES | grep -vE '_sec(_q|_d)?\s*(<=|=)')
run "1. a secret in a condition (must be empty)" "$G1"
run "2. a secret before a ?: select (must be empty)" "$G2"
run "3. a secret as an index (must be empty)" "$G3"
run "4. a secret into a public name (must be D1 and D2 only)" "$G4"
[ -n "$G1" ] && FAIL=1
[ -n "$G2" ] && FAIL=1
[ -n "$G3" ] && FAIL=1
D1='^rtl/mlkem/SsMlkemLoad\.sv:[0-9]+:\s*hdr\s*= i_tdata_sec & \{64\{hdr_beat\}\};$'
D2='^rtl/mlkem/SsMlkemHashIo\.sv:[0-9]+:\s*xof_pub\s*= i_out_data_sec & \{64\{is_sample\}\};$'
N4=$(printf '%s\n' "$G4" | sed '/^$/d' | wc -l)
if [ "$N4" -ne 2 ] || ! printf '%s\n' "$G4" | grep -qE "$D1" || ! printf '%s\n' "$G4" | grep -qE "$D2"; then
  echo "grep 4 printed $N4 lines; it must print D1 and D2 and nothing else"
  FAIL=1
fi
if [ "$FAIL" -ne 0 ]; then
  out fail "a constant-time grep printed something it must not"
  exit 1
fi
out pass
