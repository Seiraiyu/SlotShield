#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/kmod-probe.sh: what Subaya's host lane has for building an out-of-tree Linux kernel module
# (design 1765, phase 1; plan 6.A Task 3). Changes nothing. Prints each tool and the disk, then one
# line: REPO_CHECK name=kmod-probe result=pass (ci/run accepts nothing after result=pass).
# It passes whenever it ran: the answer is the "missing:" line above it, which plan 6.A Task 4 reads.
set -u
missing=
have() {
  p=$(command -v "$1" 2>/dev/null)
  if [ -n "$p" ]; then
    echo "tool $1: $p $("$1" --version 2>&1 | head -n 1)"
  else
    echo "tool $1: missing"
    missing="$missing $1"
  fi
}
for t in cc gcc make flex bison bc perl xz tar curl python3 pkg-config openssl apt-get; do have "$t"; done
echo "uid: $(id -u)"
echo "os: $(. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME")"
for h in gelf.h libelf.h openssl/opensslv.h; do
  if printf '#include <%s>\nint main(void){return 0;}\n' "$h" | cc -x c -o /dev/null - 2>/dev/null; then
    echo "header $h: yes"
  else
    echo "header $h: no"
    missing="$missing $h"
  fi
done
echo "disk: $(df -Pk "${TMPDIR:-/tmp}" | awk 'NR==2 {print $4 " KiB free in " $6}')"
echo "nproc: $(nproc 2>/dev/null || echo unknown)"
if curl -fsSI https://cdn.kernel.org/pub/linux/kernel/v6.x/sha256sums.asc > /dev/null 2>&1; then
  echo "kernel.org: reachable"
else
  echo "kernel.org: unreachable"
  missing="$missing kernel.org"
fi
echo "missing:${missing:- none}"
echo "REPO_CHECK name=kmod-probe result=pass"
