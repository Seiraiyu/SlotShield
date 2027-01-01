#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# run-driver.sh: the ss 6 driver's bench script (design 1765, "Host access on bc2" and "Testing
# approach"; plan 6.C). A Subaya bench run on bc2 starts it through fetch-run.sh, in a fresh
# checkout of the commit under test:
#   run-driver.sh <mode> <commit> [poll] [debug] [seed=N] [stack=<sha256>] [deb=<version>:<sha256>]
# The module is built, signed and loaded only by the root helper's drv-load, from <commit> (design
# 1765, "Module signing"); libslotshield and slotshield-tool are built here, as the bench user.
# Modes:
#   build     build slotshield.ko against bc2's running kernel, and sw/lib, as the bench user; nothing
#             is loaded. bc2 has the kernel's Module.symvers, so modpost must be silent
#   info      load and bind: the link must be 5GT/s x4, /dev/slotshield0 group slotshield mode 0660,
#             and slotshield-tool info must show the loopback image, register map v3 and the driver
#             mode. Every mode below starts with these checks, the engine modes with the engine image
#   einfo     (engine image; plan 6.D) info on the engine image
#   loop      info, then 10 GiB of random loopback packets (slotshield-tool loop 10240)
#   procs     info, then 8 processes of 1.25 GiB each (procs 8 loop 1280)
#   recover   (debug) info, then slotshield-tool recover, then loop 1024
#   reload    info; remove the device under a running loop; rescan and bind again; 10 unload, load,
#             bind and info cycles; then loop 1024
#   modes     rate 200000 and latency 10000 in interrupt mode, with the MSI count, then in poll mode
#   cost      (release build) info, then what a job costs in CPU time, with the driver's threads and the
#             caller apart (ss 7.C): rate 200000 and latency 10000 in one process, then the same in 4
#             processes (50000 and 10000 jobs each)
#   times     (debug) info, then slotshield-tool times 200000: where the driver's time goes (ss 7.C), and
#             times-low 100000: did the watchdog find jobs that no interrupt announced (wd_missed)? On
#             a v4 image also with the interrupt hold-off at 0, 10 and 50 us; the first run has 20. At each,
#             4 processes with one job each (latency 10000) as well: a hold-off that saves the driver time
#             makes callers sleep longer, and a longer sleep costs them more CPU time (hw run 611)
#   idle      (debug) info, then 20 jobs, each after two quiet seconds (slotshield-tool idle 20): SUBMIT
#             must wake the driver's resting thread (ss 7.C). Run it with poll too
#   handback  info and loop 256; unload; run-loopback.sh sweep 1 (VFIO); info and loop 256 again
#   kat       (engine) info, then every NIST ML-KEM-768 case and both check sets. The jobs must come
#             back by interrupt (irq_check below), or in poll mode with none
#   chains    (engine) info, then 100,000 random chains against the golden model in 8 processes. With debug, on a
#             cluster image: every engine must have done some of it (plan 7.E)
#   statuses  (engine) info, then every engine status from bad raw jobs, and good jobs after them
#   emodes    (engine) rate 20000 (encaps) and latency 2000 in interrupt mode, with the MSI count,
#             then in poll mode
#   eload     (engine, release build; plan 7.E) jobs as fast as they go, every answer and cycle count compared:
#             the equal mix in 4 processes for about a minute, in 1, and through the library's calls; then each
#             operation alone. min=N: fail if the first of these is under N jobs/s.
#             engines=N (escale too): fail if the image has another number of engines
#   elat      (engine, release build; plan 7.E) 20,000 single calls of each operation, one at a time, with the
#             histogram, and every time in alone-<op>.txt; idle-0.txt and
#             idle-1.txt are the host's idle states before and after. The median must be under 150 us
#   escale    (engine, debug; plan 7.E) the mix with 1 engine on, then 2, up to all; decaps alone likewise
#   estrike   (engine, debug; plan 7.E) single engines reset under full traffic: 10,000 with raw jobs, 10,000
#             with library calls, 4,000 so far apart that each failed job has one reset to blame, and 8,000 on an
#             engine that gets no jobs; then every KAT. The card itself must
#             never be reset
#   ehold     (engine, debug; plan 7.E) the interrupt hold-off at 0, 10, 20 and 50 us: at each, the mix in 1 process
#             and in 4, 5,000 decaps one at a time, and times and times-low for wd_missed. All of it once
#   ct-a      (engine, interrupts, release build; design 1827) the timing harness's own checks: 16
#             rounds of structured secrets, then the comparisons aa, known and inject
#   ct-b      (the same) the comparisons dec and enc
#   ct-c      (the same) the comparison next
#   ct-dec, ct-enc  one half of ct-b, so that a repeat measures nothing that already has its verdict
#             seed=N (ct modes only, default 1) picks the coin flips and secrets: repeat a detection
#             with another one. result=pass says the run worked; what a comparison found is in its
#             <cmp>_verdict=. Beside it: <cmp>_load=<before>:<after>, and <cmp>_cpu_wait=<a>ms/<b>s, the
#             time in which some task on bc2 waited for a CPU, of the comparison's seconds. Every exit prints SSDRV_CAPTURE name=<n> bytes=<b> sha256=<h> for each file
#             a judgement needs: Subaya only warns when an upload fails, so compare them with what
#             suya hw fetch returns
#   tls-<step> (engine; plan 8.C) sw/provider/tools/kit-tls.sh <step> with the archive that the run was given
#             as its input "stack" (suya hw run --input host:<run>:stack). stack= is the sha256 of the
#             archive's SHA256SUMS, which ci/host/tls-stack.sh prints. slotshield-tool comes from the archive,
#             so nothing is built here but the module. tls-probe doesn't load the driver. tls-resets and
#             tls-limit need debug, tls-happens and tls-vpnpens too. tls-ubuntu needs deb=, the package it fetches
# poll loads the driver with irq=0; debug builds it with SS_DEBUG=y. Every mode unloads the module
# when it ends (an exit trap, and one for SIGTERM, which is the guard's time limit, SIGINT and SIGHUP),
# but for two cases that leave it loaded: SIGKILL, and a tool stuck in the driver (state D). It fails on any
# DMAR fault, kernel oops, BUG, WARN or signature refusal in its part of the kernel log. Every mode
# but build and tls-probe must also find the driver's probe line there ("slotshield0: SSPC v3"), so a kernel log
# the bench user can't read fails the run rather than passing it with nothing seen (PR #74's review).
# id_reset and id_reset_fail count probe's one reset of a card whose BAR0 ID read all ones (Task 20):
# done, and refused or failed; they are reported, not judged.
# While loaded, lspci must show BusMaster+ and RlxdOrd-; after every unload, BusMaster- (busmaster=off;
# none when nothing was loaded).
# Before every load the card's IOMMU group must translate (iommu=DMA or DMA-FQ): it is the backstop
# for a write the card still holds from an earlier load (plan 6.D Task 20).
# When the driver says the card was lost (card_lost counts the lines) the run fails, and doesn't load,
# bind or start VFIO again: reprogram the card first.
# The last line is SSDRV_RESULT mode=<m> result=pass|fail <fields> [detail=<why>]; exit 0 only on pass.
# Captures in $SSDRV_OUT (default out/): build.txt, lib.txt, load.txt, lspci.txt, lspci-unloaded.txt, tool-<name>.txt,
# interrupts.txt, reload.txt, vfio-sweep.txt, kernel.txt. Its test (run-driver_test.sh) replaces the
# commands through the SSDRV_* variables; on the bench they are all unset.
set -u
MODE=${1:-}
SHA=${2:-}
if [ $# -ge 2 ]; then shift 2; else set --; fi
OPTS="$*"
OUT=${SSDRV_OUT:-out}
SUDO=${SSDRV_SUDO-sudo -n}
H=${SSDRV_HELPER:-/usr/local/sbin/ss-pcie-helper}
JOURNAL=${SSDRV_JOURNAL:-journalctl -k --no-pager -o short-iso}
MAKEKO=${SSDRV_MAKEKO:-make -C sw/driver}
KO=${SSDRV_KO:-sw/driver/slotshield.ko}
BUILDLIB=${SSDRV_BUILDLIB:-sh sw/lib/build.sh}
TOOL=${SSDRV_TOOL:-sw/lib/out/slotshield-tool}
KITTLS=${SSDRV_KITTLS:-sh sw/provider/tools/kit-tls.sh}
LOOPBACK=${SSDRV_LOOPBACK:-sh sw/bench/run-loopback.sh}
DEVNODE=${SSDRV_DEV:-/dev/slotshield0}
NODEPERM=${SSDRV_NODEPERM:-660 slotshield}
IRQS=${SSDRV_INTERRUPTS:-/proc/interrupts}
IMG=1 # the image info expects: 1 loopback, 2 engine (SS_IMAGE_*)
SETTLE=${SSDRV_SETTLE:-2}
JWAIT=${SSDRV_JWAIT:-1} # seconds for the journal to catch up with the kernel
SYS=${SSDRV_SYS:-/sys}
PROC=${SSDRV_PROC:-/proc}
WARN='WARNING: (CPU|at |[^ ]+:[0-9]+ at )' # before 7.0, and 7.0's two forms (__warn, kernel/panic.c)
LOST='slotshield .*: the card (did not come back|stopped answering|still shows a read pending|did not start|did not answer)'
# a kernel in trouble: our own bad lines, and the bench guard's (KIT_BAD in sw/bench/kit-run.sh)
OOPS="BUG:|Oops|$WARN|Call Trace|general protection|soft lockup|hard LOCKUP|blocked for more than|rcu.*(stall|self-detected)"
OOPS="$OOPS|Hardware Error|severity=Uncorrect|DPC:|Link Down|DMAR: \\[(DMA (Read|Write)|INTR-REMAP)"
T0=$(date '+%Y-%m-%d %H:%M:%S')
FIELDS=
LOADED=
BG=
BAD=0
DMAR=0
PROBE=0
BUSMASTER=none
IOMMU=
LOADS=0
BOUND=     # set by a bind (a load, reload's rescan) until the kernel log has shown its probe line
OFF=       # the card was not on the bus after an unload
PROBE_AT=0 # PROBE before that bind
mkdir -p "$OUT"

add() { FIELDS="$FIELDS $*"; }

on_bus() { # is our card in sysfs?
  for d in "$SYS"/bus/pci/devices/*; do
    [ -r "$d/vendor" ] || continue
    if [ "$(cat "$d/vendor")" = 0x11aa ] && [ "$(cat "$d/device")" = 0x1556 ]; then return 0; fi
  done
  return 1
}
restore() { # a step that took the card off the bus ended before it was back. The driver is gone, so a
            # rescan makes nobody touch the card; still, one that the kernel log calls lost stays off, and
            # so does any card once the kernel has a bad line
  if on_bus; then return; fi
  sleep "$JWAIT"
  kernel
  if [ "$CARDLOST" -eq 0 ] && [ "$PROBE" -gt 0 ] && ! $JOURNAL --since "$T0" 2>&1 | grep -qE "$OOPS"; then
    r=0
    $SUDO "$H" rescan >> "$OUT/load.txt" 2>&1 || r=$?
    add "rescan=$r"
  fi
  if ! on_bus; then OFF=1; add card=off_the_bus; fi
}

unload() { # stop our background tool, then the module: on every way out
  if [ -n "$BG" ]; then
    kill "$BG" 2> /dev/null
    wait "$BG" 2> /dev/null
    BG=
  fi
  if [ -n "$LOADED" ]; then
    if $SUDO "$H" drv-unload >> "$OUT/load.txt" 2>&1; then restore; else add unload=fail; fi
    LOADED=
    if [ -n "$OFF" ]; then return; fi
    # the card may not master the bus once its driver is gone (plan 6.D Task 20)
    $SUDO "$H" lnk > "$OUT/lspci-unloaded.txt" 2>&1 || true
    if ! grep -q 'Control:.*BusMaster-' "$OUT/lspci-unloaded.txt"; then BUSMASTER=on
    elif [ "$BUSMASTER" = none ]; then BUSMASTER=off; fi
  fi
}
trap unload EXIT
# dash runs no exit trap on a signal: without these the driver would stay loaded. SIGTERM is the
# guard's time limit (sw/bench/kit-run.sh). dash runs the trap once the foreground command returns, and
# timeout signals the whole process group, so the tool returns too. One stuck in the driver (state D)
# doesn't, and nothing can trap SIGKILL: then the driver stays loaded. Stop and report.
stopped() { # stopped <detail>: the module can be there before LOADED says so
  if [ -e "$SYS/module/slotshield" ]; then LOADED=1; fi
  fin fail "$1"
}
trap 'stopped timeout' TERM
trap 'stopped interrupted' INT HUP

kernel() { # the run window's kernel lines that matter, and the count of bad ones
  $JOURNAL --since "$T0" 2>&1 |
    grep -E "slotshield|DMAR|AER|BUG:|Oops|$WARN|Call Trace|general protection|Key was rejected|module verification" \
    > "$OUT/kernel.txt" || true
  BAD=$(grep -cE "BUG:|Oops|$WARN|Call Trace|general protection|Key was rejected|module verification" "$OUT/kernel.txt" || true)
  DMAR=$(grep -cE 'DMAR: \[(DMA (Read|Write)|INTR-REMAP)' "$OUT/kernel.txt" || true)
  PROBE=$(grep -cE 'slotshield[0-9]+: SSPC v[34],' "$OUT/kernel.txt" || true)
  # probe's one reset when BAR0's ID read all ones (plan 6.C Task 20): done (rc 0), and refused or failed
  IDRESET=$(grep -c 'function reset: 0;' "$OUT/kernel.txt" || true)
  IDRESET_FAIL=$(grep -cE 'function reset: -[0-9]+;' "$OUT/kernel.txt" || true)
  # the driver's own soft resets (rate-limited lines: SS_IOC_INFO has the count)
  CARDRESET=$(grep -c 'card soft-reset:' "$OUT/kernel.txt" || true)
  CARDLOST=$(grep -cE "$LOST" "$OUT/kernel.txt" || true)
}

card_ok() { # before the card is used again: the kernel log must not say it was lost
  sleep "$JWAIT"
  kernel
  if [ "$CARDLOST" -gt 0 ]; then fin fail card_lost; fi
  if ! probed; then fin fail no_probe_line; fi
  BOUND=
  PROBE_AT=$PROBE
}

unloaded_mode() { # the modes that never load the driver
  case $MODE in build | tls-probe) return 0 ;; esac
  return 1
}

probed() { # the last bind added its probe line. A log that can't be read shows no lost card either.
           # Growth, not a count: a healthy load adds two (insmod, then drv-bind), or one after VFIO
  [ -z "$BOUND" ] || [ "$PROBE" -gt "$PROBE_AT" ]
}

iommu() { # the card's IOMMU group must translate. type is the group's default domain, so it says
          # the same when vfio-pci has the card
  t=
  n=0
  for d in "$SYS"/bus/pci/devices/*; do
    [ -r "$d/vendor" ] || continue
    if [ "$(cat "$d/vendor")" = 0x11aa ] && [ "$(cat "$d/device")" = 0x1556 ] &&
       [ "$(cat "$d/class")" = 0x108000 ]; then
      n=$((n + 1))
      t=$(cat "$d/iommu_group/type" 2> /dev/null || true)
    fi
  done
  if [ "$n" -ne 1 ]; then t=; fi
  if [ "${t:-none}" != "$IOMMU" ]; then
    IOMMU=${t:-none}
    add "iommu=$(echo "$IOMMU" | tr ' ' :)"
  fi
  case $IOMMU in DMA | DMA-FQ) ;; *) fin fail iommu ;; esac
}

fin() { # fin pass|fail [detail]: unload, read the kernel log, then the verdict
  trap '' TERM INT HUP # the verdict is on its way: 30 s until the guard's SIGKILL
  v=$1
  why=${2:-}
  unload
  if [ "$LOADS" -gt 0 ]; then sleep "$JWAIT"; fi
  kernel
  add "kernel_bad=$BAD dmar=$DMAR probe=$PROBE id_reset=$IDRESET id_reset_fail=$IDRESET_FAIL card_reset_lines=$CARDRESET card_lost=$CARDLOST busmaster=$BUSMASTER"
  if [ "$v" = pass ] && [ "$CARDLOST" -gt 0 ]; then v=fail why=card_lost; fi
  if [ "$v" = pass ] && [ "$BAD" -gt 0 ]; then v=fail why=kernel_log; fi
  if [ "$v" = pass ] && [ "$DMAR" -gt 0 ]; then v=fail why=dmar; fi
  if [ "$v" = pass ] && ! unloaded_mode && { [ "$PROBE" -eq 0 ] || ! probed; }; then v=fail why=no_probe_line; fi
  if [ "$v" = pass ] && ! unloaded_mode && [ "$BUSMASTER" != off ]; then v=fail why=busmaster; fi
  # a soft reset nobody asked for fails the run; ereset and the like must have logged their own
  case $MODE in
    recover | reload | tls-gone) ;;
    ereset | tls-resets | tls-limit | tls-happens | tls-vpnpens) if [ "$v" = pass ] && [ "$CARDRESET" -eq 0 ]; then v=fail why=no_reset_line; fi ;;
    *) if [ "$v" = pass ] && [ "$CARDRESET" -gt 0 ]; then v=fail why=card_reset; fi ;;
  esac
  case $MODE in ct-* | tls-* | elat) captures ;; esac
  echo "SSDRV_RESULT mode=$MODE result=$v$FIELDS${why:+ detail=$why}"
  if [ "$v" = pass ]; then exit 0; fi
  exit 1
}

lib() { # libslotshield and slotshield-tool, as the bench user
  if ! $BUILDLIB > "$OUT/lib.txt" 2>&1; then
    cat "$OUT/lib.txt"
    fin fail lib_build
  fi
}

build() { # the module against the running kernel, as the bench user: it compiles, modpost is silent
  {
    echo "kernel: $(uname -r)"
    echo "cc: $(cc --version 2>&1 | head -n 1)"
  } > "$OUT/build.txt"
  if ! $MAKEKO >> "$OUT/build.txt" 2>&1; then
    cat "$OUT/build.txt"
    fin fail module_build
  fi
  cat "$OUT/build.txt"
  if grep -Eq ' (warning|error):|WARNING: modpost' "$OUT/build.txt"; then fin fail module_warnings; fi
  add "kernel=$(uname -r) ko_bytes=$(wc -c < "$KO" | tr -d ' ')"
  lib
}

tool() { # tool <name> <args>: slotshield-tool on the card, output in tool-<name>.txt
  n=$1
  shift
  rc=0
  "$TOOL" --dev "$DEVNODE" "$@" > "$OUT/tool-$n.txt" 2>&1 || rc=$?
  cat "$OUT/tool-$n.txt"
  add "$n=$rc"
  return "$rc"
}

node() { # wait for the device node: group slotshield, mode 0660
  i=0
  until [ -c "$DEVNODE" ]; do
    i=$((i + 1))
    if [ "$i" -ge 40 ]; then fin fail no_device_node; fi
    sleep 0.25
  done
  p=$(stat -c '%a %G' "$DEVNODE")
  if [ "$p" != "$NODEPERM" ]; then
    add "node=$(echo "$p" | tr ' ' :)"
    fin fail device_node
  fi
}

load() { # drv-load from $SHA with $OPTS, then drv-bind
  $SUDO "$H" drv-unload >> "$OUT/load.txt" 2>&1 || true
  card_ok
  iommu
  BOUND=1
  # shellcheck disable=SC2086
  if ! $SUDO "$H" drv-load "$SHA" $OPTS >> "$OUT/load.txt" 2>&1; then
    cat "$OUT/load.txt"
    fin fail drv_load
  fi
  LOADED=1
  LOADS=$((LOADS + 1))
  if ! $SUDO "$H" drv-bind >> "$OUT/load.txt" 2>&1; then
    cat "$OUT/load.txt"
    fin fail drv_bind
  fi
  node
}

info() { # load, then the link and the driver's view of the card
  load
  $SUDO "$H" lnk > "$OUT/lspci.txt" 2>&1 || fin fail lnk
  speed=$(sed -n 's/.*LnkSta:[^,]*Speed \([0-9.]*GT\/s\).*/\1/p' "$OUT/lspci.txt" | head -n 1)
  width=$(sed -n 's/.*LnkSta:.*Width \(x[0-9]*\).*/\1/p' "$OUT/lspci.txt" | head -n 1)
  add "speed=${speed:-none} width=${width:-none}"
  if [ "$speed" != 5GT/s ] || [ "$width" != x4 ]; then fin fail link; fi
  # both must hold while the driver runs, or the check after the unload would say nothing
  grep -q 'Control:.*BusMaster+' "$OUT/lspci.txt" || fin fail busmaster_off_while_loaded
  grep -q 'RlxdOrd-' "$OUT/lspci.txt" || fin fail relaxed_ordering
  tool info info || fin fail info
  want=2
  case " $OPTS " in *" poll "*) want=1 ;; esac
  case $(grep '^SSLIB_RESULT' "$OUT/tool-info.txt") in
    *" image=$IMG regs=3 "*" drvmode=$want errors=0" | *" image=$IMG regs=4 "*" drvmode=$want errors=0") ;;
    *) fin fail info_fields ;;
  esac
}

count() { # count <completed|irqs> <file>: a counter of the driver's, from slotshield-tool info
  sed -n "s/^submitted.* $1 \([0-9]*\).*/\1/p" "$OUT/$2"
}

engines_word() { # takes engines=N out of $OPTS (the helper's drv-load doesn't know it) and puts N into $ENGINES
  ENGINES= o=
  for w in $OPTS; do
    case $w in
      engines=[1-8]) ENGINES=${w#engines=} ;;
      engines=*) fin fail engines_option ;;
      *) o="$o $w" ;;
    esac
  done
  OPTS=$o
}

engines_are() { # with engines=N, on a debug build: the image has N engines, or its figures would go under a wrong name
  if [ -z "$ENGINES" ]; then return; fi
  tool engine-count engines || fin fail engines
  add "image_engines=$(figure tool-engine-count.txt count)"
  if [ "$(figure tool-engine-count.txt count)" != "$ENGINES" ]; then fin fail engine_count; fi
}

said() { # said <name> <times> <what a result line must hold>: a run that did less than it should have isn't a pass
  if [ "$(grep -cE "^SSLIB_RESULT $3( .*)? errors=0\$" "$OUT/tool-$1.txt")" != "$2" ]; then fin fail "$1_count"; fi
}

kats() { # kats <detail>: every NIST case, all 167
  tool kat kat || fin fail "$1"
  said kat 1 'mode=kat cases=167'
}

irq_check() { # irq_check <name>: did the jobs since info come back by interrupt?
  # The driver's thread also reaps every 10 ms, so with a dead interrupt every answer is right, only
  # late. At most one interrupt a job; fewer when completions share one, but at least one for two
  # jobs. Counted from info on: a load can start with one the bridge still held (hw run 543's record)
  tool info-after info || fin fail info_after
  j=$(($(count completed tool-info-after.txt) - $(count completed tool-info.txt)))
  m=$(($(count irqs tool-info-after.txt) - $(count irqs tool-info.txt)))
  add "$1_jobs=$j $1_irqs=$m"
  case " $OPTS " in
    *" poll "*) lo=0 hi=0 ;;
    *) lo=$(((j + 1) / 2)) hi=$j ;;
  esac
  if [ "$j" -le 0 ] || [ "$m" -lt "$lo" ] || [ "$m" -gt "$hi" ]; then fin fail interrupts; fi
}

irqs() { # the MSI count of slotshield's vector, summed over the CPUs
  awk '/slotshield/ { for (i = 2; i <= NF; i++) if ($i ~ /^[0-9]+$/) s += $i; else break }
       END { print s + 0 }' "$IRQS"
}

reload() {
  info
  timeout 120 "$TOOL" --dev "$DEVNODE" loop 100000 > "$OUT/tool-busy.txt" 2>&1 &
  BG=$!
  sleep "$SETTLE"
  if ! $SUDO "$H" remove > "$OUT/reload.txt" 2>&1; then
    cat "$OUT/reload.txt"
    fin fail remove
  fi
  brc=0
  wait "$BG" || brc=$?
  BG=
  cat "$OUT/tool-busy.txt"
  add "busy=$brc"
  if [ "$brc" -eq 0 ]; then fin fail busy_loop_finished; fi
  if [ "$brc" -eq 124 ]; then fin fail busy_loop_hung; fi
  card_ok
  BOUND=1 # the rescan binds the driver again
  $SUDO "$H" rescan >> "$OUT/reload.txt" 2>&1 || fin fail rescan
  i=0
  until $SUDO "$H" lnk > /dev/null 2>&1; do
    i=$((i + 1))
    if [ "$i" -ge 20 ]; then fin fail no_device_after_rescan; fi
    sleep 0.5
  done
  if ! $SUDO "$H" drv-bind >> "$OUT/load.txt" 2>&1; then
    cat "$OUT/load.txt"
    fin fail rebind
  fi
  node
  tool rebound info || fin fail info_after_rescan
  c=0
  while [ "$c" -lt 10 ]; do
    unload
    load
    "$TOOL" --dev "$DEVNODE" info >> "$OUT/tool-cycles.txt" 2>&1 || fin fail "cycle_$c"
    c=$((c + 1))
  done
  add "cycles=$c"
  tool loop loop 1024 || fin fail loop_after_reload
}

modes() { # modes <rate jobs> <latency jobs>
  OPTS=
  info
  a=$(irqs)
  tool rate-irq rate "$1" || fin fail rate_irq
  b=$(irqs)
  grep -E 'CPU|slotshield' "$IRQS" > "$OUT/interrupts.txt" || true
  add "msi_during_rate=$((b - a))"
  tool latency-irq latency "$2" || fin fail latency_irq
  unload
  OPTS=poll
  info
  tool rate-poll rate "$1" || fin fail rate_poll
  tool latency-poll latency "$2" || fin fail latency_poll
}

handback() {
  info
  tool before loop 256 || fin fail loop_before
  unload
  card_ok
  if ! $LOOPBACK sweep 1 > "$OUT/vfio-sweep.txt" 2>&1; then
    cat "$OUT/vfio-sweep.txt"
    fin fail vfio_sweep
  fi
  grep '^SSBENCH_RESULT' "$OUT/vfio-sweep.txt"
  add vfio=0
  info
  tool after loop 256 || fin fail loop_after
}

ct_fail() { # neither a possible leak in the engine nor a setup fault may read as a comparison's outcome
  if grep -q '^SSLIB_FINDING' "$OUT/tool-ct-$1.txt"; then fin fail "possible_timing_leak_ct_$1"; fi
  if grep -q '^CHECK FAILED [a-z ]*: setup fault:' "$OUT/tool-ct-$1.txt"; then fin fail "setup_fault_ct_$1"; fi
  fin fail "ct_$1"
}

captures() { # one line per file a judgement needs. fin calls it, so a run that fails or detects
                # something prints them too: those samples matter most
  for f in "$OUT"/ct-* "$OUT"/tool-ct-* "$OUT"/tls-* "$OUT"/alone-*; do
    [ -f "$f" ] || continue
    echo "SSDRV_CAPTURE name=${f##*/} bytes=$(wc -c < "$f" | tr -d ' ') sha256=$(sha256sum < "$f" | cut -d' ' -f1)"
  done
}

load1() { # the host's load average over the last minute, or none
  x=$(cut -d' ' -f1 "$PROC/loadavg" 2> /dev/null)
  echo "${x:-none}"
}
cpu_wait() { # microseconds since boot in which some task waited for a CPU (the kernel's PSI), or none
  x=$(sed -n 's/^some .*total=\([0-9][0-9]*\)$/\1/p' "$PROC/pressure/cpu" 2> /dev/null)
  echo "${x:-none}"
}

ct() { # ct <comparison>...: ss CT's timing runs. Jobs must come back by interrupt: a dead one would be
       # found only by the 10 ms backstop, and that is what would be timed
  seed=1
  for w in $OPTS; do
    case $w in
      poll | debug) fin fail ct_needs_release_irq ;;
      seed=*) seed=${w#seed=} ;;
      *) fin fail ct_option ;;
    esac
  done
  case $seed in # 0?*: the tool would read a leading 0 as octal. 18 digits always fit its 64 bits
    '' | *[!0-9]* | 0?* | ???????????????????*) fin fail ct_seed ;;
  esac
  add "seed=$seed"
  OPTS= # the helper's drv-load knows no seed
  IMG=2
  lib
  info
  for w in "$@"; do
    if [ "$w" = sweep ]; then
      tool ct-sweep --seed "$seed" ct-sweep 16 || ct_fail sweep
      continue
    fi
    ok=1
    l0=$(load1) c0=$(cpu_wait) s0=$(date +%s)
    tool "ct-$w" --seed "$seed" --out "$OUT" ct "$w" || ok=0
    # inconclusive isn't an error, so it must show here: result=pass alone doesn't say a comparison passed
    x=$(sed -n 's/^SSLIB_RESULT mode=ct .* verdict=\([a-z-]*\) .*/\1/p' "$OUT/tool-ct-$w.txt" | tail -n 1)
    add "${w}_verdict=${x:-none}"
    # bc2 is shared: how busy it was goes beside the result. It never changes the verdict (docs/hw/ct-rules.md)
    c1=$(cpu_wait)
    if [ "$c0" = none ] || [ "$c1" = none ]; then c=none; else c=$(((c1 - c0) / 1000))ms/$(($(date +%s) - s0))s; fi
    add "${w}_load=$l0:$(load1) ${w}_cpu_wait=$c"
    if [ "$ok" = 0 ]; then ct_fail "$w"; fi
  done
  irq_check ct
}

figure() { # figure <file> <name>: a figure of a tool's result line
  sed -n "s/^SSLIB_RESULT .* $2=\([0-9][0-9]*\).*/\1/p" "$OUT/$1" | tail -n 1
}

eload() { # eload: OPTS may hold min=<jobs per second> and engines=<N>
  engines_word
  min=0 opts=
  for w in $OPTS; do
    case $w in
      min=*[!0-9]* | min=) fin fail eload_min ;;
      min=*) min=${w#min=} ;;
      debug) fin fail eload_needs_release ;;
      *) opts="$opts $w" ;;
    esac
  done
  IMG=2
  lib
  if [ -n "$ENGINES" ]; then # only a debug build can ask the card, and the figures are the release build's
    OPTS="$opts debug"
    info
    engines_are
    unload
  fi
  OPTS=$opts # the helper's drv-load knows no min
  info
  tool stream-4 --procs 4 stream 1500000 || fin fail stream_4
  r=$(figure tool-stream-4.txt jobs_per_s)
  add "mix_jobs_per_s=${r:-none} min=$min"
  tool stream-1 --procs 1 stream 500000 || fin fail stream_1
  tool calls-4 --procs 4 calls 250000 || fin fail calls_4
  for w in keygen encaps decaps; do
    tool "stream-$w" --procs 4 stream 250000 "$w" || fin fail "stream_$w"
  done
  tool info-after info || fin fail info_after
  add "eload_jobs=$(($(count completed tool-info-after.txt) - $(count completed tool-info.txt))) eload_irqs=$(($(count irqs tool-info-after.txt) - $(count irqs tool-info.txt)))"
  if [ "${r:-0}" -lt "$min" ]; then fin fail below_min; fi
}

idle_states() { # idle_states <name>: each CPU's idle states, how often it took them and for how long
  grep -s . "$SYS"/devices/system/cpu/cpu[0-9]*/cpuidle/state*/name "$SYS"/devices/system/cpu/cpu[0-9]*/cpuidle/state*/latency \
    "$SYS"/devices/system/cpu/cpu[0-9]*/cpuidle/state*/usage "$SYS"/devices/system/cpu/cpu[0-9]*/cpuidle/state*/time \
    "$SYS"/devices/system/cpu/cpu0/cpufreq/scaling_governor "$SYS"/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq \
    > "$OUT/idle-$1.txt" || true
}

median_ok() { # every ALONE line of a run: the claim is a median under 150 us
  if ! awk '/^ALONE / { n++; for (i = 2; i <= NF; i++) if ($i ~ /^p50_us=/) { sub(/.*=/, "", $i); if ($i + 0 >= 150) bad = 1 } }
            END { exit !(n == 3 && !bad) }' "$OUT/$1"; then fin fail median; fi
}

elat() {
  case " $OPTS " in *" debug "*) fin fail elat_needs_release ;; esac
  IMG=2
  lib
  info
  idle_states 0
  tool alone --out "$OUT" alone 20000 || fin fail alone
  idle_states 1
  irq_check alone
  median_ok tool-alone.txt
}

engines_worked() { # with debug: every engine of the cluster computed something since the driver loaded, and none is off
  case " $OPTS " in *" debug "*) ;; *) return ;; esac
  tool engines engines || fin fail engines
  if ! awk '/^engine [0-7]: / { n++; if (/ jobs=0$/ || !/: on/ || / OFF /) bad = 1 } END { exit !(n > 0 && !bad) }' "$OUT/tool-engines.txt"; then
    fin fail an_engine_did_nothing
  fi
}

needs_debug() { case " $OPTS " in *" debug "*) ;; *) fin fail "${MODE}_needs_debug" ;; esac; }

escale() {
  needs_debug
  engines_word
  IMG=2
  lib
  info
  engines_are
  tool engines engines || fin fail engines
  tool scale scale 5000 || fin fail scale
  tool scale-decaps scale 3000 decaps || fin fail scale_decaps
  tool engines-after engines || fin fail engines_after
}

estrike() {
  needs_debug
  IMG=2
  lib
  info
  tool strike engine-resets 10000 || fin fail engine_resets
  tool strike-lib engine-resets-lib 10000 || fin fail engine_resets_lib
  tool strike-apart engine-resets-apart 4000 || fin fail engine_resets_apart
  tool strike-idle engine-resets-idle 8000 || fin fail engine_resets_idle
  engines_worked
  kats kat_after_resets
}

ehold() {
  needs_debug
  IMG=2
  lib
  info
  for us in 0 10 20 50; do
    tool "hold-$us" holdoff "$us" || fin fail "hold_$us"
    tool "one-$us" --procs 1 stream 300000 || fin fail "one_$us"
    tool "four-$us" --procs 4 stream 150000 || fin fail "four_$us"
    tool "decaps-$us" alone 5000 decaps || fin fail "decaps_$us"
    tool "times-$us" times 100000 || fin fail "times_$us"
    tool "times-low-$us" times-low 20000 || fin fail "times_low_$us"
  done
  if grep -h '^SSLIB_RESULT mode=times' "$OUT"/tool-times-*.txt | grep -vq ' wd_missed=0 '; then fin fail wd_missed; fi
}

stack() { # the archive, as Subaya staged it (packed or not), into ./stack, and every file by its checksum
  i=${SUBAYA_INPUTS:-_inputs}/stack
  mkdir -p stack
  a=$(find "$i" -name '*.tar.gz' 2> /dev/null | head -n 1)
  if [ -n "$a" ]; then tar xzf "$a" -C stack || fin fail stack_unpack
  else
    a=$(find "$i" -name SHA256SUMS 2> /dev/null | head -n 1)
    if [ -z "$a" ]; then
      echo "no archive in $i; the run was given:"
      ls -lR "${i%/stack}" 2>&1 | head -n 40
      fin fail no_stack
    fi
    cp -R "${a%/*}/." stack && chmod +x stack/bin/* || fin fail stack_copy
  fi
  if [ "$(sha256sum < stack/SHA256SUMS | cut -d' ' -f1)" != "$1" ]; then fin fail stack_sums; fi
  (cd stack && sha256sum --quiet -c SHA256SUMS) || fin fail stack_files
  add "stack=$(echo "$1" | cut -c1-12)"
}

tls() { # tls <step>: ss 8.C's checks (kit-tls.sh) with the card, the driver and the archive in place
  st='' deb='' opts=''
  for w in $OPTS; do
    case $w in
      stack=*) st=${w#stack=} ;;
      deb=*) deb=${w#deb=} ;;
      debug | poll) opts="$opts $w" ;;
      *) fin fail tls_option ;;
    esac
  done
  OPTS=$opts # the helper's drv-load knows only these
  if [ -z "$st" ]; then fin fail tls_needs_stack; fi
  case $1 in
    resets | limit | happens | vpnpens) case $OPTS in *debug*) ;; *) fin fail "tls_$1_needs_debug" ;; esac ;;
    ubuntu) if [ -z "$deb" ]; then fin fail tls_ubuntu_needs_deb; fi ;;
  esac
  IMG=2
  stack "$st"
  TOOL=${SSDRV_TOOL:-$PWD/stack/bin/slotshield-tool}
  if [ "$1" != probe ]; then info; fi
  rc=0
  KIT_S=$PWD/stack KIT_TOOL="$TOOL --dev $DEVNODE" KIT_HELPER="$SUDO $H" KIT_DEV=$DEVNODE NGINX_DEB=$deb \
    KIT_KERNEL="$JOURNAL --since '$T0'" KIT_LOST=$LOST KIT_OOPS=$OOPS \
    $KITTLS "$1" > "$OUT/tls-$1.txt" 2>&1 || rc=$?
  cat "$OUT/tls-$1.txt"
  add "tls=$rc $(sed -n 's/^KITTLS_RESULT .*\(checks=.*\)/\1/p' "$OUT/tls-$1.txt")"
  if [ "$rc" -ne 0 ]; then fin fail "tls_$1"; fi
  if [ "$1" = probe ]; then return; fi
  # the log's last look (fin) still needs the probe line of the driver that is loaded now
  tool info-after info || fin fail info_after
}

case $SHA in
  *[!0-9a-f]* | '')
    echo "SSDRV_RESULT mode=$MODE result=fail detail=bad_commit"
    exit 1
    ;;
esac
if [ "${#SHA}" -ne 40 ]; then
  echo "SSDRV_RESULT mode=$MODE result=fail detail=bad_commit"
  exit 1
fi
case $MODE in
  build) build ;;
  info) lib; info ;;
  loop) lib; info; tool loop loop 10240 || fin fail loop ;;
  procs) lib; info; tool procs procs 8 loop 1280 || fin fail procs ;;
  recover)
    case " $OPTS " in *" debug "*) ;; *) fin fail recover_needs_debug ;; esac
    lib
    info
    tool recover recover || fin fail recover
    tool loop loop 1024 || fin fail loop_after_recover
    ;;
  reload) lib; reload ;;
  modes) lib; modes 200000 10000 ;;
  cost)
    case " $OPTS " in *" debug "*) fin fail cost_needs_release ;; esac
    lib
    info
    tool rate rate 200000 || fin fail rate
    tool latency latency 10000 || fin fail latency
    tool rate-4 procs 4 rate 50000 || fin fail rate_4
    tool latency-4 procs 4 latency 10000 || fin fail latency_4
    ;;
  times)
    case " $OPTS " in *" debug "*) ;; *) fin fail times_needs_debug ;; esac
    lib
    info
    tool times times 200000 || fin fail times
    tool times-low times-low 100000 || fin fail times_low
    if grep -q '^SSLIB_RESULT .* regs=4 ' "$OUT/tool-info.txt"; then
      tool latency-4 procs 4 latency 10000 || fin fail latency_4
      for us in 0 10 50; do
        tool "hold-$us" holdoff "$us" || fin fail "hold_$us"
        tool "times-$us" times 200000 || fin fail "times_$us"
        tool "times-low-$us" times-low 100000 || fin fail "times_low_$us"
        tool "latency-4-$us" procs 4 latency 10000 || fin fail "latency_4_$us"
      done
    fi
    ;;
  idle)
    case " $OPTS " in *" debug "*) ;; *) fin fail idle_needs_debug ;; esac
    lib
    info
    tool idle idle 20 || fin fail idle
    ;;
  handback) lib; handback ;;
  einfo) IMG=2; lib; info ;;
  kat) IMG=2; lib; info; kats kat; irq_check kat ;;
  chains) IMG=2; lib; info; tool chains procs 8 chains 12500 || fin fail chains; said chains 8 'mode=chains chains=12500'; engines_worked ;;
  statuses) IMG=2; lib; info; tool statuses statuses || fin fail statuses; said statuses 1 'mode=statuses checks=12' ;;
  emodes) IMG=2; lib; modes 20000 2000; tool cycles cycles 200 || fin fail cycles ;;
  eload) eload ;;
  elat) elat ;;
  escale) escale ;;
  estrike) estrike ;;
  ehold) ehold ;;
  ct-a) ct sweep aa known inject ;;
  ct-b) ct dec enc ;;
  ct-c) ct next ;;
  ct-dec) ct dec ;;
  ct-enc) ct enc ;;
  tls-probe | tls-nist | tls-hands | tls-ubuntu | tls-load | tls-cost | tls-sleep | tls-kills | tls-reloads | tls-resets | tls-gone | tls-limit | \
    tls-short | tls-haproxy | tls-tunnels | tls-happens | tls-vpnpens)
    tls "${MODE#tls-}" ;;
  ereset)
    case " $OPTS " in *" debug "*) ;; *) fin fail ereset_needs_debug ;; esac
    IMG=2
    lib
    info
    tool kill kill 100 || fin fail kill
    tool reset reset 10000 || fin fail reset
    kats kat_after_reset
    ;;
  *)
    echo "usage: run-driver.sh build|info|einfo|loop|procs|recover|reload|modes|cost|times|idle|handback|kat|chains|statuses|emodes|ereset|eload|elat|escale|estrike|ehold|ct-a|ct-b|ct-c|ct-dec|ct-enc|tls-<step> <commit> [poll] [debug] [seed=N] [min=N] [engines=N] [stack=...] [deb=...]"
    exit 2
    ;;
esac
fin pass
