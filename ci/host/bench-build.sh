#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/bench-build.sh: the bench-build check (design 1670, "Host tool: bench-build"; plan 4.B).
# Runs on Subaya's host lane, no hardware:
#   1. sw/include/ssdma_regs.h must equal a fresh gen_regs.py run over rtl/dma/ssDmaPkg.sv;
#   2. sw/bench builds with -Wall -Wextra -Werror (sw/bench/build.sh);
#   3. the unit tests pass (ssdma-test, against the in-memory fake);
#   4. ssdma-loop --fake passes in every mode, and in red mode;
#   5. the root helper passes its fake-sysfs test;
#   6. run-loopback.sh's modes pass their test against fakes;
#   7. build-kat.sh builds ssmlkem-kat; its unit tests pass (mlkem-kat-test, plan 5.C);
#   8. ssmlkem-kat passes every mode on the fake engine, and fails on a loopback card;
#   9. run-mlkem-kat.sh's modes pass their test against fakes;
#   10. fpga/mlkem-image's components/ and constraints/ equal fpga/pcie's (plan 5.C decision 3);
#   11. kit-run.sh, the guard around every kit run, passes its test against fakes (plan 5.D).
# Ends with one line: REPO_CHECK name=bench-build result=pass|fail|error
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
B=$ROOT/sw/bench
out() { echo "REPO_CHECK name=bench-build result=$1${2:+ detail=$2}"; }

CC=$(command -v cc || command -v gcc || command -v clang || true)
if [ -z "$CC" ]; then
  out error "no C compiler (cc, gcc or clang) on the host image"
  exit 1
fi
echo "compiler: $CC: $("$CC" --version 2>&1 | head -n 1)"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/bench-build.XXXXXX") || { out error "mktemp failed"; exit 1; }
printf '#include <linux/vfio.h>\nint main(void) { return VFIO_API_VERSION == 0; }\n' > "$TMP/probe.c"
if ! "$CC" -std=c11 -o "$TMP/probe" "$TMP/probe.c"; then
  out error "the host image has no <linux/vfio.h> (Linux UAPI headers)"
  exit 1
fi

I=$ROOT/sw/include
if ! python3 "$I/gen_regs.py" "$ROOT/rtl/dma/ssDmaPkg.sv" > "$TMP/ssdma_regs.h"; then
  out fail "gen_regs.py failed"
  exit 1
fi
if ! cmp -s "$TMP/ssdma_regs.h" "$I/ssdma_regs.h"; then
  diff -u "$I/ssdma_regs.h" "$TMP/ssdma_regs.h"
  out fail "sw/include/ssdma_regs.h is stale: rerun sw/include/gen_regs.py"
  exit 1
fi
if ! CC=$CC sh "$B/build.sh"; then
  out fail "sw/bench does not build cleanly"
  exit 1
fi
if ! "$B/ssdma-test"; then
  out fail "unit tests"
  exit 1
fi
for mode in all red id irq; do
  if ! "$B/ssdma-loop" --fake --mode "$mode" --gib 0.0625 > "$TMP/loop-$mode.txt" 2>&1 \
     || ! grep -q "^SSDMA_RESULT mode=$mode .*errors=0" "$TMP/loop-$mode.txt"; then
    cat "$TMP/loop-$mode.txt"
    out fail "ssdma-loop --fake --mode $mode"
    exit 1
  fi
  grep '^SSDMA_RESULT' "$TMP/loop-$mode.txt"
done
if ! sh "$B/root/ss-pcie-helper_test.sh"; then
  out fail "ss-pcie-helper test"
  exit 1
fi
if ! sh "$B/run-loopback_test.sh"; then
  out fail "run-loopback test"
  exit 1
fi
if ! CC=$CC sh "$B/build-kat.sh"; then
  out fail "ssmlkem-kat does not build cleanly"
  exit 1
fi
if ! "$B/mlkem-kat-test" "$ROOT/verif/kat/vectors" > "$TMP/kat-test.txt" 2>&1; then
  cat "$TMP/kat-test.txt"
  out fail "mlkem-kat-test"
  exit 1
fi
grep '^MLKEM_KAT_TEST' "$TMP/kat-test.txt"
K="$B/ssmlkem-kat --vectors $ROOT/verif/kat/vectors --chains 50"
for mode in id nist chains red resets all; do
  if ! $K --fake engine --mode "$mode" > "$TMP/kat-$mode.txt" 2>&1 \
     || ! grep -q "^SSMLKEM_RESULT mode=$mode id=0x5353504300000004 .*errors=0" "$TMP/kat-$mode.txt"; then
    cat "$TMP/kat-$mode.txt"
    out fail "ssmlkem-kat --fake engine --mode $mode"
    exit 1
  fi
  grep '^SSMLKEM_RESULT' "$TMP/kat-$mode.txt"
done
if $K --fake loopback --mode nist > "$TMP/kat-loop.txt" 2>&1; then
  out fail "ssmlkem-kat passed on a loopback card: its checks cannot fail"
  exit 1
fi
if ! sh "$B/run-mlkem-kat_test.sh"; then
  out fail "run-mlkem-kat test"
  exit 1
fi
for d in components constraints; do
  if ! diff -r "$ROOT/fpga/pcie/$d" "$ROOT/fpga/mlkem-image/$d"; then
    out fail "fpga/mlkem-image/$d differs from fpga/pcie/$d: copy it again"
    exit 1
  fi
done
if ! sh "$B/kit-run_test.sh"; then
  out fail "kit-run test"
  exit 1
fi
if ! bash "$B/kit-session_test.sh"; then
  out fail "kit-session test"
  exit 1
fi
rm -rf "$TMP"
out pass
