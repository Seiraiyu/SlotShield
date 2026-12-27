#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/drv-build.sh: the drv-build check (design 1765, "Testing"; plan 6.A Task 21). Runs on
# Subaya's host lane, no hardware:
#   1. fetches the kernel pinned in sw/driver/KERNEL and checks its sha256;
#   2. x86_64_defconfig and modules_prepare;
#   3. builds sw/driver (slotshield.ko) with W=1 and -Werror: any compiler warning or error fails;
#   4. checkpatch.pl --strict over sw/driver's .c and .h: any ERROR, WARNING or CHECK fails.
# modpost can't resolve symbols without a full vmlinux (only modules_prepare runs), so
# KBUILD_MODPOST_WARN=1 turns those into warnings; plan 6.C's build on bc2 does that check.
# Ends with one line: REPO_CHECK name=drv-build result=pass|fail|error
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
DRV=$ROOT/sw/driver
out() { echo "REPO_CHECK name=drv-build result=$1${2:+ detail=$2}"; }

version='' url='' sha256=''
# shellcheck disable=SC1091
. "$DRV/KERNEL"
if [ -z "$version" ] || [ -z "$url" ] || [ -z "$sha256" ]; then
  out error "sw/driver/KERNEL must set version, url and sha256"
  exit 1
fi

# The tools kmod-probe (plan 6.A Task 3) found missing; installed only when the lane runs as root
need="make gcc flex bison bc perl curl xz"
missing=''
for t in $need; do command -v "$t" >/dev/null 2>&1 || missing="$missing $t"; done
if [ -n "$missing" ] || [ ! -e /usr/include/libelf.h ] || [ ! -e /usr/include/openssl/ssl.h ]; then
  if [ "$(id -u)" = 0 ] && command -v apt-get >/dev/null 2>&1; then
    echo "installing kernel build tools (missing:$missing)"
    apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
      make gcc flex bison bc perl curl xz-utils libelf-dev libssl-dev >/dev/null || {
      out error "apt-get install failed"
      exit 1
    }
  else
    out error "kernel build tools missing:$missing (and not root to install them)"
    exit 1
  fi
fi

W=$(mktemp -d "${TMPDIR:-/tmp}/drv-build.XXXXXX") || { out error "mktemp failed"; exit 1; }
echo "kernel: linux-$version from $url"
if ! curl -fsSL --retry 3 -o "$W/linux.tar.xz" "$url"; then
  out error "cannot fetch $url"
  exit 1
fi
if ! echo "$sha256  $W/linux.tar.xz" | sha256sum -c - >/dev/null; then
  out fail "linux-$version.tar.xz does not match sw/driver/KERNEL's sha256"
  exit 1
fi
tar -xJf "$W/linux.tar.xz" -C "$W" || { out error "tar failed"; exit 1; }
K=$W/linux-$version
J=$(nproc 2>/dev/null || echo 4)
if ! make -s -C "$K" x86_64_defconfig > "$W/config.log" 2>&1 \
   || ! make -s -C "$K" -j"$J" modules_prepare > "$W/prepare.log" 2>&1; then
  tail -n 40 "$W/config.log" "$W/prepare.log"
  out error "the kernel tree would not prepare"
  exit 1
fi
echo "kernel tree prepared"

# The module: a clean build so nothing stale hides a warning
make -C "$DRV" KDIR="$K" clean >/dev/null 2>&1
if ! make -C "$DRV" KDIR="$K" W=1 KBUILD_MODPOST_WARN=1 > "$W/build.log" 2>&1; then
  cat "$W/build.log"
  out fail "sw/driver does not build"
  exit 1
fi
cat "$W/build.log"
if grep -Eq ' (warning|error):' "$W/build.log"; then
  out fail "the compiler warned"
  exit 1
fi
if [ ! -f "$DRV/slotshield.ko" ]; then
  out fail "no slotshield.ko"
  exit 1
fi
modinfo_line=$(strings "$DRV/slotshield.ko" | grep -E '^(license|description)=' | tr '\n' ' ')
echo "slotshield.ko: $(wc -c < "$DRV/slotshield.ko") bytes; $modinfo_line"
make -C "$DRV" KDIR="$K" clean >/dev/null 2>&1

# checkpatch: the kernel's own style checker, from the same tree
if ! perl "$K/scripts/checkpatch.pl" --no-tree --strict --terse --show-types \
       --ignore SPDX_LICENSE_TAG,FILE_PATH_CHANGES -f "$DRV"/*.c "$DRV"/*.h > "$W/checkpatch.txt" 2>&1 \
   || grep -Eq ': (ERROR|WARNING|CHECK):' "$W/checkpatch.txt"; then
  cat "$W/checkpatch.txt"
  out fail "checkpatch.pl --strict found problems"
  exit 1
fi
echo "checkpatch.pl --strict: clean over $(ls "$DRV"/*.c "$DRV"/*.h | wc -l) files"
rm -rf "$W"
out pass
