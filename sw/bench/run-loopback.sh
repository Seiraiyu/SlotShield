#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# run-loopback.sh: the ss 4 bench script (design 1670, "Host access on bc2"; plans 4.B and 4.C). Subaya
# runs it on bc2, in the build's source tree:
#   suya hw run --runner polarfire-bench-1 --board splash-a --build <pcie-regen build> \
#     [--program splash-a] --script 'sh sw/bench/run-loopback.sh <mode> [gib]' \
#     --capture 'out/*' --script-timeout 3600 --wait
# Modes:
#   probe   read-only: the runner's memlock limit, whether it may run the helper, our device, its IOMMU group
#   ready   probe, failing unless memlock covers the 64 MiB arena and the helper may be run (plan 4.C R1)
#   remove  detach our device before reprogramming (R7's first run; subaya-platform #1176)
#   enum    rescan and bind; the link must be 5GT/s x4, BAR0 assigned and the ID register SSPC v2 or v3 (R3)
#   sweep|throughput|rate|latency|all|red|irq
#           enum, then ssdma-loop in that mode; gib (default 10) sizes sweep and throughput (R4-R6)
#           irq (plan 6.B) needs a v3 image: MSI counts, wake-up p50/p99 and the halt MSI
# Every mode also reads the kernel log for the run's window (journalctl -k; the bench user is in adm)
# and keeps its DMAR, vfio, AER, pcieport and iommu lines in out/kernel.txt. A DMAR fault naming our
# device fails every mode but red, which needs at least one; a fault naming any other device fails every mode.
# The last line is SSBENCH_RESULT mode=<m> result=pass|fail <fields> [detail=<why>]; exit 0 only on pass.
# Captures in out/: probe.txt, lspci.txt, bind.txt, ssdma-<mode>.txt, kernel.txt.
# Its test (run-loopback_test.sh) replaces the commands it runs through the SSBENCH_* variables; on the
# bench they are all unset.
set -u
MODE=${1:-all}
GIB=${2:-10}
SUDO=${SSBENCH_SUDO-sudo -n}
LIST=${SSBENCH_SUDO_LIST-sudo -n -l}
H=${SSBENCH_HELPER:-/usr/local/sbin/ss-pcie-helper}
JOURNAL=${SSBENCH_JOURNAL:-journalctl -k --no-pager -o short-iso}
LOOP=${SSBENCH_LOOP:-sw/bench/ssdma-loop}
BUILD=${SSBENCH_BUILD:-sh sw/bench/build.sh}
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

finish() { # finish <ssdma-loop's exit status>: the kernel check, then the verdict
  kernel
  if [ "$((ALL - OURS))" -gt 0 ]; then fin fail dmar_other_device; fi
  if [ "$OURS" -gt 0 ] && [ "$MODE" != red ]; then fin fail dmar_fault; fi
  if [ "$MODE" = red ] && [ "$OURS" -lt 1 ]; then fin fail no_dmar_fault; fi
  if [ "$1" -ne 0 ]; then fin fail ssdma-loop; fi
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

loop() { # loop <mode>: ssdma-loop on our device; output in out/ssdma-<mode>.txt
  rc=0
  $LOOP --bdf "$BDF" --group "/dev/vfio/$GRP" --mode "$1" --gib "$GIB" > "out/ssdma-$1.txt" 2>&1 || rc=$?
  cat "out/ssdma-$1.txt"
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

case $MODE in
  probe)
    probe
    finish 0
    ;;
  ready)
    ready
    finish 0
    ;;
  remove)
    ready
    BDF=$DEV
    if ! $SUDO "$H" remove > out/remove.txt 2>&1; then
      cat out/remove.txt
      fin fail remove
    fi
    cat out/remove.txt
    finish 0
    ;;
  enum)
    enum
    finish 0
    ;;
  sweep | throughput | rate | latency | all | red | irq)
    enum
    rc=0
    loop "$MODE" || rc=$?
    finish "$rc"
    ;;
  *)
    echo "usage: run-loopback.sh probe|ready|remove|enum|sweep|throughput|rate|latency|all|red|irq [gib]"
    exit 2
    ;;
esac
