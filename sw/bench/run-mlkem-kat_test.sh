#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# run-mlkem-kat_test.sh: run-mlkem-kat.sh against fakes (plan 5.C): a helper with canned lspci output, a
# canned kernel log, a fake sysfs and limits file, and ssmlkem-kat on its fake card ($T/card: engine,
# loopback or v2). bench-lib.sh's own paths are run-loopback_test.sh's job. Run by
# ci/host/bench-build.sh after build-kat.sh, from the repo root; exits 1 on any FAIL.
set -u
D=$(cd "$(dirname "$0")" && pwd)
V=$(cd "$D/../../verif/kat/vectors" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/mk-test.XXXXXX") || exit 1
fails=0
P=$T/sys/bus/pci/devices/0000:03:00.0
mkdir -p "$T/bin" "$T/run" "$P" "$T/sys/kernel/iommu_groups/7/devices"
echo 0x11aa > "$P/vendor"
echo 0x1556 > "$P/device"
echo 0x108000 > "$P/class"
ln -s "$T/sys/kernel/iommu_groups/7" "$P/iommu_group"
: > "$T/sys/kernel/iommu_groups/7/devices/0000:03:00.0"
printf 'Max locked memory         268435456             268435456             bytes\n' > "$T/limits"
{
  printf '\tRegion 0: Memory at 6000000000 (64-bit, prefetchable) [size=4K]\n'
  printf '\t\tLnkSta:\tSpeed 5GT/s, Width x4\n'
} > "$T/lspci.txt"
cat > "$T/bin/helper" <<'EOS'
#!/bin/sh
case $1 in
  lnk) cat "$FAKE/lspci.txt" ;;
  bind) echo "bdf=0000:03:00.0 group=7" ;;
esac
EOS
cat > "$T/bin/journal" <<'EOS'
#!/bin/sh
cat "$FAKE/kernel.txt"
EOS
cat > "$T/bin/kat" <<EOS
#!/bin/sh
shift 4 # --bdf and --group
if [ -e "\$FAKE/fewer" ]; then "$D/ssmlkem-kat" --fake "\$(cat "\$FAKE/card")" --vectors "$V" "\$@" | sed "\$(cat "\$FAKE/fewer")"; exit 0; fi
exec "$D/ssmlkem-kat" --fake "\$(cat "\$FAKE/card")" --vectors "$V" "\$@"
EOS
chmod +x "$T/bin/helper" "$T/bin/journal" "$T/bin/kat"

run() { # run <card> <mode> [chains] [seed]
  echo "$1" > "$T/card"
  shift
  rm -rf "$T/run/out"
  RC=0
  (cd "$T/run" && FAKE=$T SSBENCH_SUDO= SSBENCH_SUDO_LIST="test -x" SSBENCH_HELPER="$T/bin/helper" \
    SSBENCH_JOURNAL="$T/bin/journal" SSBENCH_LOOP="$T/bin/kat" SSBENCH_BUILD=true \
    SSBENCH_SYS="$T/sys" SSBENCH_LIMITS="$T/limits" sh "$D/run-mlkem-kat.sh" "$@") > "$T/out.txt" 2>&1 || RC=$?
  LAST=$(grep '^SSBENCH_RESULT' "$T/out.txt" | tail -n 1)
}
expect() { # expect <name> <exit status> <text the verdict line must hold>
  if [ "$RC" -eq "$2" ] && printf '%s\n' "$LAST" | grep -qF -- "$3"; then echo "ok   $1"
  else
    echo "FAIL $1: exit $RC (want $2); verdict: $LAST"
    tail -n 15 "$T/out.txt" | sed 's/^/     | /'
    fails=$((fails + 1))
  fi
}

: > "$T/kernel.txt"
run engine enum
expect "enum: the link and SSPC v3" 0 "mode=enum result=pass"
run engine all 8 3
expect "all: NIST, 8 chains and the red jobs" 0 "loop_all=0"
if grep -q '^SSMLKEM_RESULT mode=all id=0x5353504300000004 .*errors=0 ' "$T/run/out/ssmlkem-all.txt"; then
  echo "ok   all: the tool's verdict is in the capture"
else
  echo "FAIL all: no SSMLKEM_RESULT ... errors=0 in out/ssmlkem-all.txt"
  fails=$((fails + 1))
fi
run engine resets 2
expect "resets: soft resets with a job in the card" 0 "loop_resets=0"
run engine nist
expect "nist: all 167 cases" 0 "mode=nist result=pass"
run engine chains 5
expect "chains: four cases for each of 5" 0 "mode=chains result=pass"
echo 's/ cases=167 / cases=166 /' > "$T/fewer"
run engine nist
expect "nist: a case too few fails it, though nothing was wrong" 1 "cases_wanted=167"
echo 's/ cases=20 / cases=16 /' > "$T/fewer"
run engine chains 5
expect "chains: so does a chain too few" 1 "cases_wanted=20"
echo 's/ cases=64 / cases=32 /' > "$T/fewer"
run engine resets 2
expect "resets: and a round too few" 1 "cases_wanted=64"
echo 's/ cases=4 / cases=3 /' > "$T/fewer"
run engine red
expect "red: and a job too few" 1 "cases_wanted=4"
rm "$T/fewer"
run engine red
expect "red: two bad jobs and two good ones" 0 "mode=red result=pass"
run loopback nist
expect "nist on a loopback image fails" 1 "detail=ssmlkem-kat"
run v2 enum
expect "enum: an SSPC v2 image fails" 1 "detail=id_register"
echo 'kernel: DMAR: [DMA Read NO_PASID] Request device [03:00.0] fault addr 0x15000000' > "$T/kernel.txt"
run engine red
expect "red: a DMAR fault fails even the red run" 1 "detail=dmar_fault"
run engine bogus
if [ "$RC" -eq 2 ]; then echo "ok   an unknown mode exits 2"; else
  echo "FAIL an unknown mode exits $RC"
  fails=$((fails + 1))
fi
rm -rf "$T"
if [ "$fails" -ne 0 ]; then
  echo "run-mlkem-kat_test: $fails case(s) failed"
  exit 1
fi
echo "run-mlkem-kat_test: every case passed"
