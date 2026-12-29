#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# ss-pcie-helper_test.sh: the root helper against a fake sysfs (plan 4.B Task 9, decision 13). It runs
# a copy of the helper with only its constant lines changed (SYS to RMMOD, 16 lines), as the current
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
    -e "s|^KILLALL=\"runuser -u ss-build -- kill -KILL -1\"\$|KILLALL=$T/bin/killall|" \
    -e "s|^PGREP=\"pgrep -u ss-build\"\$|PGREP=$T/bin/pgrep|" -e "s|^CHOWN=chown\$|CHOWN=$T/bin/chown|" \
    -e "s|^INSMOD=insmod\$|INSMOD=$T/bin/insmod|" -e "s|^RMMOD=rmmod\$|RMMOD=$T/bin/rmmod|" \
    "$D/ss-pcie-helper" > "$H" || exit 1
n=$(diff "$D/ss-pcie-helper" "$H" | grep -c '^>')
if [ "$n" -ne 16 ]; then
  echo "FAIL the test copy differs from the helper in $n lines, not exactly its 16 constants"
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
# main, commit F only on a pull ref (how GitHub shows a fork's commit through our URL), and three
# branches whose builds misbehave: E plants a symlink where the module should be, P moves the module's
# directory and leaves a symlink to it, and L fails its make but leaves a process behind that marks
# every later build's tree as tampered (PR #74's review). A fake kernel tree "builds" the module (a
# good build takes 0.2 s, time enough for such a process to strike) and signs it; fake insmod and
# rmmod keep $T/sys/module/slotshield. The fake kill-all and pgrep stand for $BUILDER's processes
# by the pids in $LINGER_PIDS (the host lane has no procps; a zombie counts as gone). A make rule
# records a pid there itself before it ends: if the background process wrote its own, a busy
# machine could run the helper's reap first, and the fakes would see no process (host run 30194).
# The fake kill-all kills 0.3 s later, in the background, so reap's wait-until-none loop is what
# makes the processes gone (PR #74's second review). The fake chown records its calls (the test
# isn't root); a good build leaves its directory 0777 and the module 0666, and the fake insmod
# records the modes root's copy saw. Branch S's make takes 30 s, for the SIGTERM case.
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
for b in parent linger slow; do
  git -C "$W" checkout -q "$A"
  echo "# $b" >> "$W/sw/driver/Kbuild"
  git -C "$W" -c user.name=t -c user.email=t@t commit -q -am "$b"
  git -C "$W" push -q "$R" HEAD:refs/heads/"$b"
done
P=$(git -C "$R" rev-parse refs/heads/parent)
L=$(git -C "$R" rev-parse refs/heads/linger)
S=$(git -C "$R" rev-parse refs/heads/slow)
mkdir -p "$T/kdir/scripts"
cat > "$T/kdir/Makefile" <<'EOF'
modules:
	@if grep -q evil $(M)/Kbuild; then ln -s /etc/hostname $(M)/slotshield.ko; \
	elif grep -q parent $(M)/Kbuild; then echo built > $(M)/slotshield.ko; mv $(M) $(M).real; ln -s $(M).real $(M); \
	elif grep -q linger $(M)/Kbuild; then \
	  sh -c 'sleep 1; n=0; while [ $$n -lt 500 ]; do for f in /tmp/ss-drv.*/src/sw/driver; do [ -d "$$f" ] && : > "$$f/tampered"; done; n=$$((n + 1)); sleep 0.01; done' ss-linger-marker > /dev/null 2>&1 & \
	  sleep 1; echo $$! >> "$(LINGER_PIDS)"; exit 1; \
	elif grep -q slow $(M)/Kbuild; then echo $$$$ >> "$(LINGER_PIDS)"; exec sleep 30; \
	else sleep 0.2; if [ -e $(M)/tampered ]; then echo tampered; else echo "built [$(SS_DEBUG)]"; fi > $(M)/slotshield.ko; \
	  chmod 0777 $(M); chmod 0666 $(M)/slotshield.ko; fi
EOF
LINGER_PIDS=$T/linger.pids
export LINGER_PIDS
cat > "$T/bin/killall" <<EOF
#!/bin/sh
echo kill >> "$T/kills"
# like kill -1, only the processes there now: the pids are read before the 0.3 s delay
pids=\$(cat "$T/linger.pids" 2> /dev/null)
(sleep 0.3; for p in \$pids; do kill -KILL "\$p" 2> /dev/null; done) > /dev/null 2>&1 &
exit 0
EOF
cat > "$T/bin/pgrep-broken" <<'EOF'
#!/bin/sh
exit 2
EOF
cat > "$T/bin/chown-swap" <<'EOF'
#!/bin/sh
# when root takes the tree, swap the module for a symlink: the checks must come after this
if [ "$2" = root:root ]; then ln -sf /etc/hostname "$3/sw/driver/slotshield.ko"; fi
EOF
cat > "$T/bin/pgrep" <<EOF
#!/bin/sh
for p in \$(cat "$T/linger.pids" 2> /dev/null); do
  st=\$(cut -d ' ' -f 3 "/proc/\$p/stat" 2> /dev/null)
  if [ -n "\$st" ] && [ "\$st" != Z ]; then echo "\$p"; exit 0; fi
done
exit 1
EOF
cat > "$T/bin/chown" <<EOF
#!/bin/sh
echo "\$*" >> "$T/chowns"
EOF
chmod +x "$T/bin/killall" "$T/bin/pgrep" "$T/bin/chown" "$T/bin/pgrep-broken" "$T/bin/chown-swap"
cat > "$T/kdir/scripts/sign-file" <<'EOF'
#!/bin/sh
printf '~Module signature appended~\n' >> "$4"
EOF
cat > "$T/bin/insmod" <<EOF
#!/bin/sh
echo "insmod \$(head -n 1 "\$1") \${2:-}" >> "$T/calls"
d=\$(dirname "\$1")
stat -c %a "\$d/src/sw/driver" "\$d/src/sw/driver/slotshield.ko" | tr '\n' ' ' >> "$T/modes"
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
expect "drv-load: a build that puts a symlink above the module is refused" 1 "not a regular file at its own path" -- drv-load "$P"
: > "$T/kills"
expect "drv-load: a failed make" 1 "did not build from $L" -- drv-load "$L"
check "drv-load: a failed make still kills the builder's processes, before and on the way out" \
  "$([ "$(wc -l < "$T/kills")" -ge 2 ] && echo yes || echo "no ($(wc -l < "$T/kills"))")" yes
check "drv-load: the failed build's lingering process was there, and is gone" \
  "$([ -s "$T/linger.pids" ] && echo there) $("$T/bin/pgrep" || echo gone)" "there gone"
check "and nothing was built or loaded" "$(cat "$T/calls")" ""
expect "drv-bind before drv-load is refused" 1 "slotshield is not loaded" -- drv-bind
: > "$T/kills"
: > "$T/chowns"
: > "$T/modes"
expect "drv-load: a commit on main" 0 "loaded $A build=release mode=irq" -- drv-load "$A"
check "drv-load: built from the commit, signed, insmod with no parameter" "$(cat "$T/calls")" "insmod built [] "
check "drv-load: the builder's processes are killed before and after make" \
  "$([ "$(wc -l < "$T/kills")" -ge 3 ] && echo yes || echo "no ($(wc -l < "$T/kills"))")" yes
check "drv-load: the source tree is root's before the checks" "$(grep -c '^-R root:root /tmp/ss-drv\.' "$T/chowns")" 1
check "drv-load: nothing in the tree root copies from is writable by group or others" "$(cat "$T/modes")" "755 644 "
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
sh "$H" drv-unload > /dev/null

# The one-line switch to main only (ACCEPT=main), and the owner check (a builder that isn't the
# module's owner: uid 0 here, since the test isn't root and can't write as anyone else)
cp "$H" "$T/helper-all"
sed 's|^ACCEPT=branches$|ACCEPT=main|' "$T/helper-all" > "$H"
expect "ACCEPT=main: a branch commit is refused" 1 "is not on main" -- drv-load "$E"
expect "ACCEPT=main: a commit on main" 0 "loaded $A build=release" -- drv-load "$A"
sh "$H" drv-unload > /dev/null
sed 's|^BUILDER=[0-9]*$|BUILDER=0|' "$T/helper-all" > "$H"
expect "drv-load: a module its builder didn't write is refused" 1 "was not written by 0" -- drv-load "$A"
sed "s|^PGREP=.*|PGREP=$T/bin/pgrep-broken|" "$T/helper-all" > "$H"
expect "drv-load: a pgrep that fails (exit 2) fails it closed" 1 "cannot confirm that no" -- drv-load "$A"
sed "s|^CHOWN=.*|CHOWN=$T/bin/chown-swap|" "$T/helper-all" > "$H"
expect "drv-load: the checks come after root takes the tree" 1 "not a regular file at its own path" -- drv-load "$A"
cp "$T/helper-all" "$H"

# SIGTERM mid-build (a timed-out or cancelled bench run): the helper must still reap and clean up
: > "$T/kills"
n0=$(wc -l < "$T/linger.pids")
d0=$(ls -d /tmp/ss-drv.* 2> /dev/null | wc -l)
sh "$H" drv-load "$S" > "$T/term.txt" 2>&1 &
hp=$!
i=0
while [ "$(wc -l < "$T/linger.pids")" -le "$n0" ] && [ "$i" -lt 100 ]; do
  i=$((i + 1))
  sleep 0.1
done
check "drv-load: the slow make was running when SIGTERM came" \
  "$([ "$(wc -l < "$T/linger.pids")" -gt "$n0" ] && echo yes || echo no)" yes
ts=$(date +%s)
kill -TERM "$hp"
trc=0
wait "$hp" || trc=$?
te=$(date +%s)
check "drv-load: SIGTERM mid-build exits 1 through the traps" "$trc" 1
check "drv-load: SIGTERM mid-build exits within 5 s, not after make (make runs in the background)" \
  "$([ $((te - ts)) -le 5 ] && echo yes || echo "no ($((te - ts)) s)")" yes
check "drv-load: SIGTERM mid-build still kills the builder's processes" \
  "$([ "$(wc -l < "$T/kills")" -ge 2 ] && echo yes || echo "no ($(wc -l < "$T/kills"))") $("$T/bin/pgrep" || echo gone)" "yes gone"
check "drv-load: SIGTERM mid-build leaves no build directory" "$(ls -d /tmp/ss-drv.* 2> /dev/null | wc -l)" "$d0"
"$T/bin/killall"

rm -rf "$T"
if [ "$fails" -ne 0 ]; then
  echo "ss-pcie-helper_test: $fails case(s) failed"
  exit 1
fi
echo "ss-pcie-helper_test: every case passed"
