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
TOOL=ssdma-loop
LOOP=${SSBENCH_LOOP:-sw/bench/ssdma-loop}
BUILD=${SSBENCH_BUILD:-sh sw/bench/build.sh}
ARGS="--gib $GIB"
CAP=ssdma
WANT_DMAR=no
if [ "$MODE" = red ]; then WANT_DMAR=yes; fi
. "$(dirname "$0")/bench-lib.sh"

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
