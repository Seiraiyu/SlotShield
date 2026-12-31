# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# shellcheck shell=sh
# kit-run.sh: the guard around a run on the kit (plan 5.D). A bench run passes this file, through
# kit-text.sh (which drops the comments), as its script text followed by one line, because
# `suya hw run --script-source repo` runs files at the image's own commit (subaya-platform #1200):
#   kit_preflight                       read-only: is the card free, on the bus and at 5 GT/s x4?
#   kit_gate <sha256> [&& ...]          pre-script: the one .job Subaya is about to program must have this hash
#   kit_run <step> <seconds> <command>  run a bench script with a time limit, then read the kernel log
# bench-lib.sh already fails a run on a DMAR fault. This adds what it doesn't look for: uncorrectable PCIe
# errors, lockups, stalls, oopses, a run that never ends, a tool that can't be killed and a lost card.
# Each kit_run reads the kernel log only from its own start to its own end. While Subaya programs the kit,
# no kit_run is active: read the log for that time afterwards (docs/hw/runs/hw-505-528.md, run 529).
# "The card is gone" means gone from sysfs. A card that is still listed but answers only ones is for the
# bench tool to notice.
# Last line: KIT_PRE, KIT_GATE or KIT_RESULT with result=pass|fail. Its test is kit-run_test.sh.
set -u
KIT_SYS=${KIT_SYS:-/sys}
KIT_PROC=${KIT_PROC:-/proc}
KIT_ART=${KIT_ART:-../artifact}
KIT_JOURNAL=${KIT_JOURNAL:-journalctl -kb --no-pager -o short-precise}
KIT_BAD='soft lockup|hard LOCKUP|blocked for more than|rcu.*(stall|self-detected)|BUG:|Oops|general protection|Call Trace|Hardware Error|severity=Uncorrect|DPC:|Link Down|DMAR: \[(DMA (Read|Write)|INTR-REMAP)'

# the sysfs path of our one function, or nothing
kit_dev() {
  for d in "$KIT_SYS"/bus/pci/devices/*; do
    [ -r "$d/vendor" ] || continue
    if [ "$(cat "$d/vendor")" = 0x11aa ] && [ "$(cat "$d/device")" = 0x1556 ] &&
       [ "$(cat "$d/class")" = 0x108000 ]; then
      readlink -f "$d"
      return 0
    fi
  done
}

# uncorrectable PCIe errors counted so far by the card and the port above it, or none
kit_aer() {
  d=$(kit_dev)
  if [ -z "$d" ]; then echo none; return 0; fi
  cat "$d"/aer_dev_nonfatal "$d"/aer_dev_fatal "${d%/*}"/aer_dev_nonfatal "${d%/*}"/aer_dev_fatal 2> /dev/null |
    awk '/^TOTAL_ERR/ { s += $2 } END { print s + 0 }'
}

# is a bench tool running, or a server from our archive? Somebody else's may run
kit_tools() {
  grep -qxE 'ssmlkem-kat|ssdma-loop|ss-(tlsload(34)?|kem(cost|raw)|prov-test)|slotshield-tool|tlsgo' "$KIT_PROC"/[0-9]*/comm 2> /dev/null ||
    readlink "$KIT_PROC"/[0-9]*/exe 2> /dev/null | grep -qE 'stack/bin/(nginx|haproxy|openvpn)'
}

# this boot's whole kernel log into kit.tmp; fails unless it starts with the boot
kit_log() {
  # An error-free read isn't enough: a log we may not read, or one cut short, would look clean.
  $KIT_JOURNAL > kit.tmp 2> /dev/null && grep -q 'Linux version' kit.tmp
}

# kit_fin <tag and fields before the result> pass|fail <fields> [detail]
kit_fin() {
  echo "$1 result=$2 $3${4:+ detail=$4}"
  if [ "$2" = pass ]; then exit 0; fi
  exit 1
}

kit_preflight() {
  d=$(kit_dev)
  f="card=${d##*/} load=$(cut -d' ' -f1 "$KIT_PROC/loadavg" 2> /dev/null)"
  if [ -e "$KIT_SYS/module/slotshield" ]; then kit_fin KIT_PRE fail "$f" driver_loaded; fi
  if kit_tools; then kit_fin KIT_PRE fail "$f" tool_running; fi
  if [ -z "$d" ]; then kit_fin KIT_PRE fail "$f" no_card; fi
  s=$(cat "$d/current_link_speed")
  w=$(cat "$d/current_link_width")
  b=$(readlink "$d/driver" 2> /dev/null || true)
  b=${b##*/}
  f="$f speed=${s%% *} width=$w driver=${b:-none} aer_uncor=$(kit_aer)"
  $KIT_JOURNAL 2> /dev/null | grep -E 'AER: enabled|DPC: enabled' | tail -n 5
  if [ "$s" != "5.0 GT/s PCIe" ] || [ "$w" != 4 ]; then kit_fin KIT_PRE fail "$f" link; fi
  kit_fin KIT_PRE pass "$f"
}

# returns 0 only for exactly one .job with the wanted hash
kit_gate() {
  n=$(find "$KIT_ART" -type f -name '*.job' 2> /dev/null | wc -l | tr -d ' ')
  g=none
  if [ "$n" = 1 ]; then g=$(find "$KIT_ART" -type f -name '*.job' -exec sha256sum {} + | cut -d' ' -f1); fi
  if [ "$n" = 1 ] && [ "$g" = "$1" ]; then
    echo "KIT_GATE result=pass jobs=1 sha256=$g"
    return 0
  fi
  echo "KIT_GATE result=fail jobs=$n sha256=$g want=$1"
  return 1
}

kit_run() {
  step=$1
  lim=$2
  shift 2
  p="KIT_RESULT step=$step"
  mkdir -p out
  if [ -e "$KIT_SYS/module/slotshield" ]; then kit_fin "$p" fail rc=none driver_loaded; fi
  if kit_tools; then kit_fin "$p" fail rc=none tool_running; fi
  if ! kit_log; then kit_fin "$p" fail rc=none no_kernel_log; fi
  n=$(wc -l < kit.tmp)
  a0=$(kit_aer)
  s0=$(date +%s)
  rc=0
  timeout -k 30 "$lim" nice -n 10 "$@" || rc=$?
  secs=$(($(date +%s) - s0))
  a1=$(kit_aer)
  k=out/kit-$step-kernel.txt
  # The run's own lines are those after the n that were there before it
  if kit_log && [ "$(wc -l < kit.tmp)" -ge "$n" ]; then log=yes; else log=no; fi
  tail -n +$((n + 1)) kit.tmp | grep -E "$KIT_BAD|vfio|DMAR|AER|PCIe Bus Error|pcieport|slotshield" > "$k" || true
  rm -f kit.tmp
  bad=$(grep -cE "$KIT_BAD" "$k" || true)
  f="rc=$rc seconds=$secs kernel_bad=$bad aer_uncor=$a0:$a1"
  if [ "$bad" -gt 0 ]; then grep -E "$KIT_BAD" "$k" | head -n 20; fi
  if kit_tools; then kit_fin "$p" fail "$f" leftover; fi
  if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then kit_fin "$p" fail "$f" timeout; fi
  if [ "$log" = no ]; then kit_fin "$p" fail "$f" no_kernel_log; fi
  if [ "$bad" -gt 0 ]; then kit_fin "$p" fail "$f" kernel; fi
  if [ "$a1" = none ] && [ "$step" != remove ]; then kit_fin "$p" fail "$f" card_gone; fi
  # A card that wasn't there before (just programmed) has no earlier count to compare with
  if [ "$a0" != none ] && [ "$a1" != none ] && [ "$a1" -gt "$a0" ]; then kit_fin "$p" fail "$f" aer; fi
  if [ "$rc" -ne 0 ]; then kit_fin "$p" fail "$f" command; fi
  kit_fin "$p" pass "$f"
}
