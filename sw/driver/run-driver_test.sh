#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# run-driver_test.sh: run-driver.sh's modes and fetch-run.sh against fakes (plan 6.C Task 9): a
# helper that records its calls, a canned kernel log, lspci and /proc/interrupts, a slotshield-tool
# that prints canned result lines, and a local repository in place of GitHub. Run by
# ci/host/sw-build.sh; prints ok/FAIL per case, exits 1 on any FAIL.
set -u
D=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/rd-test.XXXXXX") || exit 1
fails=0
A=0123456789abcdef0123456789abcdef01234567
mkdir -p "$T/bin" "$T/run"

# The driver's probe line, as on the kit: insmod (drv-load) and the rescan bind the card at once and
# drv-bind probes it again, so a load prints two. After a VFIO run vfio-pci still has the card, and
# insmod's line is missing. The lines go to probes.txt; "journal" shows the first <n> of them when
# there is a file quiet holding <n>: a log that stops being readable.
cat > "$T/bin/helper" <<'EOF'
#!/bin/sh
echo "$*" >> "$FAKE/calls"
probed() { cat "$FAKE/probe-line" >> "$FAKE/probes.txt"; }
case $1 in
  drv-load)
    if [ -e "$FAKE/hang-load" ]; then # as root's insmod: the bench user's SIGTERM doesn't reach it
      trap '' TERM
      sleep 4
      mkdir -p "$FAKE/sys/module/slotshield"
    fi
    [ ! -e "$FAKE/fail-load" ] || exit 1; [ -e "$FAKE/vfio" ] || probed; echo "loaded $2" ;;
  drv-unload)
    if [ -d "$FAKE/sys/module/slotshield" ]; then rmdir "$FAKE/sys/module/slotshield"; fi
    # a line in unload-<n> joins the kernel log at the n-th unload
    rm -f "$FAKE/bound"
    n=$(grep -c '^drv-unload' "$FAKE/calls")
    if [ -e "$FAKE/unload-$n" ]; then cat "$FAKE/unload-$n" >> "$FAKE/kernel.txt"; fi
    echo unloaded ;;
  drv-bind) [ ! -e "$FAKE/fail-bind" ] || exit 1; : > "$FAKE/bound"; rm -f "$FAKE/vfio"; probed; echo "bdf=0000:85:00.0 driver=slotshield" ;;
  lnk)
    [ ! -e "$FAKE/off" ] || exit 1
    if [ -e "$FAKE/bound" ] || [ -e "$FAKE/bm-stuck" ]; then cat "$FAKE/lspci.txt"
    else sed 's/BusMaster+/BusMaster-/' "$FAKE/lspci.txt"; fi ;;
  remove) # as unload-<n>: a line in at-remove joins the kernel log now
    if [ -e "$FAKE/at-remove" ]; then cat "$FAKE/at-remove" >> "$FAKE/kernel.txt"; fi
    if [ -e "$FAKE/left-off" ]; then mv "$FAKE/sys/bus/pci/devices/0000:85:00.0" "$FAKE/off"; fi
    echo "removed 0000:85:00.0" ;;
  rescan)
    if [ -e "$FAKE/off" ]; then mv "$FAKE/off" "$FAKE/sys/bus/pci/devices/0000:85:00.0"; else probed; fi # no driver, no probe
    echo rescanned ;;
  *) exit 1 ;;
esac
EOF
cat > "$T/bin/journal" <<'EOF'
#!/bin/sh
cat "$FAKE/kernel.txt"
if [ -e "$FAKE/quiet" ]; then head -n "$(cat "$FAKE/quiet")" "$FAKE/probes.txt"; else cat "$FAKE/probes.txt"; fi
EOF
cat > "$T/bin/tool" <<'EOF'
#!/bin/sh
shift 2
while :; do
  case $1 in
    --seed) echo "$2" >> "$FAKE/seeds"; shift 2 ;;
    --out) case $* in *" ct "*) echo samples > "$2/ct-$4.raw" ;; *" alone "*) for w in keygen encaps decaps; do echo "$w $2" > "$2/alone-$w.txt"; done ;; esac; shift 2 ;; # their captures
    --procs) o="$o${1#--}=$2 "; shift 2 ;;
    *) break ;;
  esac
done
echo "$o$*" >> "$FAKE/tool-calls"
m=$1
if [ -e "$FAKE/busy" ] && [ "$m" = ct ]; then cp "$FAKE/busy" "$FAKE/proc/pressure/cpu"; echo "9.50 1 1 1/1 1" > "$FAKE/proc/loadavg"; fi
if [ -e "$FAKE/setup" ] && [ "$m" = ct ]; then
  echo "CHECK FAILED $2: setup fault: could not write the samples to out"
  echo "SSLIB_RESULT mode=ct cmp=$2 verdict=detected errors=1"
  exit 1
fi
if [ -e "$FAKE/finding" ] && [ "$m" = ct ]; then
  echo "SSLIB_FINDING kind=possible-timing-leak in=$2 op=decaps class=1"
  echo "SSLIB_RESULT mode=ct cmp=$2 verdict=possible-leak errors=1"
  exit 1
fi
if [ "$m" = ct ]; then
  v=$(cat "$FAKE/verdict" 2> /dev/null || echo pass)
  e=0
  if [ "$v" = repeat ]; then e=1; fi
  echo "SSLIB_RESULT mode=ct cmp=$2 seed=1 verdict=$v errors=$e"
  exit "$e"
fi
if [ -e "$FAKE/fail-$m" ]; then echo "SSLIB_RESULT mode=$m errors=1"; exit 1; fi
case $m in
  info)
    dm=2
    if grep '^drv-load' "$FAKE/calls" | tail -n 1 | grep -q poll; then dm=1; fi
    if [ -e "$FAKE/wrong-mode" ]; then dm=9; fi
    im=1
    if [ -e "$FAKE/engine" ]; then im=2; fi
    # the driver's counters: probe's job, and after a kat the 167 jobs more in kat-count
    n="1 0"
    if grep -qE '^(kat|ct|alone|procs=4 stream)' "$FAKE/tool-calls"; then
      if [ "$dm" = 2 ]; then n="168 167"; else n="168 0"; fi
      if [ -e "$FAKE/kat-count" ]; then n=$(cat "$FAKE/kat-count"); fi
    fi
    echo "submitted ${n% *}, completed ${n% *}, timeouts 0, resets 0, ring errors 0, irqs ${n#* }"
    echo "SSLIB_RESULT mode=info image=$im regs=$(cat "$FAKE/regs") slots=256 drvmode=$dm errors=0" ;;
  loop)
    if [ "$2" = 100000 ]; then
      sleep 1
      echo "SSLIB_RESULT mode=loop errors=1"
      exit "$(cat "$FAKE/busy-rc")"
    fi
    if [ -e "$FAKE/hang-loop" ]; then # only its own signal ends it, and it says so
      trap 'echo tool-ended >> "$FAKE/calls"; exit 143' TERM INT HUP
      sleep 20
    fi
    echo "SSLIB_RESULT mode=loop bytes=1 errors=0" ;;
  stream) echo "SSLIB_RESULT mode=stream op=mix procs=4 jobs=1 jobs_per_s=$(cat "$FAKE/rate" 2> /dev/null || echo 120000) secs=1.0 errors=0" ;;
  alone)
    for op in keygen encaps decaps; do echo "ALONE op=$op calls=1 p50_us=$(cat "$FAKE/p50" 2> /dev/null || echo 114.2) p99_us=200.0"; done
    echo "SSLIB_RESULT mode=alone errors=0" ;;
  engines) for k in 0 1; do echo "engine $k: on faults=0 jobs=$((k * $(cat "$FAKE/engine1" 2> /dev/null || echo 5) + 1 - k))"; done; echo "SSLIB_RESULT mode=engines count=2 errors=0" ;;
  times*) echo "SSLIB_RESULT mode=$m wd_jobs=0 wd_missed=$(cat "$FAKE/wd" 2> /dev/null || echo 0) errors=0" ;;
  kat) echo "SSLIB_RESULT mode=kat cases=$(cat "$FAKE/kat-cases" 2> /dev/null || echo 167) checks=295 errors=0" ;;
  statuses) echo "SSLIB_RESULT mode=statuses checks=$(cat "$FAKE/checks" 2> /dev/null || echo 12) errors=0" ;;
  procs)
    if [ "$3" = chains ]; then for k in $(seq "$(cat "$FAKE/chain-procs" 2> /dev/null || echo 8)"); do echo "SSLIB_RESULT mode=chains chains=$(cat "$FAKE/chain-n" 2> /dev/null || echo "$4") checks=9 errors=0"; done; fi
    echo "SSLIB_RESULT mode=procs errors=0" ;;
  *) echo "SSLIB_RESULT mode=$m errors=0" ;;
esac
EOF
cat > "$T/bin/makeko" <<'EOF'
#!/bin/sh
cat "$FAKE/make.txt"
echo ko > "$FAKE/slotshield.ko"
EOF
cat > "$T/bin/loopback" <<'EOF'
#!/bin/sh
echo "loopback $*" >> "$FAKE/calls"
: > "$FAKE/vfio"
echo "SSBENCH_RESULT mode=$1 result=pass"
EOF
cat > "$T/bin/kittls" <<'EOF'
#!/bin/sh
# kit-tls.sh: what it was given, and the driver's line if it reset the card
echo "$1 s=$(cat "$KIT_S/bin/x") tool=$(basename "${KIT_TOOL%% *}") ${KIT_TOOL#* } deb=$NGINX_DEB" >> "$FAKE/kittls-calls"
if [ -e "$FAKE/card-reset" ]; then cat "$FAKE/card-reset" >> "$FAKE/kernel.txt"; fi
if [ -e "$FAKE/left-off" ]; then $KIT_HELPER remove > /dev/null; fi
if [ "$1" = gone ]; then sh -c "$KIT_KERNEL" | grep -cE "$KIT_LOST" > "$FAKE/kittls-lost"; fi
if [ "$1" = gone ]; then sh -c "$KIT_KERNEL" | grep -cE "$KIT_OOPS" > "$FAKE/kittls-oops"; fi
if [ -e "$FAKE/fail-kittls" ]; then echo "KITTLS_RESULT step=$1 result=fail checks=9 errors=1"; exit 1; fi
echo "KITTLS_RESULT step=$1 result=pass checks=9 errors=0"
EOF
chmod +x "$T/bin/kittls" "$T/bin/helper" "$T/bin/journal" "$T/bin/tool" "$T/bin/makeko" "$T/bin/loopback"

lspci_file() { # <speed> <width> [RlxdOrd+]
  printf '85:00.0 Encryption controller [1080]: Device [11aa:1556]\n' > "$T/lspci.txt"
  printf '\tControl: I/O- Mem+ BusMaster+ SpecCycle-\n\t\t\t%s ExtTag+ PhantFunc- AuxPwr- NoSnoop+\n' "${3:-RlxdOrd-}" >> "$T/lspci.txt"
  printf '\t\tLnkSta:\tSpeed %s, Width %s\n' "$1" "$2" >> "$T/lspci.txt"
}
run() { # run <mode> [commit] [words]: run-driver.sh in $T/run with every command replaced
  rm -rf "$T/run/out"
  : > "$T/calls"
  : > "$T/tool-calls"
  : > "$T/seeds"
  : > "$T/probes.txt"
  rm -f "$T/vfio"
  RC=0
  (cd "$T/run" && FAKE=$T SSDRV_SUDO= SSDRV_HELPER="$T/bin/helper" SSDRV_JOURNAL="$T/bin/journal" \
    SSDRV_MAKEKO="$T/bin/makeko" SSDRV_KO="$T/slotshield.ko" SSDRV_BUILDLIB=true \
    SSDRV_TOOL="$T/bin/tool" SSDRV_LOOPBACK="$T/bin/loopback" SSDRV_KITTLS="$T/bin/kittls" SUBAYA_INPUTS="$T/inputs" SSDRV_DEV=/dev/null \
    SSDRV_NODEPERM="$(stat -c '%a %G' /dev/null)" SSDRV_INTERRUPTS="$T/interrupts" SSDRV_SETTLE=0 SSDRV_JWAIT=0 SSDRV_SYS="$T/sys" SSDRV_PROC="$T/proc" \
    ${LIMIT:+env --default-signal=INT,HUP timeout -s "${SIG:-TERM}" -k 30 "$LIMIT"} sh "$D/run-driver.sh" "$@") > "$T/out.txt" 2>&1 || RC=$?
  LAST=$(grep '^SSDRV_RESULT' "$T/out.txt" | tail -n 1)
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

probe='2026-12-28T10:00:00-0500 bc2 kernel: slotshield 0000:85:00.0: slotshield0: SSPC v3, loopback image, 256 slots, interrupt mode'
echo "$probe" > "$T/probe-line"
echo 3 > "$T/regs"
: > "$T/kernel.txt"
: > "$T/make.txt"
echo 1 > "$T/busy-rc"
lspci_file 5GT/s x4
P=$T/sys/bus/pci/devices/0000:85:00.0
mkdir -p "$P/iommu_group"
echo 0x11aa > "$P/vendor"
echo 0x1556 > "$P/device"
echo 0x108000 > "$P/class"
echo DMA-FQ > "$P/iommu_group/type"
printf '           CPU0       CPU1\n 150:          7          3  IR-PCI-MSI-524288-edge      slotshield0\n' > "$T/interrupts"

# build: the module against the running kernel and the library, as the bench user
run build "$A"
expect "build: the module and the library" 0 "result=pass" "ko_bytes=3" "busmaster=none"
echo "WARNING: modpost: missing MODULE_DESCRIPTION() in slotshield.o" > "$T/make.txt"
run build "$A"
expect "build: a modpost warning fails it" 1 "detail=module_warnings"
: > "$T/make.txt"

# info: load, bind, the link, the tool's view; always unloaded at the end
run info "$A"
expect "info: loaded, bound, 5GT/s x4, the tool's view" 0 "result=pass" "speed=5GT/s" "width=x4" "info=0" "kernel_bad=0 dmar=0 probe=2 id_reset=0 id_reset_fail=0 card_reset_lines=0 card_lost=0 busmaster=off"
check "info: unload, load, bind, lnk, then unload and lnk at the end" "$(cut -d' ' -f1 "$T/calls" | tr '\n' ' ')" "drv-unload drv-load drv-bind lnk drv-unload lnk "
check "info: drv-load gets the commit and no words" "$(grep '^drv-load' "$T/calls")" "drv-load $A"
echo "$probe" | sed 's/v3/v4/' > "$T/probe-line"
echo 4 > "$T/regs"
run info "$A"
expect "info: register map v4 too" 0 "result=pass" "probe=2"
echo 5 > "$T/regs"
run info "$A"
expect "info: a map this script doesn't know fails it" 1 "detail=info_fields"
echo "$probe" > "$T/probe-line"
echo 3 > "$T/regs"
run info "$A" poll
expect "info poll: poll mode" 0 "result=pass"
check "info poll: drv-load gets poll" "$(grep '^drv-load' "$T/calls")" "drv-load $A poll"
: > "$T/wrong-mode"
run info "$A"
expect "info: the wrong driver mode fails it" 1 "detail=info_fields"
check "info: unloaded even on a failure" "$(tail -n 2 "$T/calls" | tr '\n' ' ')" "drv-unload lnk "
rm "$T/wrong-mode"
lspci_file 2.5GT/s x4
run info "$A"
expect "info: a Gen1 link fails it" 1 "detail=link" "speed=2.5GT/s"
lspci_file 5GT/s x4 RlxdOrd+
run info "$A"
expect "info: relaxed ordering left on fails it" 1 "detail=relaxed_ordering"
lspci_file 5GT/s x4
: > "$T/bm-stuck"
run info "$A"
expect "info: bus mastering still on after the unload fails it" 1 "detail=busmaster" "busmaster=on"
rm "$T/bm-stuck"
: > "$T/fail-bind"
run info "$A"
expect "info: a failed bind fails it" 1 "detail=drv_bind"
check "info: unloaded after the failed bind" "$(tail -n 2 "$T/calls" | tr '\n' ' ')" "drv-unload lnk "
rm "$T/fail-bind"
: > "$T/fail-load"
run info "$A"
expect "info: a refused load fails it" 1 "detail=drv_load" "busmaster=none"
check "info: nothing to unload after a refused load" "$(grep -c '^drv-unload' "$T/calls")" 1
rm "$T/fail-load"
echo '2026-12-28T10:00:01-0500 bc2 kernel: BUG: kernel NULL pointer dereference, address: 0000000000000008' >> "$T/kernel.txt"
run info "$A"
expect "info: a BUG in the kernel log fails it" 1 "detail=kernel_log" "kernel_bad=1"
: > "$T/kernel.txt"
echo '2026-12-28T10:00:01-0500 bc2 kernel: DMAR: [DMA Write NO_PASID] Request device [85:00.0] fault addr 0x10000000 [fault reason 0x05] PTE Write access is not set' >> "$T/kernel.txt"
run info "$A"
expect "info: a DMAR fault fails it" 1 "detail=dmar" "dmar=1"
echo 0 > "$T/quiet"
: > "$T/kernel.txt"
run info "$A"
rm "$T/quiet"
expect "info: no probe line in the kernel log (an unreadable journal) fails it" 1 "detail=no_probe_line" "probe=0"
run build "$A"
expect "build: needs no probe line" 0 "result=pass" "probe=0"
echo '2026-12-28T10:00:00-0500 bc2 kernel: slotshield 0000:85:00.0: BAR0 ID read ffffffffffffffff; function reset: 0; reread: 5353504300000003' > "$T/kernel.txt"
echo '2026-12-28T10:00:02-0500 bc2 kernel: slotshield 0000:85:00.0: BAR0 ID read ffffffffffffffff; function reset: -25; not read again' >> "$T/kernel.txt"
run info "$A"
expect "info: probe's ID resets are counted, done and refused" 0 "result=pass" "probe=2 id_reset=1 id_reset_fail=1"
: > "$T/kernel.txt"

# a WARN: older kernels say "WARNING: CPU", 7.0 "WARNING: file:line at func, CPU#n", or without the file
for w in 'WARNING: CPU: 3 PID: 1 at mm/slub.c:1 kfree+0x1/0x2' \
  'WARNING: mm/slub.c:6700 at free_large_kmalloc+0x5a/0x80, CPU#3: insmod/4242' \
  'WARNING: at free_large_kmalloc+0x5a/0x80, CPU#3: insmod/4242'; do
  echo "2026-12-28T10:00:01-0500 bc2 kernel: $w" > "$T/kernel.txt"
  run info "$A"
  expect "info: '$w' fails it" 1 "detail=kernel_log" "kernel_bad=1"
done
: > "$T/kernel.txt"

# the IOMMU must translate for the card before the driver may load (plan 6.D Task 20)
run info "$A"
expect "iommu: DMA-FQ goes on" 0 "result=pass" "iommu=DMA-FQ"
echo DMA > "$P/iommu_group/type"
run info "$A"
expect "iommu: DMA goes on" 0 "result=pass" "iommu=DMA"
iommu_bad() { # iommu_bad <name> <the field's value>
  run info "$A"
  expect "iommu: $1 fails it" 1 "detail=iommu" "iommu=$2" "busmaster=none"
  check "iommu: $1: nothing loaded" "$(grep -c '^drv-load\|^drv-bind' "$T/calls")" 0
}
echo identity > "$P/iommu_group/type"
iommu_bad identity identity
echo unknown > "$P/iommu_group/type"
iommu_bad "an unknown type" unknown
rm "$P/iommu_group/type"
iommu_bad "a missing type" none
mkdir "$P/iommu_group/type" # there, but it can't be read (the test may run as root)
iommu_bad "an unreadable type" none
rmdir "$P/iommu_group/type"
echo DMA-FQ > "$P/iommu_group/type"
echo 0x1557 > "$P/device"
iommu_bad "no card" none
echo 0x1556 > "$P/device"

# a card that was lost: the run fails, and never loads again (rev-6d's finding 1). Each line as
# the driver prints it, written at the n-th unload; the first is the one before the first load.
K='2026-12-29T10:00:01-0500 bc2 kernel: slotshield 0000:85:00.0:'
stuck='the card did not come back from its soft reset (-110), STATUS 2; reprogram it before loading the driver again'
lost() { # lost <what> <the unload it comes at> <loads allowed> <mode> [words]
  what=$1 at=$2 loads=$3
  shift 3
  echo "$K $line" > "$T/unload-$at"
  run "$1" "$A" ${2:+"$2"}
  rm "$T/unload-$at"
  : > "$T/kernel.txt"
  expect "$1: $what fails it" 1 "detail=card_lost" "card_lost=1"
  check "$1: $what: no load after it" "$(grep -c '^drv-load' "$T/calls")" "$loads"
}
for line in "$stuck" 'the card stopped answering; jobs fail with ENODEV' \
  'the card still shows a read pending, or is gone' \
  'the card did not start: -110, STATUS 2; reprogram it before loading the driver again'; do
  lost "'${line%%[;,(]*}' at the unload" 2 1 info
done
line=$stuck
lost "a reset that failed at the unload before the first load" 1 0 info
lost "a reset that failed at an unload" 2 1 modes
lost "a reset that failed at an unload" 2 1 handback
check "handback: no VFIO sweep on a lost card" "$(grep -c '^loopback' "$T/calls")" 0
lost "a reset that failed at the first cycle" 2 1 reload
lost "a reset that failed at the third cycle" 6 3 reload
echo "$K $stuck" > "$T/at-remove"
run reload "$A"
rm "$T/at-remove"
expect "reload: a reset that failed at the remove fails it" 1 "detail=card_lost"
check "reload: a reset that failed at the remove: no rescan, no rebind" "$(grep -c '^rescan\|^drv-bind' "$T/calls")" 1
: > "$T/kernel.txt"
# a journal that can't be read, or stops being readable: nothing would show a lost card, so every bind
# must add a probe line before the card is used again (rev-6d, second round)
quiet() { # quiet <probe lines the journal shows> <loads allowed> <mode>
  echo "$1" > "$T/quiet"
  run "$3" "$A"
  rm "$T/quiet"
  expect "$3: a journal that stops after $1 probe lines fails it" 1 "detail=no_probe_line" "probe=$1"
  check "$3: a journal that stops after $1 probe lines: the loads" "$(grep -c '^drv-load' "$T/calls")" "$2"
}
quiet 0 1 modes
quiet 2 2 modes # the second load is the last: caught at the end of the run
quiet 0 1 handback
check "handback: no VFIO sweep without the load's probe line" "$(grep -c '^loopback' "$T/calls")" 0
quiet 2 2 handback
quiet 2 1 reload # stops at the rescan
quiet 4 2 reload # at the first cycle
quiet 10 5 reload
quiet 22 11 reload # at the last cycle
: > "$T/kernel.txt"

# run-driver.sh knows a lost card by the driver's wording, so the driver must still say each of these
for p in $(sed -n "s/^LOST='.*the card (\(.*\))'$/\1/p" "$D/run-driver.sh" | tr ' |' '_ '); do
  p="the card $(echo "$p" | tr _ ' ')"
  check "the driver prints '$p'" "$(cat "$D"/ss_cdev.c "$D"/ss_pci.c | grep -q "\"$p" && echo yes)" yes
done

# loop and procs
run loop "$A"
expect "loop: 10 GiB" 0 "result=pass" "loop=0"
check "loop: the tool's calls" "$(tr '\n' ';' < "$T/tool-calls")" "info;loop 10240;"
: > "$T/fail-loop"
run loop "$A"
expect "loop: a failed loop fails it" 1 "detail=loop" "loop=1"
rm "$T/fail-loop"
run procs "$A"
expect "procs: 8 processes" 0 "result=pass" "procs=0"
check "procs: the tool's calls" "$(tr '\n' ';' < "$T/tool-calls")" "info;procs 8 loop 1280;"

# recover needs a debug build
run recover "$A"
expect "recover: refused without debug" 1 "detail=recover_needs_debug"
check "recover: nothing loaded" "$(cat "$T/calls")" ""
run recover "$A" debug
expect "recover: on a debug build" 0 "result=pass" "recover=0" "loop=0"
check "recover: drv-load gets debug" "$(grep '^drv-load' "$T/calls")" "drv-load $A debug"
check "recover: the tool's calls" "$(tr '\n' ';' < "$T/tool-calls")" "info;recover;loop 1024;"

# reload: removed under a running loop, rescanned, rebound, 10 cycles, then a loop
run reload "$A"
expect "reload: removed under load, rebound, 10 cycles, a loop" 0 "result=pass" "busy=1" "cycles=10" "loop=0" "probe=24"
check "reload: 11 loads" "$(grep -c '^drv-load' "$T/calls")" 11
check "reload: remove, then rescan" "$(grep -E '^(remove|rescan)' "$T/calls" | tr '\n' ' ')" "remove rescan "
echo 0 > "$T/busy-rc"
run reload "$A"
expect "reload: a loop that outlives the removal fails it" 1 "detail=busy_loop_finished"
echo 1 > "$T/busy-rc"

# modes: interrupt mode, then poll mode
run modes "$A"
expect "modes: interrupt then poll" 0 "result=pass" "rate-irq=0" "latency-irq=0" "rate-poll=0" "latency-poll=0" "msi_during_rate=0" "probe=4"
check "modes: drv-load without, then with poll" "$(grep '^drv-load' "$T/calls" | tr '\n' ';')" "drv-load $A;drv-load $A poll;"

# cost: a release build only, one process and then four
run cost "$A" debug
expect "cost: refused on a debug build" 1 "detail=cost_needs_release"
check "cost: nothing loaded" "$(cat "$T/calls")" ""
run cost "$A"
expect "cost: rate and latency, one process and four" 0 "result=pass" "rate=0" "latency=0" "rate-4=0" "latency-4=0"
check "cost: the tool's calls" "$(tr '\n' ';' < "$T/tool-calls")" "info;rate 200000;latency 10000;procs 4 rate 50000;procs 4 latency 10000;"

# times: a debug build only
run times "$A"
expect "times: refused without debug" 1 "detail=times_needs_debug"
run times "$A" debug
expect "times: on a debug build" 0 "result=pass" "times=0" "times-low=0"
check "times: the tool's calls" "$(tr '\n' ';' < "$T/tool-calls")" "info;times 200000;times-low 100000;"
echo 4 > "$T/regs"
run times "$A" debug
expect "times: a v4 image" 0 "result=pass" "times=0" "hold-0=0" "times-0=0" "hold-10=0" "times-10=0" "hold-50=0" "times-50=0" "latency-4=0" "latency-4-0=0" "latency-4-50=0" "times-low-50=0"
check "times: with every hold-off" "$(tr '\n' ';' < "$T/tool-calls")" "info;times 200000;times-low 100000;procs 4 latency 10000;holdoff 0;times 200000;times-low 100000;procs 4 latency 10000;holdoff 10;times 200000;times-low 100000;procs 4 latency 10000;holdoff 50;times 200000;times-low 100000;procs 4 latency 10000;"
echo 3 > "$T/regs"

# idle: a debug build only, in interrupt and in poll mode
run idle "$A"
expect "idle: refused without debug" 1 "detail=idle_needs_debug"
run idle "$A" debug
expect "idle: interrupt mode" 0 "result=pass" "idle=0"
check "idle: the tool's calls" "$(tr '\n' ';' < "$T/tool-calls")" "info;idle 20;"
run idle "$A" poll debug
expect "idle: poll mode" 0 "result=pass" "idle=0"

# handback: the driver, then VFIO, then the driver again
run handback "$A"
expect "handback: driver, VFIO sweep, driver" 0 "result=pass" "before=0" "vfio=0" "after=0" "probe=3"
check "handback: the order of calls" "$(cut -d' ' -f1 "$T/calls" | tr '\n' ' ')" \
  "drv-unload drv-load drv-bind lnk drv-unload lnk loopback drv-unload drv-load drv-bind lnk drv-unload lnk "

# the engine image's modes (plan 6.D): each needs the engine, and the loopback modes refuse it
: > "$T/engine"
run kat "$A"
expect "kat: the engine image, every NIST case" 0 "result=pass" "info=0" "kat=0"
check "kat: the tool's calls" "$(tr '\n' ';' < "$T/tool-calls")" "info;kat;info;"
# The thread's 10 ms backstop finishes every job even if no interrupt ever comes, so kat counts them
expect "kat: an interrupt per job" 0 "kat_jobs=167" "kat_irqs=167"
kat_count() { # <name> <exit> <completed> <irqs> [words]: a kat whose last info shows these counters
  echo "$3 $4" > "$T/kat-count"
  run kat "$A" ${5:-}
  if [ "$2" = 0 ]; then expect "$1" 0 "result=pass"; else expect "$1" 1 "detail=interrupts" "kat=0"; fi
  rm "$T/kat-count"
}
kat_count "kat: no interrupt at all fails it" 1 168 0
kat_count "kat: one interrupt, then none, fails it" 1 168 1
kat_count "kat: under one interrupt for two jobs fails it" 1 168 83
kat_count "kat: some completions share an interrupt" 0 168 84
kat_count "kat: more interrupts than jobs fails it" 1 168 169
kat_count "kat: no jobs counted fails it" 1 1 0
kat_count "kat: poll mode, no interrupts" 0 168 0 poll
kat_count "kat: an interrupt in poll mode fails it" 1 168 1 poll
run einfo "$A"
expect "einfo: the engine image, interrupts" 0 "result=pass" "info=0"
check "einfo: info only" "$(tr '\n' ';' < "$T/tool-calls")" "info;"
run einfo "$A" poll
expect "einfo: the engine image, poll" 0 "result=pass" "info=0"
run chains "$A"
expect "chains: 8 processes" 0 "result=pass" "chains=0"
check "chains: 100,000 chains in 8 processes" "$(tail -n 1 "$T/tool-calls")" "procs 8 chains 12500"
short() { # short <mode> <file> <figure>: every result says errors=0, and one of them did less than it should have
  echo "$3" > "$T/$2"
  run "$1" "$A"
  expect "$1: $2 $3 fails it" 1 "detail=$1_count" "$1=0"
  rm "$T/$2"
}
short kat kat-cases 166
short chains chain-procs 7
short chains chain-n 1250
short statuses checks 11
run statuses "$A"
expect "statuses: the engine's statuses" 0 "result=pass" "statuses=0"
check "statuses: the tool's call" "$(tail -n 1 "$T/tool-calls")" "statuses"
lost "a reset that failed at an unload" 2 1 emodes
run emodes "$A"
expect "emodes: interrupt then poll on the engine" 0 "result=pass" "rate-irq=0" "latency-irq=0" "rate-poll=0" "latency-poll=0" "msi_during_rate=0"
check "emodes: engine-sized runs" "$(tr '\n' ';' < "$T/tool-calls")" "info;rate 20000;latency 2000;info;rate 20000;latency 2000;cycles 200;"
# tls-<step> (plan 8.C): the archive from the run's input, then kit-tls.sh with the card in place
K='2026-12-30T10:00:01-0500 bc2 kernel: slotshield 0000:85:00.0:'
mkdir -p "$T/stk/bin" "$T/inputs/stack"
echo archive > "$T/stk/bin/x"
(cd "$T/stk" && sha256sum bin/x > SHA256SUMS && tar czf "$T/inputs/stack/tls-stack.tar.gz" .)
ST=$(sha256sum < "$T/stk/SHA256SUMS" | cut -d' ' -f1)
tls_run() { rm -rf "$T/kittls-calls" "$T/run/stack"; run "$@"; }
tls_run tls-kills "$A" "stack=$ST"
expect "tls-kills: the archive, the engine, the step" 0 "result=pass" "stack=$(echo "$ST" | cut -c1-12)" "tls=0 checks=9 errors=0"
check "tls-kills: what the step gets" "$(cat "$T/kittls-calls")" "kills s=archive tool=tool --dev /dev/null deb="
check "tls-kills: the helper sees no stack" "$(grep -c stack "$T/calls")" 0
check "tls-kills: a hash of its log" "$(grep -c '^SSDRV_CAPTURE name=tls-kills.txt ' "$T/out.txt")" 1
: > "$T/fail-kittls"
tls_run tls-kills "$A" "stack=$ST"
expect "tls-kills: a failed step fails it" 1 "detail=tls_kills" "errors=1" "busmaster=off"
rm "$T/fail-kittls"
tls_run tls-kills "$A" "stack=$(echo x | sha256sum | cut -d' ' -f1)"
expect "tls-kills: another archive than the one named" 1 "detail=stack_sums"
check "tls-kills: nothing loaded for it" "$(cat "$T/calls")" ""
tls_run tls-kills "$A"
expect "tls-kills: no hash" 1 "detail=tls_needs_stack"
tls_run tls-kills "$A" "stack=$ST" seed=1
expect "tls-kills: an option it doesn't know" 1 "detail=tls_option"
tls_run tls-ubuntu "$A" "stack=$ST"
expect "tls-ubuntu: needs the package's name" 1 "detail=tls_ubuntu_needs_deb"
tls_run tls-ubuntu "$A" "stack=$ST" deb=1.28.3-2:abc
check "tls-ubuntu: and passes it on" "$(cat "$T/kittls-calls")" "ubuntu s=archive tool=tool --dev /dev/null deb=1.28.3-2:abc"
tls_run tls-probe "$A" "stack=$ST"
expect "tls-probe: needs no driver" 0 "result=pass" "busmaster=none"
check "tls-probe: loads none" "$(cat "$T/calls")" ""
tls_run tls-resets "$A" "stack=$ST"
expect "tls-resets: needs a debug driver" 1 "detail=tls_resets_needs_debug"
# HAProxy's and OpenVPN's steps (plan 8.D)
for x in short haproxy tunnels; do
  tls_run tls-$x "$A" "stack=$ST"
  expect "tls-$x: the step runs" 0 "result=pass" "tls=0"
done
for x in happens vpnpens; do
  tls_run tls-$x "$A" "stack=$ST"
  expect "tls-$x: needs a debug driver" 1 "detail=tls_${x}_needs_debug"
  tls_run tls-$x "$A" debug "stack=$ST"
  expect "tls-$x: no reset in the kernel log" 1 "detail=no_reset_line"
done
tls_run tls-resets "$A" debug "stack=$ST"
expect "tls-resets: no reset in the kernel log" 1 "detail=no_reset_line"
echo "$K card soft-reset: 1 so far" > "$T/card-reset"
tls_run tls-resets "$A" debug "stack=$ST"
expect "tls-resets: with its resets in the kernel log" 0 "result=pass" "card_reset_lines=1"
: > "$T/kernel.txt"
tls_run tls-kills "$A" "stack=$ST"
expect "tls-kills: a reset nobody asked for" 1 "detail=card_reset"
: > "$T/kernel.txt"
tls_run tls-gone "$A" "stack=$ST"
expect "tls-gone: taking the card away may reset it" 0 "result=pass"
rm "$T/card-reset"
: > "$T/kernel.txt"
check "tls-gone: the step can look for a lost card" "$(cat "$T/kittls-lost")" 0
: > "$T/left-off"
: > "$T/fail-kittls"
tls_run tls-gone "$A" "stack=$ST"
expect "tls-gone: ended with the card off the bus" 1 "detail=tls_gone" "rescan=0" "busmaster=off"
check "tls-gone: the card comes back only when the driver is gone" "$(tail -n 4 "$T/calls" | cut -d' ' -f1 | tr '\n' ' ')" "remove drv-unload rescan lnk "
echo "$K the card did not come back from its soft reset (-110), STATUS 2; reprogram it" > "$T/at-remove"
tls_run tls-gone "$A" "stack=$ST"
expect "tls-gone: a stuck card stays off the bus" 1 "card_lost=1" "card=off_the_bus" "busmaster=none"
check "tls-gone: no rescan for it" "$(grep -c '^rescan' "$T/calls")" 0
check "tls-gone: and the step sees why" "$(cat "$T/kittls-lost")" 1
check "tls-gone: which is no crash" "$(cat "$T/kittls-oops")" 0
# every line that must end the step (rev-8d2, B2): the step sees it, and a card that is off the bus stays off
while read -r line; do
  if [ -e "$T/off" ]; then mv "$T/off" "$P"; fi
  : > "$T/kernel.txt"
  echo "bc2 kernel: $line" > "$T/at-remove"
  tls_run tls-gone "$A" "stack=$ST"
  check "tls-gone: the step sees \"$line\"" "$(cat "$T/kittls-oops")" 1
  expect "tls-gone: and the card stays off the bus" 1 "card=off_the_bus" "busmaster=none"
  check "tls-gone: with no rescan" "$(grep -c '^rescan' "$T/calls")" 0
done <<'EOF'
BUG: unable to handle page fault for address: ffffc90001234000
Oops: 0000 [#1] SMP NOPTI
WARNING: CPU: 2 PID: 99 at kernel/dma/debug.c:1100 check_unmap
WARNING: drivers/pci/remove.c:41 at pci_stop_dev+0x1c/0x80, CPU#3: tee/77
general protection fault, probably for non-canonical address 0xdead000000000100
Call Trace:
watchdog: BUG: soft lockup - CPU#4 stuck for 26s! [nginx:1234]
INFO: task nginx:1234 blocked for more than 122 seconds.
rcu: INFO: rcu_preempt detected stalls on CPUs/tasks:
DMAR: [DMA Write NO_PASID] Request device [85:00.0] fault addr 0xfff00000
pcieport 0000:80:01.0: DPC: containment event, status:0x1f01 source:0x0000
EOF
rm "$T/at-remove" "$T/left-off" "$T/fail-kittls"
if [ -e "$T/off" ]; then mv "$T/off" "$P"; fi
: > "$T/kernel.txt"
rm "$T/inputs/stack/tls-stack.tar.gz" # Subaya might hand it over unpacked
cp -R "$T/stk" "$T/inputs/stack/tls-stack"
tls_run tls-kills "$A" "stack=$ST"
expect "tls-kills: the archive unpacked" 0 "result=pass"
echo changed > "$T/inputs/stack/tls-stack/bin/x"
tls_run tls-kills "$A" "stack=$ST"
expect "tls-kills: a file that changed" 1 "detail=stack_files"
rm -r "$T/inputs/stack/tls-stack"
tls_run tls-kills "$A" "stack=$ST"
expect "tls-kills: no archive" 1 "detail=no_stack"
# ct-a, ct-b, ct-c: the timing harness (design 1827)
captures() { # the names in the capture lines, which must come before the verdict
  sed '/^SSDRV_RESULT/,$d' "$T/out.txt" | sed -n 's/^SSDRV_CAPTURE name=\([^ ]*\) .*/\1/p' | tr '\n' ' '
}
run ct-a "$A"
expect "ct-a: the harness's own checks" 0 "result=pass" "ct-sweep=0" "ct-aa=0" "ct-known=0" "ct-inject=0" "ct_jobs=167 ct_irqs=167"
check "ct-a: the tool's calls" "$(tr '\n' ';' < "$T/tool-calls")" "info;ct-sweep 16;ct aa;ct known;ct inject;info;"
check "ct-a: a line for each capture" "$(grep -c '^SSDRV_CAPTURE name=ct-[a-z]*.raw bytes=8 sha256=' "$T/out.txt")" 3
check "ct-a: the hash is the file's" "$(sed -n 's/^SSDRV_CAPTURE name=ct-aa.raw .*sha256=//p' "$T/out.txt")" "$(echo samples | sha256sum | cut -d' ' -f1)"
run ct-b "$A"
expect "ct-b: dec and enc, each with its verdict" 0 "result=pass" "seed=1" "ct-dec=0 dec_verdict=pass" "ct-enc=0 enc_verdict=pass"
check "ct-b: the tool's calls" "$(tr '\n' ';' < "$T/tool-calls")" "info;ct dec;ct enc;info;"
run ct-c "$A"
expect "ct-c: next" 0 "result=pass" "ct-next=0"
run ct-dec "$A" seed=7
check "ct-dec: dec alone, for a repeat" "$(tr '\n' ';' < "$T/tool-calls")" "info;ct dec;info;"
run ct-enc "$A" seed=7
check "ct-enc: enc alone" "$(tr '\n' ';' < "$T/tool-calls")" "info;ct enc;info;"
# the host's load beside each result: 2 s of waiting tasks at most in a run that takes about none
mkdir -p "$T/proc/pressure"
psi() { printf 'some avg10=0.00 avg60=0.00 avg300=0.00 total=%s\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=0\n' "$1"; }
psi 1000000 > "$T/proc/pressure/cpu"
echo "0.50 1 1 1/1 1" > "$T/proc/loadavg"
run ct-dec "$A"
expect "ct: a quiet host" 0 "result=pass" "dec_load=0.50:0.50 dec_cpu_wait=0ms/"
psi 3000000 > "$T/busy"
run ct-dec "$A"
expect "ct: a busy host shows beside the result and doesn't change it" 0 "result=pass" "dec_verdict=pass" "dec_load=0.50:9.50 dec_cpu_wait=2000ms/"
rm -r "$T/busy" "$T/proc"
run ct-dec "$A"
expect "ct: no figures say so" 0 "result=pass" "dec_load=none:none dec_cpu_wait=none"
: > "$T/fail-ct-sweep"
run ct-a "$A"
expect "ct-a: a failed sweep stops it" 1 "detail=ct_sweep"
check "ct-a: no comparison after a failed sweep" "$(grep -c '^ct ' "$T/tool-calls")" 0
rm "$T/fail-ct-sweep"
echo repeat > "$T/verdict"
run ct-b "$A"
expect "ct-b: a detection stops it" 1 "dec_verdict=repeat" "detail=ct_dec"
check "ct-b: and its samples' hash is there for the judge" "$(captures)" "ct-dec.raw tool-ct-dec.txt "
echo inconclusive > "$T/verdict"
run ct-b "$A"
expect "ct-b: inconclusive is no error, and says so" 0 "dec_verdict=inconclusive" "enc_verdict=inconclusive"
check "ct-b: inconclusive prints the captures" "$(captures)" "ct-dec.raw ct-enc.raw tool-ct-dec.txt tool-ct-enc.txt "
rm "$T/verdict"
run ct-b "$A" seed=77
expect "ct-b: a seed for the repeat" 0 "result=pass" "seed=77"
check "ct-b: every comparison gets it" "$(tr '\n' ' ' < "$T/seeds")" "77 77 "
check "ct-b: the helper doesn't" "$(grep -c seed "$T/calls")" 0
run ct-a "$A" seed=77
check "ct-a: the sweep gets it too" "$(tr '\n' ' ' < "$T/seeds")" "77 77 77 77 "
for x in seed= seed=x7 seed=-1 seed=0x7 seed=010 seed=1234567890123456789; do
  run ct-b "$A" "$x"
  expect "ct-b: $x is refused" 1 "detail=ct_seed"
  check "ct-b: $x loads nothing" "$(cat "$T/calls")" ""
done
run ct-b "$A" sede=7
expect "ct-b: a misspelt option is refused" 1 "detail=ct_option"
: > "$T/finding"
run ct-b "$A"
expect "ct-b: a wrong cycle count is named for what it is" 1 "detail=possible_timing_leak_ct_dec"
check "ct-b: with the tool's own line" "$(grep -c '^SSLIB_FINDING .*op=decaps class=1' "$T/out.txt")" 1
check "ct-b: and its captures" "$(captures)" "ct-dec.raw tool-ct-dec.txt "
rm "$T/finding"
: > "$T/setup"
run ct-b "$A"
expect "ct-b: a setup fault is named for what it is" 1 "dec_verdict=detected" "detail=setup_fault_ct_dec"
rm "$T/setup"
run ct-b "$A" poll
expect "ct-b: refused in poll mode" 1 "detail=ct_needs_release_irq"
check "ct-b: nothing loaded" "$(cat "$T/calls")" ""
run ct-b "$A" debug
expect "ct-b: refused on a debug build" 1 "detail=ct_needs_release_irq"
echo "168 0" > "$T/kat-count"
run ct-b "$A"
expect "ct-b: no interrupts fails it" 1 "detail=interrupts"
check "ct-b: with its captures" "$(captures)" "ct-dec.raw ct-enc.raw tool-ct-dec.txt tool-ct-enc.txt "
rm "$T/kat-count"
# ereset: jobs in flight when a client dies or the card is reset (plan 6.D Task 18)
cp "$T/kernel.txt" "$T/kernel.keep"
run ereset "$A"
expect "ereset: refused without debug" 1 "detail=ereset_needs_debug"
check "ereset: nothing loaded" "$(cat "$T/calls")" ""
run ereset "$A" debug
expect "ereset: no reset line in the kernel log fails it" 1 "detail=no_reset_line" "card_reset_lines=0"
echo '2026-12-29T10:00:01-0500 bc2 kernel: slotshield 0000:85:00.0: card soft-reset: 1 resets, 1 ring errors, 0 timeouts, 0 mid-answer' >> "$T/kernel.txt"
run ereset "$A" debug
expect "ereset: on a debug build, with its reset lines" 0 "result=pass" "kill=0" "reset=0" "kat=0" "card_reset_lines=1"
check "ereset: kills, resets, then every KAT" "$(tr '\n' ';' < "$T/tool-calls")" "info;kill 100;reset 10000;kat;"
: > "$T/fail-kat"
run ereset "$A" debug
expect "ereset: a bad KAT after the resets fails it" 1 "detail=kat_after_reset"
rm "$T/fail-kat"
run statuses "$A"
expect "statuses: a card reset nobody asked for fails it" 1 "detail=card_reset" "statuses=0"
mv "$T/kernel.keep" "$T/kernel.txt"
run info "$A"
expect "info: the engine image where loopback is expected fails it" 1 "detail=info_fields"

# plan 7.E: the cluster's modes
run eload "$A" min=100000
expect "eload: the mix, one process, the library, each operation" 0 "result=pass" "mix_jobs_per_s=120000 min=100000" "stream-decaps=0" "eload_jobs=167 eload_irqs=167"
check "eload: what it runs" "$(tr '\n' ';' < "$T/tool-calls")" "info;procs=4 stream 1500000;procs=1 stream 500000;procs=4 calls 250000;procs=4 stream 250000 keygen;procs=4 stream 250000 encaps;procs=4 stream 250000 decaps;info;"
check "eload: drv-load gets no min" "$(grep '^drv-load' "$T/calls")" "drv-load $A"
echo 99999 > "$T/rate"
run eload "$A" min=100000
expect "eload: under the minimum fails it, after every measurement" 1 "detail=below_min" "mix_jobs_per_s=99999" "stream-decaps=0"
run eload "$A"
expect "eload: without a minimum it only records" 0 "result=pass" "min=0"
rm "$T/rate"
run eload "$A" engines=2
expect "eload: counts the engines on a debug build first" 0 "result=pass" "image_engines=2" "mix_jobs_per_s=120000"
check "eload: and measures on the release build" "$(grep '^drv-load' "$T/calls" | tr '\n' ';')" "drv-load $A debug;drv-load $A;"
run eload "$A" engines=8
expect "eload: an image with another number of engines fails it" 1 "detail=engine_count" "image_engines=2"
check "eload: before anything is measured" "$(grep -c stream "$T/tool-calls")" 0
run eload "$A" engines=x
expect "eload: a number of engines that is no number" 1 "detail=engines_option"
run eload "$A" min=x
expect "eload: a minimum that is no number" 1 "detail=eload_min"
run eload "$A" debug
expect "eload: refused with debug" 1 "detail=eload_needs_release"
run elat "$A"
expect "elat: single calls" 0 "result=pass" "alone=0" "alone_jobs=167"
for w in keygen encaps decaps; do
  check "elat: a hash of alone-$w.txt" "$(sed -n "s/^SSDRV_CAPTURE name=alone-$w.txt .*sha256=//p" "$T/out.txt")" "$(sha256sum < "$T/run/out/alone-$w.txt" | cut -d' ' -f1)"
done
check "elat: what it runs" "$(tr '\n' ';' < "$T/tool-calls")" "info;alone 20000;info;"
echo 150.0 > "$T/p50"
run elat "$A"
expect "elat: a median of 150 us fails it" 1 "detail=median"
check "elat: and the medians are printed all the same" "$(grep -c "^ALONE .* p50_us=150.0 " "$T/out.txt")" 3
rm "$T/p50"
for w in escale estrike ehold; do
  run $w "$A"
  expect "$w: refused without debug" 1 "detail=${w}_needs_debug"
done
run chains "$A" debug
expect "chains debug: every engine did some of it" 0 "result=pass" "chains=0" "engines=0"
echo 0 > "$T/engine1"
run chains "$A" debug
expect "chains debug: an engine that did nothing fails it" 1 "detail=an_engine_did_nothing"
rm "$T/engine1"
run escale "$A" debug engines=8
expect "escale: an image with another number of engines fails it" 1 "detail=engine_count" "image_engines=2"
run escale "$A" debug engines=2
expect "escale: with the right one it passes" 0 "result=pass" "image_engines=2" "scale=0"
run escale "$A" debug
expect "escale: passes" 0 "result=pass" "scale=0" "scale-decaps=0"
run estrike "$A" debug
expect "estrike: passes" 0 "result=pass" "strike=0" "strike-lib=0" "strike-idle=0" "kat=0"
check "estrike: what it runs" "$(tr '\n' ';' < "$T/tool-calls")" "info;engine-resets 10000;engine-resets-lib 10000;engine-resets-apart 4000;engine-resets-idle 8000;engines;kat;"
cp "$T/kernel.txt" "$T/kernel.keep"
echo "2026-12-31T10:00:01-0500 bc2 kernel: slotshield 0000:85:00.0: card soft-reset: 1" >> "$T/kernel.txt"
run estrike "$A" debug
expect "estrike: a reset of the whole card fails it" 1 "detail=card_reset"
mv "$T/kernel.keep" "$T/kernel.txt"
run ehold "$A" debug
expect "ehold: passes" 0 "result=pass" "hold-0=0" "four-50=0"
echo 1 > "$T/wd"
run ehold "$A" debug
expect "ehold: a missed interrupt fails it" 1 "detail=wd_missed"
rm "$T/wd"
rm "$T/engine"
run kat "$A"
expect "kat: the loopback image fails it" 1 "detail=info_fields"
run einfo "$A"
expect "einfo: the loopback image fails it" 1 "detail=info_fields"
run kat "$A"
check "kat: no KAT on the wrong image" "$(grep -c '^kat' "$T/tool-calls")" 0

# bad input
run info abc
expect "a short commit is refused" 1 "detail=bad_commit"
run frobnicate "$A"
check "an unknown mode: usage, exit 2" "$RC" 2

# a time limit: the driver may not stay loaded. dash runs its trap only once the foreground tool has
# returned. It does, because timeout signals the whole process group: "tool-ended" comes first
: > "$T/hang-loop"
mkdir -p "$T/sys/module"
LIMIT=2 run loop "$A"
expect "a time limit: the run ends with a verdict" 124 "result=fail" "detail=timeout" "busmaster=off"
check "a time limit: the tool is ended, then the driver unloaded" "$(tail -n 3 "$T/calls" | tr '\n' ' ')" "tool-ended drv-unload lnk "
# dash runs no exit trap on SIGINT or SIGHUP either. (env above: a shell can't trap a signal that was
# ignored when it started, as SIGINT is in a background job)
for sig in INT HUP; do
  SIG=$sig LIMIT=2 run loop "$A"
  expect "SIG$sig: the run ends with a verdict" 124 "result=fail" "detail=interrupted" "busmaster=off"
  check "SIG$sig: the tool is ended, then the driver unloaded" "$(tail -n 3 "$T/calls" | tr '\n' ' ')" "tool-ended drv-unload lnk "
done
rm "$T/hang-loop"
: > "$T/hang-load"
LIMIT=2 run info "$A"
expect "a time limit during drv-load: a verdict" 124 "result=fail" "detail=timeout"
check "a time limit during drv-load: the driver is unloaded" "$(tail -n 2 "$T/calls" | tr '\n' ' ')" "drv-unload lnk "
rm "$T/hang-load"

# fetch-run.sh: a local repository stands in for GitHub
R=$T/repo
git init -q "$R"
git -C "$R" config uploadpack.allowAnySHA1InWant true
mkdir -p "$R/sw/driver"
mkdir -p "$R/sw/bench"
printf '#!/bin/sh\necho "ran $* out=$SSDRV_OUT"\ncat "$FAKE/probe-line" >> "$FAKE/kit-log"\n[ ! -e "$FAKE/fail-run" ] || exit 1\n[ ! -e "$FAKE/hang-run" ] || sleep 20\n' \
  > "$R/sw/driver/run-driver.sh"
cp "$D/../bench/kit-run.sh" "$R/sw/bench/"
git -C "$R" add -A
git -C "$R" -c user.name=t -c user.email=t@t commit -q -m one
C=$(git -C "$R" rev-parse HEAD)
mkdir -p "$T/fr"
# The guard's own fakes: the card's sysfs above, and a kernel log that starts with the boot, as the
# guard demands. It holds an old probe line; each run adds its own, the only one the guard may keep
printf '%s\n' '2026-12-28T09:00:00-0500 bc2 kernel: Linux version 7.0.0' "$probe" > "$T/kit-log"
fetch() { # fetch <arguments>: ss_fetch_run in $T/fr
  out=$(cd "$T/fr" && FAKE=$T SSDRV_REPO=$R KIT_SYS=$T/sys KIT_PROC=$T/proc KIT_JOURNAL="$T/bin/kitlog" \
    sh -c '. "$0"; ss_fetch_run "$@"' "$D/fetch-run.sh" "$@" 2>&1)
  RC=$?
  LAST=$(printf '%s\n' "$out" | tail -n 1)
  printf '%s\n' "$out" > "$T/out.txt"
}
printf '#!/bin/sh\ncat "$FAKE/kit-log"\n' > "$T/bin/kitlog"
chmod +x "$T/bin/kitlog"
fetch 60 info "$C" poll
check "fetch-run: runs that commit's run-driver.sh, captures in the run's out/" \
  "$(grep '^ran' "$T/out.txt")" "ran info $C poll out=$T/fr/out"
expect "fetch-run: the guard's verdict is the last line" 0 "KIT_RESULT step=info result=pass rc=0"
check "fetch-run: the guard's kernel log is in the run's out/" "$(grep -c 'SSPC v3' "$T/fr/out/kit-info-kernel.txt")" 1
: > "$T/fail-run"
fetch 60 info "$C"
expect "fetch-run: a failed run fails" 1 "KIT_RESULT step=info result=fail rc=1" "detail=command"
rm "$T/fail-run"
: > "$T/hang-run"
fetch 1 info "$C"
expect "fetch-run: a run past its limit fails" 1 "KIT_RESULT step=info result=fail rc=124" "detail=timeout"
rm "$T/hang-run"
mkdir -p "$T/sys/module/slotshield"
fetch 60 info "$C"
expect "fetch-run: a driver still loaded: nothing runs" 1 "KIT_RESULT step=info result=fail" "detail=driver_loaded"
check "fetch-run: a driver still loaded: run-driver.sh didn't start" "$(grep -c '^ran' "$T/out.txt")" 0
rmdir "$T/sys/module/slotshield"
fetch info "$C"
expect "fetch-run: no time limit is refused" 1 "SSDRV_RESULT" "result=fail detail=no_limit"
for lim in 0 00; do # timeout takes 0 as no limit
  fetch "$lim" info "$C"
  expect "fetch-run: a time limit of $lim is refused" 1 "SSDRV_RESULT mode=info" "result=fail detail=no_limit"
  check "fetch-run: a time limit of $lim: run-driver.sh didn't start" "$(grep -c '^ran' "$T/out.txt")" 0
done
check "fetch-run: the text a run sends fits Subaya's 4096 characters" "$(($(wc -m < "$D/fetch-run.sh") < 3700))" 1
fetch 60 info "$A"
case $out in
  *"SSDRV_RESULT mode=info result=fail detail=fetch"*) echo "ok   fetch-run: a commit the repository lacks fails" ;;
  *) echo "FAIL fetch-run: a commit the repository lacks: $out"; fails=$((fails + 1)) ;;
esac

rm -rf "$T"
if [ "$fails" -ne 0 ]; then
  echo "run-driver_test: $fails case(s) failed"
  exit 1
fi
echo "run-driver_test: every case passed"
