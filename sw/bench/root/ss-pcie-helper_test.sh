#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# ss-pcie-helper_test.sh: the root helper against a fake sysfs (plan 4.B Task 9, decision 13). It runs
# a copy of the helper with only its constant lines changed (SYS, DEVDIR, OWNER, MODPROBE, LSPCI), as
# the current user, and checks every verb, the device match and the refusals.
#   sh sw/bench/root/ss-pcie-helper_test.sh      ok/FAIL per case; exit 1 on any FAIL
set -u
D=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/helper-test.XXXXXX") || exit 1
H=$T/helper
fails=0
sed -e "s|^SYS=/sys\$|SYS=$T/sys|" -e "s|^DEVDIR=/dev/vfio\$|DEVDIR=$T/dev/vfio|" \
    -e "s|^OWNER=stonelyd\$|OWNER=$(id -un)|" -e 's|^MODPROBE="modprobe vfio-pci"$|MODPROBE=true|' \
    -e 's|^LSPCI=lspci$|LSPCI="echo lspci"|' "$D/ss-pcie-helper" > "$H" || exit 1
n=$(diff "$D/ss-pcie-helper" "$H" | grep -c '^>')
if [ "$n" -ne 5 ]; then
  echo "FAIL the test copy differs from the helper in $n lines, not exactly its 5 constants"
  exit 1
fi

fresh() { rm -rf "$T/sys" "$T/dev"; mkdir -p "$T/sys/bus/pci/devices" "$T/dev/vfio"; }
dev() { # dev <bdf> <vendor> <device> <class> <iommu group>
  p=$T/sys/bus/pci/devices/$1
  g=$T/sys/kernel/iommu_groups/$5
  mkdir -p "$p" "$g/devices"
  echo "$2" > "$p/vendor"
  echo "$3" > "$p/device"
  echo "$4" > "$p/class"
  ln -s "$g" "$p/iommu_group"
  : > "$g/devices/$1"
}
check() { # check <name> <got> <want>
  if [ "$2" = "$3" ]; then echo "ok   $1"
  else
    echo "FAIL $1: got '$2', want '$3'"
    fails=$((fails + 1))
  fi
}
expect() { # expect <name> <want exit> <pattern> -- <args>
  name=$1 want=$2 pat=$3
  shift 4
  out=$(sh "$H" "$@" 2>&1)
  got=$?
  if [ "$got" -eq "$want" ] && printf '%s\n' "$out" | grep -qF -- "$pat"; then echo "ok   $name"
  else
    echo "FAIL $name: exit $got (want $want), pattern '$pat'"
    printf '%s\n' "$out" | sed 's/^/     | /'
    fails=$((fails + 1))
  fi
}

# Our card next to a GPU, each alone in its group.
fresh
dev 0000:01:00.0 0x10de 0x2204 0x030000 1
dev 0000:03:00.0 0x11aa 0x1556 0x108000 7
: > "$T/dev/vfio/7"
expect "bind: our one device" 0 "bdf=0000:03:00.0 group=7" -- bind
check "bind: driver_override is vfio-pci" "$(cat "$T/sys/bus/pci/devices/0000:03:00.0/driver_override")" vfio-pci
check "bind: the device is reprobed" "$(cat "$T/sys/bus/pci/drivers_probe")" 0000:03:00.0
expect "lnk: lspci for our device only" 0 "lspci -vv -s 0000:03:00.0" -- lnk
expect "remove: our device" 0 "removed 0000:03:00.0" -- remove
check "remove: writes 1 to its remove file" "$(cat "$T/sys/bus/pci/devices/0000:03:00.0/remove")" 1
expect "rescan" 0 "rescanned" -- rescan
check "rescan: writes 1 to the bus rescan file" "$(cat "$T/sys/bus/pci/rescan")" 1
check "the GPU is untouched" "$(ls "$T/sys/bus/pci/devices/0000:01:00.0" | tr '\n' ' ')" "class device iommu_group vendor "
expect "no verb" 1 "usage" --
expect "an unknown verb" 1 "unknown verb" -- reboot
expect "two verbs" 1 "usage" -- bind remove

# Our IDs with another class are not ours.
fresh
dev 0000:03:00.0 0x11aa 0x1556 0x000000 7
expect "the right IDs with another class: refused" 1 "found 0" -- bind

# Two candidates: refuse rather than guess.
fresh
dev 0000:03:00.0 0x11aa 0x1556 0x108000 7
dev 0000:04:00.0 0x11aa 0x1556 0x108000 8
expect "two matching devices: refused" 1 "found 2" -- remove
check "and neither is removed" "$(ls "$T/sys/bus/pci/devices/0000:03:00.0" "$T/sys/bus/pci/devices/0000:04:00.0" | grep -c remove)" 0

# A shared IOMMU group: VFIO cannot take the device safely.
fresh
dev 0000:03:00.0 0x11aa 0x1556 0x108000 7
: > "$T/sys/kernel/iommu_groups/7/devices/0000:00:1c.0"
: > "$T/dev/vfio/7"
expect "a shared IOMMU group: refused" 1 "shares IOMMU group 7" -- bind
check "and driver_override is not written" \
  "$([ -e "$T/sys/bus/pci/devices/0000:03:00.0/driver_override" ] && echo written || echo untouched)" untouched

rm -rf "$T"
if [ "$fails" -ne 0 ]; then
  echo "ss-pcie-helper_test: $fails case(s) failed"
  exit 1
fi
echo "ss-pcie-helper_test: every case passed"
