#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# run-loopback_test.sh: run-loopback.sh's modes against fakes (plan 4.C Task 2). The fakes are a helper
# with canned lspci output, a canned kernel log, a fake sysfs and limits file, and ssdma-loop on its
# in-memory fake. Run by ci/host/bench-build.sh after build.sh; prints ok/FAIL per case, exits 1 on any FAIL.
set -u
D=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/rl-test.XXXXXX") || exit 1
fails=0
mkdir -p "$T/bin" "$T/run" "$T/sys/bus/pci/devices"

cat > "$T/bin/helper" <<'EOF'
#!/bin/sh
echo "$1" >> "$FAKE/calls"
case $1 in
  rescan) echo rescanned ;;
  lnk) cat "$FAKE/lspci.txt" ;;
  bind) echo "bdf=0000:03:00.0 group=7" ;;
  remove) echo "removed 0000:03:00.0" ;;
  *) exit 1 ;;
esac
EOF
cat > "$T/bin/journal" <<'EOF'
#!/bin/sh
cat "$FAKE/kernel.txt"
EOF
cat > "$T/bin/loop" <<EOF
#!/bin/sh
args=
while [ \$# -gt 0 ]; do
  case \$1 in
    --bdf|--group) shift 2 ;;
    *) args="\$args \$1"; shift ;;
  esac
done
exec "$D/ssdma-loop" --fake \$args
EOF
chmod +x "$T/bin/helper" "$T/bin/journal" "$T/bin/loop"

OURS='2026-12-25T10:00:01-0500 bc2 kernel: DMAR: [DMA Read NO_PASID] Request device [03:00.0] fault addr 0x15000000 [fault reason 0x06] PTE Read access is not set'
OTHER='2026-12-25T10:00:01-0500 bc2 kernel: DMAR: [DMA Write NO_PASID] Request device [01:00.0] fault addr 0x0 [fault reason 0x05] PTE Write access is not set'

limits() { # the limits file with a memlock of $1 bytes
  printf 'Limit                     Soft Limit           Hard Limit           Units\n' > "$T/limits"
  printf 'Max locked memory         %s             %s             bytes\n' "$1" "$1" >> "$T/limits"
}
lspci_file() { # <speed> <width> <region 0 address>
  printf '03:00.0 Encryption controller [1080]: Device [11aa:1556]\n' > "$T/lspci.txt"
  printf '\tRegion 0: Memory at %s (64-bit, prefetchable) [size=4K]\n' "$3" >> "$T/lspci.txt"
  printf '\t\tLnkCap:\tPort #0, Speed 5GT/s, Width x4, ASPM L0s L1\n' >> "$T/lspci.txt"
  printf '\t\tLnkSta:\tSpeed %s, Width %s\n' "$1" "$2" >> "$T/lspci.txt"
}
run() { # run <mode> [gib]: run-loopback.sh in $T/run with every command replaced
  rm -rf "$T/run/out"
  : > "$T/calls"
  RC=0
  (cd "$T/run" && FAKE=$T SSBENCH_SUDO= SSBENCH_SUDO_LIST="test -x" SSBENCH_HELPER=$HELPER \
    SSBENCH_JOURNAL="$T/bin/journal" SSBENCH_LOOP="$T/bin/loop" SSBENCH_BUILD=true \
    SSBENCH_SYS="$T/sys" SSBENCH_LIMITS="$T/limits" sh "$D/run-loopback.sh" "$@") > "$T/out.txt" 2>&1 || RC=$?
  LAST=$(grep '^SSBENCH_RESULT' "$T/out.txt" | tail -n 1)
}
expect() { # expect <name> <exit status> <text the verdict line must hold>...
  name=$1 want=$2
  shift 2
  ok=1
  [ "$RC" -eq "$want" ] || ok=0
  for p in "$@"; do printf '%s\n' "$LAST" | grep -qF -- "$p" || ok=0; done
  if [ "$ok" -eq 1 ]; then echo "ok   $name"
  else
    echo "FAIL $name: exit $RC (want $want); verdict: $LAST"
    tail -n 15 "$T/out.txt" | sed 's/^/     | /'
    fails=$((fails + 1))
  fi
}
check() { # check <name> <got> <want>
  if [ "$2" = "$3" ]; then echo "ok   $1"
  else
    echo "FAIL $1: got '$2', want '$3'"
    fails=$((fails + 1))
  fi
}

: > "$T/kernel.txt"
lspci_file 5GT/s x4 6000000000

# probe and ready: the runner as it is today (R1a), then after David's window (R1b).
limits 8388608
HELPER=$T/no-helper
run probe
expect "probe: 8 MiB, no helper, no device" 0 "result=pass" "memlock_kib=8192" "helper=no" "device=none"
run ready
expect "ready: the 8 MiB limit fails it (R1a)" 1 "result=fail" "detail=memlock_below_64MiB"
limits 268435456
run ready
expect "ready: no runnable helper fails it" 1 "detail=helper_not_runnable"
HELPER=$T/bin/helper
run ready
expect "ready: 256 MiB and the helper pass it (R1b)" 0 "result=pass" "memlock_kib=262144" "helper=yes"
P=$T/sys/bus/pci/devices/0000:03:00.0
mkdir -p "$P" "$T/sys/kernel/iommu_groups/7/devices"
echo 0x11aa > "$P/vendor"
echo 0x1556 > "$P/device"
echo 0x108000 > "$P/class"
ln -s "$T/sys/kernel/iommu_groups/7" "$P/iommu_group"
: > "$T/sys/kernel/iommu_groups/7/devices/0000:03:00.0"
run probe
expect "probe: our device, alone in group 7" 0 "device=0000:03:00.0" "group=7" "group_size=1"

# enum (R3): rescan, bind, then link, BAR0 and the ID register.
run enum
expect "enum: 5GT/s x4, BAR0 assigned, ID read" 0 "result=pass" "speed=5GT/s" "width=x4" "bar0=6000000000" "loop_id=0"
check "enum: rescan, lnk, bind, lnk in that order" "$(tr '\n' ' ' < "$T/calls")" "rescan lnk bind lnk "
check "enum: the ID register in the capture" "$(grep -c 'id=0x5353504300000004' "$T/run/out/ssdma-id.txt")" 1
lspci_file 5GT/s x1 6000000000
run enum
expect "enum: a x1 link fails" 1 "detail=link_width" "width=x1"
lspci_file 2.5GT/s x4 6000000000
run enum
expect "enum: a Gen1 link fails" 1 "detail=link_speed" "speed=2.5GT/s"
lspci_file 5GT/s x4 '<unassigned>'
run enum
expect "enum: an unassigned BAR0 fails" 1 "detail=bar0_unassigned" "bar0=unassigned"
lspci_file 5GT/s x4 6000000000

# The loopback modes (R4-R6) and the kernel log.
run sweep 0.0625
expect "sweep: errors=0, no DMAR fault (R4)" 0 "result=pass" "loop_sweep=0" "dmar_ours=0" "dmar_other=0"
check "sweep: ssdma-loop's verdict in the capture" "$(grep -c '^SSDMA_RESULT mode=sweep .*errors=0' "$T/run/out/ssdma-sweep.txt")" 1
echo "$OURS" > "$T/kernel.txt"
run red
expect "red: a DMAR fault on our device passes (R6)" 0 "result=pass" "loop_red=0" "dmar_ours=1" "dmar_other=0"
check "red: the fault is kept in kernel.txt" "$(grep -c 'DMAR' "$T/run/out/kernel.txt")" 1
: > "$T/kernel.txt"
run red
expect "red: no DMAR fault fails" 1 "detail=no_dmar_fault"
run irq
expect "irq: MSIs counted, no DMAR fault (plan 6.B)" 0 "result=pass" "loop_irq=0" "dmar_ours=0"
echo "$OURS" > "$T/kernel.txt"
run sweep 0.0625
expect "sweep: a DMAR fault on our device fails" 1 "detail=dmar_fault"
echo "$OTHER" > "$T/kernel.txt"
run sweep 0.0625
expect "sweep: a DMAR fault on another device fails" 1 "detail=dmar_other_device" "dmar_other=1"
: > "$T/kernel.txt"

# remove (R7's first run), and an unknown mode.
run remove
expect "remove: our device" 0 "result=pass"
check "remove: the helper was asked to remove" "$(tr '\n' ' ' < "$T/calls")" "remove "
run bogus
check "an unknown mode exits 2" "$RC" 2

rm -rf "$T"
if [ "$fails" -ne 0 ]; then
  echo "run-loopback_test: $fails case(s) failed"
  exit 1
fi
echo "run-loopback_test: every case passed"
