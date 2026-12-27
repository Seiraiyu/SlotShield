#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# link-probe.sh: does the kit's slot train, whatever image the kit runs? (ss 4.C Task 9a, the A/B
# check with Microchip's AN4597 demo image; docs/hw/runs/hw-317.md). Subaya runs it on bc2 after
# programming the kit:
#   suya hw run ... --script 'sh sw/bench/link-probe.sh [port] [wait_s]' --script-source repo --capture 'out/*'
# port is the root port the kit sits behind (default 0000:80:1d.0, PCIEX16(G4)_3), wait_s how long
# to wait for it to report a link (default 30). Read-only apart from one PCI rescan through the
# bench's root helper (sw/bench/root/ss-pcie-helper rescan), so a device that trained appears.
# As the bench user it can't read capability registers (lspci prints "access denied"), so link
# speed and width come from sysfs (current_link_speed, current_link_width).
# Captures in out/: link.txt (the root port and every function behind it), lspci-nn.txt, kernel.txt.
# The last line is SSBENCH_RESULT mode=link-probe result=pass|fail port=<bdf> width=<n> speed=<s>
# devices=<vendor:device,...>; pass means the port reports a link of width > 0.
set -u
PORT=${1:-0000:80:1d.0}
WAIT=${2:-30}
SYS=${SSBENCH_SYS:-/sys}
SUDO=${SSBENCH_SUDO-sudo -n}
H=${SSBENCH_HELPER:-/usr/local/sbin/ss-pcie-helper}
LSPCI=${SSBENCH_LSPCI:-lspci}
JOURNAL=${SSBENCH_JOURNAL:-journalctl -k --no-pager -o short-iso}
mkdir -p out
START=$(date '+%Y-%m-%d %H:%M:%S')
P=$SYS/bus/pci/devices/$PORT
[ -d "$P" ] || { echo "SSBENCH_RESULT mode=link-probe result=fail port=$PORT detail=no_such_port"; exit 1; }

width() { cat "$P/current_link_width" 2>/dev/null || echo "?"; }
speed() { cat "$P/current_link_speed" 2>/dev/null | tr ' ' '_' || echo "?"; }

i=0
while [ "$(width)" = 0 ] && [ "$i" -lt "$WAIT" ]; do
  sleep 1
  i=$((i + 1))
done
echo "port $PORT: width $(width), speed $(speed) after ${i}s" | tee out/link.txt
$SUDO "$H" rescan >> out/link.txt 2>&1 || echo "rescan: the helper refused or failed" >> out/link.txt
sleep 2

# Every function on the port's secondary bus.
DEVS=
sec=$(cat "$P/secondary_bus_number" 2>/dev/null || echo)
dom=${PORT%%:*}
if [ -n "$sec" ]; then
  bus=$(printf '%02x' "$sec")
  for d in "$SYS"/bus/pci/devices/"$dom":"$bus":*; do
    [ -d "$d" ] || continue
    v=$(cat "$d/vendor"); dv=$(cat "$d/device"); c=$(cat "$d/class")
    echo "behind $PORT: $(basename "$d") vendor $v device $dv class $c width $(cat "$d/current_link_width" 2>/dev/null) speed $(cat "$d/current_link_speed" 2>/dev/null)" | tee -a out/link.txt
    DEVS="${DEVS}${DEVS:+,}${v#0x}:${dv#0x}"
  done
fi
{
  echo "port $PORT after the rescan: width $(width), speed $(speed)"
  $LSPCI -vv -s "$PORT" 2>&1
} >> out/link.txt
$LSPCI -nn > out/lspci-nn.txt 2>&1
$JOURNAL --since "$START" 2>/dev/null | grep -E -i 'pci|aer|dmar|vfio' > out/kernel.txt || true

W=$(width)
if [ "$W" != 0 ] && [ "$W" != "?" ]; then R=pass; else R=fail; fi
echo "SSBENCH_RESULT mode=link-probe result=$R port=$PORT width=$W speed=$(speed) devices=${DEVS:-none}"
[ "$R" = pass ]
