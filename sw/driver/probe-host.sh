#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0
# SPDX-FileCopyrightText: 2026 The SlotShield authors
#
# sw/driver/probe-host.sh: what the bench host has for building, signing and loading the ss 6 driver
# (design 1765, phase 1; plan 6.A Tasks 1-2). Read-only and unprivileged: it reads /proc, /sys,
# efivars (through mokutil) and the package tree, writes only ./out/host.txt, and loads nothing.
# Run on bc2 as a Subaya bench run with its text as the script (plan 6.A decision 6):
#   suya hw run ... --script "$(cat sw/driver/probe-host.sh)" --capture 'out/*'
# Ends with one line: SSDRV_PROBE kernel=... lockdown=... sig_enforce=... build_dir=... kdump=...
set -u
mkdir -p out
KVER=$(uname -r)
BUILD=/lib/modules/$KVER/build
LOCKDOWN=$(sed -n 's/.*\[\(.*\)\].*/\1/p' /sys/kernel/security/lockdown 2>/dev/null)
SIG=$(cat /sys/module/module/parameters/sig_enforce 2>/dev/null || echo unknown)
KDUMP=$(cat /sys/kernel/kexec_crash_loaded 2>/dev/null || echo unknown)
{
  echo "kernel: $KVER"
  echo "os: $(. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME")"
  echo "proc_version: $(cat /proc/version)"
  echo "lockdown: $(cat /sys/kernel/security/lockdown 2>&1)"
  echo "sig_enforce: $SIG"
  echo "secureboot: $(mokutil --sb-state 2>&1 | head -n 1)"
  echo "mok_enrolled:"
  # the subject's CN only (no e-mail or other fields: out/host.txt is committed to a public repo)
  mokutil --list-enrolled 2>&1 | grep -E 'Subject:|SHA1 Fingerprint|^\[key' | head -n 30 \
    | sed -E 's/(Subject:).*CN ?= ?([^,/]*).*/\1 CN=\2/'
  echo "build_dir: $(ls -ld "$BUILD" 2>&1)"
  echo "sign_file: $(ls -l "$BUILD/scripts/sign-file" 2>&1)"
  echo "kconfig_sig: $(grep -E '^CONFIG_MODULE_SIG(_ALL|_FORCE|_HASH|_SHA[0-9]+)?=' "/boot/config-$KVER" 2>&1 | tr '\n' ' ')"
  for t in cc gcc make perl git openssl mokutil kmodsign sbsign; do
    p=$(command -v "$t" 2>/dev/null || echo missing)
    v=$([ "$p" != missing ] && "$t" --version 2>&1 | head -n 1)
    echo "tool $t: $p $v"
  done
  ls /usr/bin/gcc-[0-9]* 2>/dev/null | sed 's/^/gcc_versions: /'
  echo "kdump_loaded: $KDUMP"
  echo "crashkernel: $(grep -o 'crashkernel=[^ ]*' /proc/cmdline || echo none)"
  echo "iommu: $(ls /sys/class/iommu 2>&1 | tr '\n' ' ')"
  echo "our_device: $(lspci -d 11aa:1556 -nn 2>&1)"
  echo "slotshield_loaded: $(grep -c '^slotshield ' /proc/modules)"
  echo "groups: $(id)"
} > out/host.txt 2>&1
cat out/host.txt
echo "SSDRV_PROBE kernel=$KVER lockdown=${LOCKDOWN:-unknown} sig_enforce=$SIG" \
     "build_dir=$([ -d "$BUILD" ] && echo yes || echo no) kdump=$KDUMP"
