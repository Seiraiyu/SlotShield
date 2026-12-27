#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# ss-pcie-helper_test.sh: the root helper against a fake sysfs (plan 4.B Task 9, decision 13). It runs
# a copy of the helper with only its constant lines changed (SYS to RMMOD, 14 lines), as the current
# user, and checks every verb (plan 6.C: drv-load, drv-unload, drv-bind against a local repository
# and a fake kernel tree), the device match and the refusals.
#   sh sw/bench/root/ss-pcie-helper_test.sh      ok/FAIL per case; exit 1 on any FAIL
set -u
D=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/helper-test.XXXXXX") || exit 1
H=$T/helper
fails=0
mkdir -p "$T/bin"
sed -e "s|^SYS=/sys\$|SYS=$T/sys|" -e "s|^DEVDIR=/dev/vfio\$|DEVDIR=$T/dev/vfio|" \
    -e "s|^OWNER=stonelyd\$|OWNER=$(id -u)|" -e 's|^MODPROBE="modprobe vfio-pci"$|MODPROBE=true|' \
    -e 's|^LSPCI=lspci$|LSPCI="echo lspci"|' \
    -e "s|^GITDIR=/var/lib/slotshield/git\$|GITDIR=$T/git|" \
    -e "s|^REPO=https://github.com/Seiraiyu/SlotShield\$|REPO=$T/repo.git|" \
    -e "s|^KDIR=/lib/modules/.*/build\$|KDIR=$T/kdir|" \
    -e "s|^MOK=/etc/slotshield/mok/slotshield-mok\$|MOK=$T/mok|" \
    -e "s|^BUILDER=ss-build\$|BUILDER=$(id -u)|" -e 's|^RUNAS="runuser -u ss-build --"$|RUNAS=|' \
    -e 's|^PKILL="pkill -KILL -u ss-build"$|PKILL=true|' \
    -e "s|^INSMOD=insmod\$|INSMOD=$T/bin/insmod|" -e "s|^RMMOD=rmmod\$|RMMOD=$T/bin/rmmod|" \
    "$D/ss-pcie-helper" > "$H" || exit 1
n=$(diff "$D/ss-pcie-helper" "$H" | grep -c '^>')
if [ "$n" -ne 14 ]; then
  echo "FAIL the test copy differs from the helper in $n lines, not exactly its 14 constants"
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

# drv-load, drv-unload, drv-bind (plan 6.C). A local repository stands in for GitHub: commit A is on
# main, commit F only on a pull ref (how GitHub shows a fork's commit through our URL), commit E on a
# branch whose build plants a symlink where the module should be. A fake kernel tree "builds" the
# module and signs it; fake insmod and rmmod keep $T/sys/module/slotshield.
R=$T/repo.git
W=$T/work
git init -q --bare "$R"
git init -q "$W"
mkdir -p "$W/sw/driver" "$W/sw/include"
echo 'obj-m := slotshield.o' > "$W/sw/driver/Kbuild"
echo '/* a shared header */' > "$W/sw/include/h.h"
git -C "$W" add -A
git -C "$W" -c user.name=t -c user.email=t@t commit -q -m one
A=$(git -C "$W" rev-parse HEAD)
git -C "$W" push -q "$R" HEAD:refs/heads/main
echo '/* only on a pull ref */' >> "$W/sw/include/h.h"
git -C "$W" -c user.name=t -c user.email=t@t commit -q -am fork
F=$(git -C "$W" rev-parse HEAD)
git -C "$W" push -q "$R" HEAD:refs/pull/1/head
git -C "$W" checkout -q "$A"
echo '# evil' >> "$W/sw/driver/Kbuild"
git -C "$W" -c user.name=t -c user.email=t@t commit -q -am evil
E=$(git -C "$W" rev-parse HEAD)
git -C "$W" push -q "$R" HEAD:refs/heads/evil
mkdir -p "$T/kdir/scripts"
cat > "$T/kdir/Makefile" <<'EOF'
modules:
	@if grep -q evil $(M)/Kbuild; then ln -s /etc/hostname $(M)/slotshield.ko; else echo "built [$(SS_DEBUG)]" > $(M)/slotshield.ko; fi
EOF
cat > "$T/kdir/scripts/sign-file" <<'EOF'
#!/bin/sh
printf '~Module signature appended~\n' >> "$4"
EOF
cat > "$T/bin/insmod" <<EOF
#!/bin/sh
echo "insmod \$(head -n 1 "\$1") \${2:-}" >> "$T/calls"
mkdir -p "$T/sys/module/slotshield"
EOF
cat > "$T/bin/rmmod" <<EOF
#!/bin/sh
echo "rmmod \$1" >> "$T/calls"
rmdir "$T/sys/module/slotshield"
EOF
chmod +x "$T/kdir/scripts/sign-file" "$T/bin/insmod" "$T/bin/rmmod"

fresh
dev 0000:03:00.0 0x11aa 0x1556 0x108000 7
: > "$T/calls"
expect "drv-load: a short id is refused" 1 "not a full lowercase commit id" -- drv-load abc123
expect "drv-load: an unknown word is refused" 1 "unknown drv-load word 'fast'" -- drv-load "$A" fast
expect "drv-load: three words are refused" 1 "usage" -- drv-load "$A" poll debug poll
expect "drv-load: a commit on no branch (a fork's) is refused" 1 "is not on any branch" -- drv-load "$F"
expect "drv-load: a build that plants a symlink is refused" 1 "not a regular file at its own path" -- drv-load "$E"
check "and nothing was built or loaded" "$(cat "$T/calls")" ""
expect "drv-bind before drv-load is refused" 1 "slotshield is not loaded" -- drv-bind
expect "drv-load: a commit on main" 0 "loaded $A build=release mode=irq" -- drv-load "$A"
check "drv-load: built from the commit, signed, insmod with no parameter" "$(cat "$T/calls")" "insmod built [] "
expect "drv-load twice is refused" 1 "already loaded" -- drv-load "$A"
mkdir -p "$T/sys/bus/pci/drivers/slotshield"
ln -s "$T/sys/bus/pci/drivers/slotshield" "$T/sys/bus/pci/devices/0000:03:00.0/driver"
expect "drv-bind: our device" 0 "bdf=0000:03:00.0 driver=slotshield" -- drv-bind
check "drv-bind: driver_override is slotshield" "$(cat "$T/sys/bus/pci/devices/0000:03:00.0/driver_override")" slotshield
check "drv-bind: the device is reprobed" "$(cat "$T/sys/bus/pci/drivers_probe")" 0000:03:00.0
expect "drv-unload" 0 "unloaded" -- drv-unload
expect "drv-unload when not loaded" 0 "not loaded" -- drv-unload
: > "$T/calls"
expect "drv-load poll debug" 0 "loaded $A build=debug mode=poll" -- drv-load "$A" poll debug
check "drv-load poll debug: SS_DEBUG=y and irq=0" "$(cat "$T/calls")" "insmod built [y] irq=0"
expect "drv-load: debug twice is refused" 1 "debug given twice" -- drv-load "$A" debug debug
sh "$H" drv-unload > /dev/null
rm "$T/sys/bus/pci/devices/0000:03:00.0/driver"
mkdir -p "$T/sys/bus/pci/drivers/vfio-pci"
ln -s "$T/sys/bus/pci/drivers/vfio-pci" "$T/sys/bus/pci/devices/0000:03:00.0/driver"
sh "$H" drv-load "$A" > /dev/null
expect "drv-bind: a device left on vfio-pci is reported" 1 "did not bind to slotshield" -- drv-bind

rm -rf "$T"
if [ "$fails" -ne 0 ]; then
  echo "ss-pcie-helper_test: $fails case(s) failed"
  exit 1
fi
echo "ss-pcie-helper_test: every case passed"
