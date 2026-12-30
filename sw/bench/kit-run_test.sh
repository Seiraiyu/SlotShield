#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# kit-run_test.sh: kit-run.sh against a fake sysfs, /proc, kernel log and artifact directory (plan 5.D).
# Every check the guard makes has a case that must fail. Run by ci/host/bench-build.sh; exits 1 on any FAIL.
set -u
D=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/kit-test.XXXXXX") || exit 1
fails=0

fresh() { # a healthy card behind its root port, a clean kernel log, one .job
  rm -rf "$T/sys" "$T/proc" "$T/art" "$T/run"
  PORT=$T/sys/devices/pci0000:80/0000:80:1d.0
  DEV=$PORT/0000:85:00.0
  mkdir -p "$DEV" "$T/sys/bus/pci/devices" "$T/sys/module" "$T/proc/1" "$T/art/out" "$T/run"
  ln -s "$DEV" "$T/sys/bus/pci/devices/0000:85:00.0"
  echo 0x11aa > "$DEV/vendor"
  echo 0x1556 > "$DEV/device"
  echo 0x108000 > "$DEV/class"
  echo '5.0 GT/s PCIe' > "$DEV/current_link_speed"
  echo 4 > "$DEV/current_link_width"
  for p in "$DEV" "$PORT"; do
    printf 'DLP 0\nTOTAL_ERR_NONFATAL 0\n' > "$p/aer_dev_nonfatal"
    printf 'DLP 0\nTOTAL_ERR_FATAL 2\n' > "$p/aer_dev_fatal" # an old count: only a rise may fail a run
  done
  echo systemd > "$T/proc/1/comm"
  printf 'kernel: Linux version 7.0\nkernel: vfio-pci 0000:85:00.0: reset done\n' > "$T/kernel.txt"
  printf 'the job\n' > "$T/art/out/SsPcieTop.job"
}
cat > "$T/journal" <<'EOS'
#!/bin/sh
cat "$FAKE/kernel.txt"
EOS
chmod +x "$T/journal"

kit() { sh "$D/kit-text.sh"; echo "grep . /proc/pressure/*; grep MemAv /proc/meminfo; $1"; } # the text a bench run sends (plan 5.D, "The form of a run")
run() { # run <last line of the script text>: as Subaya runs it, the guard's text and then the line
  RC=0
  (cd "$T/run" && FAKE=$T KIT_SYS="$T/sys" KIT_PROC="$T/proc" KIT_ART="$T/art" KIT_JOURNAL="${J:-$T/journal}" \
    sh -c "$(kit "$1")") > "$T/out.txt" 2>&1 || RC=$?
}
expect() { # expect <name> <exit status> <text>
  if [ "$RC" -eq "$2" ] && grep -qF -- "$3" "$T/out.txt"; then
    echo "ok   $1"
  else
    echo "FAIL $1: exit $RC (want $2), want: $3"
    sed 's/^/     | /' "$T/out.txt"
    fails=$((fails + 1))
  fi
}

fresh; run 'kit_run t 20 true'
expect "a clean run passes" 0 "KIT_RESULT step=t result=pass rc=0"
fresh; run 'kit_run t 20 sh -c "exit 3"'
expect "the command's failure fails it" 1 "result=fail rc=3"
fresh; run 'kit_run t 1 sleep 20'
expect "the time limit fires, with a verdict" 1 "detail=timeout"
fresh; mkdir "$T/sys/module/slotshield"; run 'kit_run t 20 touch ran'
expect "a loaded driver refuses the run" 1 "detail=driver_loaded"
if [ -e "$T/run/ran" ]; then echo "FAIL the command ran beside the driver"; fails=$((fails + 1)); fi
fresh; mkdir "$T/proc/7"; echo ssmlkem-kat > "$T/proc/7/comm"; run 'kit_run t 20 touch ran'
expect "a running bench tool refuses the run" 1 "detail=tool_running"
for x in ss-tlsload ss-tlsload34 ss-kemcost ss-kemraw ss-prov-test slotshield-tool tlsgo; do
  fresh; mkdir "$T/proc/7"; echo $x > "$T/proc/7/comm"; run 'kit_run t 20 touch ran'
  expect "a running $x refuses the run" 1 "detail=tool_running"
done
for x in nginx haproxy openvpn; do
  fresh; mkdir "$T/proc/7"; echo $x > "$T/proc/7/comm"; ln -s "/w/ss-drv-run.x/stack/bin/$x" "$T/proc/7/exe"; run 'kit_run t 20 touch ran'
  expect "our $x refuses the run" 1 "detail=tool_running"
done
fresh; mkdir "$T/proc/7"; echo nginx > "$T/proc/7/comm"; ln -s /usr/sbin/nginx "$T/proc/7/exe"; run 'kit_run t 20 true'
expect "somebody else's nginx doesn't" 0 "result=pass"
fresh; run "kit_run t 20 sh -c 'mkdir $T/proc/8; echo ssdma-loop > $T/proc/8/comm'"
expect "a tool left behind fails it" 1 "detail=leftover"
# Real lines, then short ones that each match only one of KIT_BAD's patterns
for l in 'soft lockup' 'hard LOCKUP' 'BUG: unable to handle page fault' 'Oops: 0000' 'general protection fault' \
         'Call Trace:' 'mce: [Hardware Error]: Machine check' 'rcu: self-detected' \
         'DMAR: [DMA Write NO_PASID] Request device [85:00.0]' 'DMAR: [INTR-REMAP] Request device [85:00.0]' \
         'watchdog: BUG: soft lockup - CPU#3 stuck for 26s!' \
         'INFO: task ssmlkem-kat:99 blocked for more than 122 seconds.' \
         'rcu: INFO: rcu_preempt detected stalls on CPUs/tasks' \
         'Oops: general protection fault' \
         'pcieport 0000:80:1d.0: PCIe Bus Error: severity=Uncorrectable (Non-Fatal), type=Transaction Layer' \
         'pcieport 0000:80:1d.0: DPC: containment event' \
         'pcieport 0000:80:1d.0: pciehp: Slot(1): Link Down' \
         'DMAR: [DMA Read NO_PASID] Request device [85:00.0] fault addr 0x15000000'; do
  fresh; echo "kernel: $l" > "$T/new.txt"; run "kit_run t 20 sh -c 'cat $T/new.txt >> $T/kernel.txt'"
  expect "kernel log: $l" 1 "detail=kernel"
done
fresh; echo 'kernel: pcieport 0000:80:1d.0: PCIe Bus Error: severity=Correctable, type=Physical Layer' > "$T/new.txt"
run "kit_run t 20 sh -c 'cat $T/new.txt >> $T/kernel.txt'"
expect "a correctable error is recorded, not failed" 0 "result=pass"
fresh; run "kit_run t 20 sh -c 'printf \"TOTAL_ERR_FATAL 3\\n\" > $T/sys/devices/pci0000:80/0000:80:1d.0/aer_dev_fatal'"
expect "a rise in the port's error count fails it" 1 "detail=aer"
fresh; J=false; run 'kit_run t 20 true'; J=
expect "an unreadable kernel log fails it" 1 "detail=no_kernel_log"
fresh; echo 'kernel: Oops: an old one' >> "$T/kernel.txt"; run 'kit_run t 20 true'
expect "a bad line from before the run isn't blamed on it" 0 "result=pass"
# A log that reads without an error but isn't the whole log must not count as clean
fresh; J=true; run 'kit_run t 20 touch ran'; J=
expect "an empty kernel log refuses the run" 1 "rc=none detail=no_kernel_log"
if [ -e "$T/run/ran" ]; then echo "FAIL the command ran without a kernel log"; fails=$((fails + 1)); fi
fresh; run "kit_run t 20 sh -c ': > $T/kernel.txt'"
expect "a kernel log that empties during the run fails it" 1 "aer_uncor=4:4 detail=no_kernel_log"
fresh; run "kit_run t 20 sh -c 'printf \"a\nb\nc\n\" > $T/kernel.txt'"
expect "a kernel log that lost its start fails it" 1 "detail=no_kernel_log"
fresh; run "kit_run t 20 sh -c 'echo \"kernel: Linux version 7.0\" > $T/kernel.txt'"
expect "a kernel log that got shorter fails it" 1 "detail=no_kernel_log"
fresh; run "kit_run t 20 rm $T/sys/bus/pci/devices/0000:85:00.0"
expect "a card gone at the end fails it" 1 "detail=card_gone"
fresh; run "kit_run remove 20 rm $T/sys/bus/pci/devices/0000:85:00.0"
expect "a card gone at the end of remove is what remove is for" 0 "result=pass"

H=$(sha256sum "$T/art/out/SsPcieTop.job" | cut -d' ' -f1)
fresh; run "kit_gate $H && echo went-on"
expect "the gate passes the right .job" 0 "went-on"
fresh; echo x >> "$T/art/out/SsPcieTop.job"; run "kit_gate $H && echo went-on"
expect "the gate refuses another .job" 1 "KIT_GATE result=fail"
fresh; rm "$T/art/out/SsPcieTop.job"; run "kit_gate $H && echo went-on"
expect "the gate refuses no .job" 1 "jobs=0"
fresh; cp "$T/art/out/SsPcieTop.job" "$T/art/b.job"; run "kit_gate $H && echo went-on"
expect "the gate refuses two .jobs" 1 "jobs=2"

fresh; run kit_preflight
expect "preflight passes a free card" 0 "KIT_PRE result=pass"
fresh; rm "$T/sys/bus/pci/devices/0000:85:00.0"; run kit_preflight
expect "preflight: no card" 1 "detail=no_card"
fresh; echo '2.5 GT/s PCIe' > "$DEV/current_link_speed"; run kit_preflight
expect "preflight: a slow link" 1 "detail=link"
fresh; mkdir "$T/sys/module/slotshield"; run kit_preflight
expect "preflight: the driver is loaded" 1 "detail=driver_loaded"
fresh; echo 1 > "$DEV/current_link_width"; run kit_preflight
expect "preflight: a narrow link" 1 "detail=link"
fresh; mkdir "$T/proc/7"; echo ssdma-loop > "$T/proc/7/comm"; run kit_preflight
expect "preflight: a bench tool is running" 1 "detail=tool_running"

# Subaya refuses a step over 4096 characters. The longest line we send is Task 4's pre-script.
n=$(kit "kit_gate $H && kit_run remove 60 sh sw/bench/run-loopback.sh remove" | wc -c)
if [ "$n" -le 4096 ]; then
  echo "ok   the text fits a Subaya step: $n of 4096"
else
  echo "FAIL the text doesn't fit a Subaya step: $n of 4096"
  fails=$((fails + 1))
fi
# Without the guard's text the last line must still fail, or a kit would be programmed with no gate
RC=0
(cd "$T/run" && sh -c "$(sh "$T/missing/kit-text.sh"; echo "kit_gate $H && echo went-on")") > "$T/out.txt" 2>&1 || RC=$?
expect "a missing guard refuses" 127 "kit_gate"
if grep -qx went-on "$T/out.txt"; then echo "FAIL a missing guard let the step go on"; fails=$((fails + 1)); fi

# kit-ready.sh: a kit run starts only on a bench host with room to spare
good() { # a preflight's figures; each case below spoils one
  cat << 'EOS'
/proc/pressure/cpu:some avg10=3.05 avg60=20.00 avg300=30.00 total=1
/proc/pressure/cpu:full avg10=0.00 avg60=0.00 avg300=0.00 total=0
/proc/pressure/io:some avg10=90.00 avg60=90.00 avg300=90.00 total=1
/proc/pressure/io:full avg10=30.00 avg60=20.00 avg300=30.00 total=1
/proc/pressure/memory:some avg10=9.00 avg60=9.00 avg300=9.00 total=1
/proc/pressure/memory:full avg10=9.00 avg60=1.00 avg300=5.00 total=1
MemAvailable:    4194304 kB
KIT_PRE result=pass card=0000:85:00.0
EOS
}
judge() { # judge <name> <exit status> <sed script>
  RC=0
  good | sed "$3" | sh "$D/kit-ready.sh" > "$T/out.txt" 2>&1 || RC=$?
  if [ "$2" -eq 0 ]; then expect "$1" 0 "KIT_READY result=pass"; else expect "$1" 1 "KIT_READY result=fail"; fi
}
judge "ready: every figure at its limit" 0 ''
judge "ready: CPU pressure" 1 '/cpu:some/s/avg60=20.00/avg60=20.01/'
judge "ready: I/O pressure" 1 '/io:full/s/avg60=20.00/avg60=20.01/'
judge "ready: memory pressure over 60 s" 1 '/memory:full/s/avg60=1.00/avg60=1.01/'
judge "ready: memory pressure over 300 s" 1 '/memory:full/s/avg300=5.00/avg300=5.01/'
judge "ready: too little memory" 1 's/4194304/4194303/'
judge "ready: a failed preflight" 1 's/result=pass/result=fail/'
for l in cpu:some io:full memory:full MemAvail KIT_PRE; do
  judge "ready: no $l line" 1 "/$l/d"
  judge "ready: two $l lines" 1 "/$l/p"
done
judge "ready: an unreadable figure" 1 '/io:full/s/avg60=20.00/avg60=x/'
judge "ready: a figure twice in one line" 1 '/io:full/s/avg60=20.00/avg60=20.00 avg60=90.00/'
judge "ready: a figure cut off" 1 '/memory:full/s/ avg300.*//'
judge "ready: bc2 as it was in run 508" 1 '/cpu:some/s/avg60=[0-9.]*/avg60=2.91/
/io:full/s/avg60=[0-9.]*/avg60=88.37/
/memory:full/s/avg60=[0-9.]* avg300=[0-9.]*/avg60=7.74 avg300=24.02/'
RC=0
sh "$D/kit-ready.sh" < /dev/null > "$T/out.txt" 2>&1 || RC=$?
expect "ready: an empty log" 1 "KIT_READY result=fail"

# kit-captures.sh: a fetched run, two captures
sha() { sha256sum < "$1" | cut -d' ' -f1; }
fetched() {
  rm -rf "$T/f"
  mkdir -p "$T/f/script/out"
  echo one > "$T/f/script/out/ct-aa.raw"
  echo other > "$T/f/script/out/tool-ct-aa.txt"
  {
    echo 'echo "SSDRV_CAPTURE name=x" is what the script text would say'
    for x in ct-aa.raw tool-ct-aa.txt; do
      echo "SSDRV_CAPTURE name=$x bytes=$(wc -c < "$T/f/script/out/$x" | tr -d ' ') sha256=$(sha "$T/f/script/out/$x")"
    done
    echo "SSDRV_RESULT mode=ct-a result=pass"
  } > "$T/f/bench.log"
}
caps() { RC=0; sh "$D/kit-captures.sh" "$T/f" "$@" > "$T/out.txt" 2>&1 || RC=$?; }
fetched; caps ct-aa.raw tool-ct-aa.txt
expect "captures: all there, all equal" 0 "KIT_CAPTURES result=pass files=2 bad=0"
echo x >> "$T/f/script/out/ct-aa.raw"; caps ct-aa.raw
expect "captures: a changed file" 1 "differs: ct-aa.raw"
fetched; rm "$T/f/script/out/ct-aa.raw"; caps ct-aa.raw
expect "captures: an upload that failed" 1 "missing: ct-aa.raw"
fetched; caps ct-aa.raw ct-known.raw
expect "captures: one the run should have listed" 1 "not listed by the run: ct-known.raw"
fetched; sed -i '/^SSDRV_CAPTURE/d' "$T/f/bench.log"; caps
expect "captures: a run that lists none" 1 "KIT_CAPTURES result=fail files=0"
fetched; sed -i 's/$/\r/' "$T/f/bench.log"; caps ct-aa.raw
expect "captures: a log with carriage returns" 0 "KIT_CAPTURES result=pass files=2 bad=0"
rm "$T/f/bench.log"; caps ct-aa.raw
expect "captures: no log" 1 "KIT_CAPTURES result=fail files=0"

rm -rf "$T"
if [ "$fails" -ne 0 ]; then echo "kit-run_test: $fails case(s) failed"; exit 1; fi
echo "kit-run_test: every case passed"
