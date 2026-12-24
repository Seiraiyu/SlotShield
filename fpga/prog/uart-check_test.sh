#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# uart-check_test.sh: fpga/prog/uart-check against fixed transcripts (env 2.C, plan 1661 Task 1).
#   sh fpga/prog/uart-check_test.sh      ok/FAIL per case; exit 1 on any FAIL
# Ends with one line: REPO_CHECK name=uart-check-test result=pass|fail (the host-lane contract, ci/README).
# testdata/uart-189.log is bench run 189's capture byte for byte (sha256 76537f8f...f2fe);
# the other fixtures are synthetic, built with printf as plan 1661 Task 1 shows.
set -u
D=$(cd "$(dirname "$0")" && pwd)
fails=0
expect() { # expect <name> <want exit> <pattern> -- <uart-check args>
  name=$1 want=$2 pat=$3; shift 4
  out=$(sh "$D/uart-check" "$@" 2>&1); got=$?
  if [ "$got" -eq "$want" ] && printf '%s\n' "$out" | grep -qF -- "$pat"; then echo "ok   $name"
  else
    echo "FAIL $name: exit $got (want $want), pattern '$pat'"
    printf '%s\n' "$out" | sed 's/^/     | /'
    fails=$((fails + 1))
  fi
}
expect "run 189: restarted, too few lines after the last banner" 1 "banners=2 restarts=1 lines=1" -- \
  "$D/testdata/uart-189.log" DEADBEEF 30
expect "30 steady lines with the right build passes" 0 "result=PASS" -- "$D/testdata/uart-good.log" 1A2B3C4D 30
expect "a stale build id fails" 1 "build DEADBEEF != 1A2B3C4D" -- "$D/testdata/uart-badid.log" 1A2B3C4D 3
expect "a skipped count fails" 1 "count 00000003 where 00000002" -- "$D/testdata/uart-skip.log" 1A2B3C4D 3
expect "no banner at all fails" 1 "no banner" -- /dev/null 1A2B3C4D 1
expect "bad usage is exit 2" 2 "usage" -- only-one-arg
if [ "$fails" -ne 0 ]; then
  echo "uart-check_test: $fails case(s) failed"
  echo "REPO_CHECK name=uart-check-test result=fail detail=$fails-cases"
  exit 1
fi
echo "uart-check_test: all cases passed"
echo "REPO_CHECK name=uart-check-test result=pass"
