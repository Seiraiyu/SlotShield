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

cat > "$T/bin/helper" <<'EOF'
#!/bin/sh
echo "$*" >> "$FAKE/calls"
case $1 in
  drv-load) [ ! -e "$FAKE/fail-load" ] || exit 1; echo "loaded $2" ;;
  drv-unload) rm -f "$FAKE/bound"; echo unloaded ;;
  drv-bind) [ ! -e "$FAKE/fail-bind" ] || exit 1; : > "$FAKE/bound"; echo "bdf=0000:85:00.0 driver=slotshield" ;;
  lnk)
    if [ -e "$FAKE/bound" ] || [ -e "$FAKE/bm-stuck" ]; then cat "$FAKE/lspci.txt"
    else sed 's/BusMaster+/BusMaster-/' "$FAKE/lspci.txt"; fi ;;
  remove) echo "removed 0000:85:00.0" ;;
  rescan) echo rescanned ;;
  *) exit 1 ;;
esac
EOF
cat > "$T/bin/journal" <<'EOF'
#!/bin/sh
cat "$FAKE/kernel.txt"
EOF
cat > "$T/bin/tool" <<'EOF'
#!/bin/sh
shift 2
echo "$*" >> "$FAKE/tool-calls"
m=$1
if [ -e "$FAKE/fail-$m" ]; then echo "SSLIB_RESULT mode=$m errors=1"; exit 1; fi
case $m in
  info)
    dm=2
    if grep '^drv-load' "$FAKE/calls" | tail -n 1 | grep -q poll; then dm=1; fi
    if [ -e "$FAKE/wrong-mode" ]; then dm=9; fi
    im=1
    if [ -e "$FAKE/engine" ]; then im=2; fi
    echo "SSLIB_RESULT mode=info image=$im regs=3 slots=256 drvmode=$dm errors=0" ;;
  loop)
    if [ "$2" = 100000 ]; then
      sleep 1
      echo "SSLIB_RESULT mode=loop errors=1"
      exit "$(cat "$FAKE/busy-rc")"
    fi
    echo "SSLIB_RESULT mode=loop bytes=1 errors=0" ;;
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
echo "SSBENCH_RESULT mode=$1 result=pass"
EOF
chmod +x "$T/bin/helper" "$T/bin/journal" "$T/bin/tool" "$T/bin/makeko" "$T/bin/loopback"

lspci_file() { # <speed> <width> [RlxdOrd+]
  printf '85:00.0 Encryption controller [1080]: Device [11aa:1556]\n' > "$T/lspci.txt"
  printf '\tControl: I/O- Mem+ BusMaster+ SpecCycle-\n\t\t\t%s ExtTag+ PhantFunc- AuxPwr- NoSnoop+\n' "${3:-RlxdOrd-}" >> "$T/lspci.txt"
  printf '\t\tLnkSta:\tSpeed %s, Width %s\n' "$1" "$2" >> "$T/lspci.txt"
}
run() { # run <mode> [commit] [words]: run-driver.sh in $T/run with every command replaced
  rm -rf "$T/run/out"
  : > "$T/calls"
  : > "$T/tool-calls"
  RC=0
  (cd "$T/run" && FAKE=$T SSDRV_SUDO= SSDRV_HELPER="$T/bin/helper" SSDRV_JOURNAL="$T/bin/journal" \
    SSDRV_MAKEKO="$T/bin/makeko" SSDRV_KO="$T/slotshield.ko" SSDRV_BUILDLIB=true \
    SSDRV_TOOL="$T/bin/tool" SSDRV_LOOPBACK="$T/bin/loopback" SSDRV_DEV=/dev/null \
    SSDRV_NODEPERM="$(stat -c '%a %G' /dev/null)" SSDRV_INTERRUPTS="$T/interrupts" SSDRV_SETTLE=0 \
    sh "$D/run-driver.sh" "$@") > "$T/out.txt" 2>&1 || RC=$?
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
echo "$probe" > "$T/kernel.txt"
: > "$T/make.txt"
echo 1 > "$T/busy-rc"
lspci_file 5GT/s x4
printf '           CPU0       CPU1\n 150:          7          3  IR-PCI-MSI-524288-edge      slotshield0\n' > "$T/interrupts"

# build: the module against the running kernel and the library, as the bench user
run build "$A"
expect "build: the module and the library" 0 "result=pass" "ko_bytes=3"
echo "WARNING: modpost: missing MODULE_DESCRIPTION() in slotshield.o" > "$T/make.txt"
run build "$A"
expect "build: a modpost warning fails it" 1 "detail=module_warnings"
: > "$T/make.txt"

# info: load, bind, the link, the tool's view; always unloaded at the end
run info "$A"
expect "info: loaded, bound, 5GT/s x4, the tool's view" 0 "result=pass" "speed=5GT/s" "width=x4" "info=0" "kernel_bad=0 dmar=0 probe=1 id_reset=0 id_reset_fail=0 card_reset_lines=0 busmaster=off"
check "info: unload, load, bind, lnk, then unload and lnk at the end" "$(cut -d' ' -f1 "$T/calls" | tr '\n' ' ')" "drv-unload drv-load drv-bind lnk drv-unload lnk "
check "info: drv-load gets the commit and no words" "$(grep '^drv-load' "$T/calls")" "drv-load $A"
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
expect "info: a refused load fails it" 1 "detail=drv_load"
check "info: nothing to unload after a refused load" "$(grep -c '^drv-unload' "$T/calls")" 1
rm "$T/fail-load"
echo '2026-12-28T10:00:01-0500 bc2 kernel: BUG: kernel NULL pointer dereference, address: 0000000000000008' >> "$T/kernel.txt"
run info "$A"
expect "info: a BUG in the kernel log fails it" 1 "detail=kernel_log" "kernel_bad=1"
echo "$probe" > "$T/kernel.txt"
echo '2026-12-28T10:00:01-0500 bc2 kernel: DMAR: [DMA Write NO_PASID] Request device [85:00.0] fault addr 0x10000000 [fault reason 0x05] PTE Write access is not set' >> "$T/kernel.txt"
run info "$A"
expect "info: a DMAR fault fails it" 1 "detail=dmar" "dmar=1"
: > "$T/kernel.txt"
run info "$A"
expect "info: no probe line in the kernel log (an unreadable journal) fails it" 1 "detail=no_probe_line" "probe=0"
run build "$A"
expect "build: needs no probe line" 0 "result=pass" "probe=0"
echo '2026-12-28T10:00:00-0500 bc2 kernel: slotshield 0000:85:00.0: BAR0 ID read ffffffffffffffff; function reset: 0; reread: 5353504300000003' > "$T/kernel.txt"
echo "$probe" >> "$T/kernel.txt"
echo '2026-12-28T10:00:02-0500 bc2 kernel: slotshield 0000:85:00.0: BAR0 ID read ffffffffffffffff; function reset: -25; not read again' >> "$T/kernel.txt"
run info "$A"
expect "info: probe's ID resets are counted, done and refused" 0 "result=pass" "probe=1 id_reset=1 id_reset_fail=1"
echo "$probe" > "$T/kernel.txt"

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
expect "reload: removed under load, rebound, 10 cycles, a loop" 0 "result=pass" "busy=1" "cycles=10" "loop=0"
check "reload: 11 loads" "$(grep -c '^drv-load' "$T/calls")" 11
check "reload: remove, then rescan" "$(grep -E '^(remove|rescan)' "$T/calls" | tr '\n' ' ')" "remove rescan "
echo 0 > "$T/busy-rc"
run reload "$A"
expect "reload: a loop that outlives the removal fails it" 1 "detail=busy_loop_finished"
echo 1 > "$T/busy-rc"

# modes: interrupt mode, then poll mode
run modes "$A"
expect "modes: interrupt then poll" 0 "result=pass" "rate-irq=0" "latency-irq=0" "rate-poll=0" "latency-poll=0" "msi_during_rate=0"
check "modes: drv-load without, then with poll" "$(grep '^drv-load' "$T/calls" | tr '\n' ';')" "drv-load $A;drv-load $A poll;"

# handback: the driver, then VFIO, then the driver again
run handback "$A"
expect "handback: driver, VFIO sweep, driver" 0 "result=pass" "before=0" "vfio=0" "after=0"
check "handback: the order of calls" "$(cut -d' ' -f1 "$T/calls" | tr '\n' ' ')" \
  "drv-unload drv-load drv-bind lnk drv-unload lnk loopback drv-unload drv-load drv-bind lnk drv-unload lnk "

# the engine image's modes (plan 6.D): each needs the engine, and the loopback modes refuse it
: > "$T/engine"
run kat "$A"
expect "kat: the engine image, every NIST case" 0 "result=pass" "info=0" "kat=0"
check "kat: the tool's calls" "$(tr '\n' ';' < "$T/tool-calls")" "info;kat;"
run chains "$A"
expect "chains: 8 processes" 0 "result=pass" "chains=0"
check "chains: 100,000 chains in 8 processes" "$(tail -n 1 "$T/tool-calls")" "procs 8 chains 12500"
run statuses "$A"
expect "statuses: the engine's statuses" 0 "result=pass" "statuses=0"
check "statuses: the tool's call" "$(tail -n 1 "$T/tool-calls")" "statuses"
run emodes "$A"
expect "emodes: interrupt then poll on the engine" 0 "result=pass" "rate-irq=0" "latency-irq=0" "rate-poll=0" "latency-poll=0" "msi_during_rate=0"
check "emodes: engine-sized runs" "$(tr '\n' ';' < "$T/tool-calls")" "info;rate 20000;latency 2000;info;rate 20000;latency 2000;cycles 200;"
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
rm "$T/engine"
run kat "$A"
expect "kat: the loopback image fails it" 1 "detail=info_fields"
check "kat: no KAT on the wrong image" "$(grep -c '^kat' "$T/tool-calls")" 0

# bad input
run info abc
expect "a short commit is refused" 1 "detail=bad_commit"
run frobnicate "$A"
check "an unknown mode: usage, exit 2" "$RC" 2

# fetch-run.sh: a local repository stands in for GitHub
R=$T/repo
git init -q "$R"
git -C "$R" config uploadpack.allowAnySHA1InWant true
mkdir -p "$R/sw/driver"
printf '#!/bin/sh\necho "ran $* out=$SSDRV_OUT"\n' > "$R/sw/driver/run-driver.sh"
git -C "$R" add -A
git -C "$R" -c user.name=t -c user.email=t@t commit -q -m one
C=$(git -C "$R" rev-parse HEAD)
mkdir -p "$T/fr"
out=$(cd "$T/fr" && SSDRV_REPO=$R sh -c ". '$D/fetch-run.sh'; ss_fetch_run info $C poll" 2>&1)
check "fetch-run: runs that commit's run-driver.sh, captures in the run's out/" "$out" "ran info $C poll out=$T/fr/out"
out=$(cd "$T/fr" && SSDRV_REPO=$R sh -c ". '$D/fetch-run.sh'; ss_fetch_run info $A" 2>&1)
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
