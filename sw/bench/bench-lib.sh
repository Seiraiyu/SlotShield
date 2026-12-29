# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# shellcheck shell=sh
# bench-lib.sh: what every bench script does on bc2 (from run-loopback.sh, plan 4.C; shared since plan
# 5.C): find our device, check the runner, rescan, bind, check the link, BAR0 and the ID, build the
# tool, read the kernel log, print the verdict. Sourced by run-loopback.sh and run-mlkem-kat.sh, which
# set, before sourcing it:
#   MODE       the script's mode, for the verdict line
#   TOOL       the tool's name, for a failure's detail
#   LOOP       the tool's command; it takes --bdf, --group and --mode, and has an id mode
#   BUILD      the command that builds it
#   ARGS       its other arguments
#   CAP        its captures are out/<CAP>-<mode>.txt
#   WANT_DMAR  yes when the mode must cause a DMAR fault on our device, else no
# The SSBENCH_* variables replace commands in the tests; on the bench they are all unset.
SUDO=${SSBENCH_SUDO-sudo -n}
LIST=${SSBENCH_SUDO_LIST-sudo -n -l}
H=${SSBENCH_HELPER:-/usr/local/sbin/ss-pcie-helper}
JOURNAL=${SSBENCH_JOURNAL:-journalctl -k --no-pager -o short-iso}
SYS=${SSBENCH_SYS:-/sys}
LIMITS=${SSBENCH_LIMITS:-/proc/self/limits}
NEED_KIB=65536
T0=$(date '+%Y-%m-%d %H:%M:%S')
BDF=
GRP=
FIELDS=
mkdir -p out

add() { FIELDS="$FIELDS $*"; }

fin() { # fin pass|fail [detail]
  echo "SSBENCH_RESULT mode=$MODE result=$1$FIELDS${2:+ detail=$2}"
  if [ "$1" = pass ]; then exit 0; fi
  exit 1
}

kernel() { # the run window's kernel lines, and its DMAR faults: ours (naming $BDF) and others
  $JOURNAL --since "$T0" 2>&1 | grep -iE 'DMAR|vfio|AER|pcieport|iommu' > out/kernel.txt || true
  ALL=$(grep -cE 'DMAR: \[(DMA (Read|Write)|INTR-REMAP)' out/kernel.txt || true)
  OURS=0
  if [ -n "$BDF" ]; then
    OURS=$(grep -E 'DMAR: \[(DMA (Read|Write)|INTR-REMAP)' out/kernel.txt | grep -cF "[${BDF#0000:}]" || true)
  fi
  add "dmar_ours=$OURS dmar_other=$((ALL - OURS))"
}

finish() { # finish <the tool's exit status>: the kernel check, then the verdict
  kernel
  if [ "$((ALL - OURS))" -gt 0 ]; then fin fail dmar_other_device; fi
  if [ "$OURS" -gt 0 ] && [ "$WANT_DMAR" != yes ]; then fin fail dmar_fault; fi
  if [ "$WANT_DMAR" = yes ] && [ "$OURS" -lt 1 ]; then fin fail no_dmar_fault; fi
  if [ "$1" -ne 0 ]; then fin fail "$TOOL"; fi
  fin pass
}

memlock_kib() {
  awk '/^Max locked memory/ { if ($4 == "unlimited") print "unlimited"; else print int($4 / 1024) }' "$LIMITS"
}

find_dev() { # our one function (11aa:1556, class 108000) in sysfs: its BDF, none or several
  n=0
  f=none
  for d in "$SYS"/bus/pci/devices/*; do
    [ -r "$d/vendor" ] || continue
    if [ "$(cat "$d/vendor")" = 0x11aa ] && [ "$(cat "$d/device")" = 0x1556 ] &&
       [ "$(cat "$d/class")" = 0x108000 ]; then
      n=$((n + 1))
      f=$(basename "$d")
    fi
  done
  if [ "$n" -gt 1 ]; then f=several; fi
  echo "$f"
}

probe() {
  MK=$(memlock_kib)
  if $LIST "$H" > /dev/null 2>&1; then HOK=yes; else HOK=no; fi
  DEV=$(find_dev)
  G=none
  GS=0
  if [ "$DEV" != none ] && [ "$DEV" != several ] && [ -e "$SYS/bus/pci/devices/$DEV/iommu_group" ]; then
    G=$(basename "$(readlink "$SYS/bus/pci/devices/$DEV/iommu_group")")
    GS=$(ls "$SYS/bus/pci/devices/$DEV/iommu_group/devices" | wc -l | tr -d ' ')
  fi
  {
    echo "user: $(id -un) uid $(id -u)"
    grep -i 'locked' "$LIMITS"
    echo "helper: $H, may run: $HOK"
    echo "our device: $DEV, IOMMU group $G with $GS device(s)"
    ls -l /dev/vfio 2>&1
  } > out/probe.txt
  cat out/probe.txt
  add "memlock_kib=$MK helper=$HOK device=$DEV group=$G group_size=$GS"
}

ready() {
  probe
  if [ "$MK" != unlimited ] && [ "$MK" -lt "$NEED_KIB" ]; then fin fail memlock_below_64MiB; fi
  if [ "$HOK" != yes ]; then fin fail helper_not_runnable; fi
}

loop() { # loop <mode>: the tool on our device; output in out/<CAP>-<mode>.txt
  rc=0
  # shellcheck disable=SC2086
  $LOOP --bdf "$BDF" --group "/dev/vfio/$GRP" --mode "$1" $ARGS > "out/$CAP-$1.txt" 2>&1 || rc=$?
  cat "out/$CAP-$1.txt"
  add "loop_$1=$rc"
  return "$rc"
}

enum() {
  ready
  $SUDO "$H" rescan > /dev/null || fin fail rescan
  i=0
  until $SUDO "$H" lnk > out/lspci.txt 2> /dev/null; do
    i=$((i + 1))
    if [ "$i" -ge 20 ]; then fin fail no_device_after_rescan; fi
    sleep 0.5
  done
  if ! $SUDO "$H" bind > out/bind.txt 2>&1; then
    cat out/bind.txt
    fin fail bind
  fi
  B=$(cat out/bind.txt)
  BDF=${B#bdf=}
  BDF=${BDF%% *}
  GRP=${B##*group=}
  $SUDO "$H" lnk > out/lspci.txt
  SPEED=$(sed -n 's/.*LnkSta:[^,]*Speed \([0-9.]*GT\/s\).*/\1/p' out/lspci.txt | head -n 1)
  WIDTH=$(sed -n 's/.*LnkSta:.*Width \(x[0-9]*\).*/\1/p' out/lspci.txt | head -n 1)
  BAR0=$(sed -n 's/.*Region 0: Memory at \([0-9a-f][0-9a-f]*\) .*/\1/p' out/lspci.txt | head -n 1)
  add "bdf=$BDF group=$GRP speed=${SPEED:-none} width=${WIDTH:-none} bar0=${BAR0:-unassigned}"
  grep -E 'LnkCap:|LnkSta:|Region 0' out/lspci.txt || true
  if [ "$SPEED" != 5GT/s ]; then fin fail link_speed; fi
  if [ "$WIDTH" != x4 ]; then fin fail link_width; fi
  if [ -z "$BAR0" ]; then fin fail bar0_unassigned; fi
  if ! $BUILD > out/build.txt 2>&1; then
    cat out/build.txt
    fin fail build
  fi
  loop id || fin fail id_register
}
