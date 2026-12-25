#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# run-loopback.sh: the ss 4 bench run's script (design 1670, "Host access on bc2"). Subaya runs it
# on bc2, in the build's source tree, after it has programmed the kit:
#   suya hw run --runner polarfire-bench-1 --board splash-a --build <pcie-regen build> \
#     --program splash-a --script 'sh sw/bench/run-loopback.sh all' --capture 'out/*' \
#     --script-timeout 3600 --wait
# Plan 4.C runs it; plan 4.B only writes it. Steps: rescan, wait for our device, bind it to vfio-pci,
# record the link, build ssdma-loop with the host's cc, run it in the given mode
# (all|sweep|throughput|rate|latency|red). Captures: out/lspci.txt, out/ssdma.txt.
# The device must have been removed (ss-pcie-helper remove) by a script-only run before programming.
set -eu
MODE=${1:-all}
H=/usr/local/sbin/ss-pcie-helper
mkdir -p out
sudo -n "$H" rescan
i=0
until sudo -n "$H" lnk > out/lspci.txt 2>/dev/null; do
  i=$((i + 1))
  if [ "$i" -ge 20 ]; then
    echo "run-loopback: our device did not appear within 10 s of the rescan"
    exit 1
  fi
  sleep 0.5
done
B=$(sudo -n "$H" bind)
echo "$B"
BDF=${B#bdf=}
BDF=${BDF%% *}
GRP=${B##*group=}
sudo -n "$H" lnk > out/lspci.txt
grep -E 'LnkCap:|LnkSta:' out/lspci.txt || true
sh sw/bench/build.sh
rc=0
sw/bench/ssdma-loop --bdf "$BDF" --group "/dev/vfio/$GRP" --mode "$MODE" > out/ssdma.txt 2>&1 || rc=$?
cat out/ssdma.txt
exit "$rc"
