#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/disclosure-check.sh: does THIRD_PARTY.md name every external piece? (design 1711,
# "Third-party disclosure"). Subaya host lane, manual set: a one-shot for env 4.A that ss 10 reruns.
#   - every vendored tree under verif/third_party/, and verif/kat/vectors/, has a row naming its path
#   - every Microchip core configured in fpga/*/components/*_C0.tcl has a row naming the core
#   - every URL in a ci/host script, and in sw/driver/KERNEL (the kernel drv-build downloads), maps
#     (MAP below) to a piece that has a row
#   - every image pinned in ci/jobs.toml appears in THIRD_PARTY.md
# Ends with one line: REPO_CHECK name=disclosure-check result=pass|fail
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
TP=$ROOT/THIRD_PARTY.md
miss=0
need() { # <text THIRD_PARTY.md must contain> <what it is>
  if grep -qF -- "$1" "$TP"; then echo "ok      $2"
  else echo "MISSING $2: THIRD_PARTY.md has no '$1'"; miss=$((miss + 1)); fi
}

for d in "$ROOT"/verif/third_party/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d"); need "verif/third_party/$n/" "vendored tree verif/third_party/$n"
done
[ -d "$ROOT/verif/kat/vectors" ] && need "verif/kat/vectors/" "vendored vectors verif/kat/vectors"

for c in $(cd "$ROOT" && ls fpga/*/components/*_C0.tcl 2>/dev/null | sed 's|.*/||; s|_C0\.tcl$||' | sort -u); do
  need "| $c " "Microchip core $c"
done

# A download host or path (ERE) and the THIRD_PARTY.md text that discloses it; "-" = not third-party
# material (our own repo, GitHub's API, or a test's .invalid name, which never resolves: RFC 6761).
# An unmapped URL fails: add a mapping and a row.
MAP='github\.com/gitleaks/	gitleaks
subaya-dev\.com/cli/	Subaya and `suya`
cdn\.kernel\.org/pub/linux/kernel/	| Linux kernel source 
github\.com/openssl/openssl/releases/download/openssl-3\.5\.10/	| OpenSSL | 3.5.10
github\.com/openssl/openssl/releases/download/openssl-3\.4\.8/	| OpenSSL | 3.4.8
nginx\.org/download/nginx-1\.30\.9	| nginx | 1.30.9
www\.haproxy\.org/download/3\.4/src/haproxy-3\.4\.11\.	| HAProxy | 3.4.11
swupdate\.openvpn\.org/community/releases/openvpn-2\.7\.10\.	| OpenVPN | 2.7.10
github\.com/stevegrubb/libcap-ng/archive/refs/tags/v1\.0\.tar	| libcap-ng | 1.0
github\.com/open-quantum-safe/oqs-provider/	| oqs-provider | 0.12.0
go\.dev/dl/go1\.27\.5	| Go | 1.27.5
github\.com/open-quantum-safe/liboqs/archive/refs/tags/0\.17\.0\.	| liboqs | 0.17.0
github\.com/open-quantum-safe/liboqs/archive/refs/tags/0\.16\.0\.	| liboqs | 0.16.0
raw\.githubusercontent\.com/usnistgov/ACVP-Server	usnistgov/ACVP-Server
github\.com/Seiraiyu/SlotShield	-
api\.github\.com	-
^https://[A-Za-z0-9.-]+\.invalid(/|$)	-'
# Fail closed: without this file, or its url, the kernel's download would just drop out of the list.
if grep -qE '^url=https://' "$ROOT/sw/driver/KERNEL" 2>/dev/null; then echo "ok      sw/driver/KERNEL names its download"
else echo "MISSING sw/driver/KERNEL names no https url: drv-build's kernel download can't be checked"; miss=$((miss + 1)); fi
for u in $(cd "$ROOT" && grep -ohE 'https://[A-Za-z0-9./_${}-]+' ci/host/*.sh ci/host/*.py sw/driver/KERNEL | sort -u); do
  hit=$(printf '%s\n' "$MAP" | while IFS='	' read -r pat txt; do
          if printf '%s\n' "$u" | grep -qE "$pat"; then printf '%s\n' "$txt"; break; fi
        done)
  case $hit in
    '') echo "MISSING download $u: no mapping in disclosure-check.sh"; miss=$((miss + 1)) ;;
    -)  echo "ok      $u (ours, GitHub's API or a reserved test name, not third-party material)" ;;
    *)  need "$hit" "download $u" ;;
  esac
done

for img in $(sed -n 's/^[[:space:]]*image[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$ROOT/ci/jobs.toml"); do
  need "$img" "image $img"
done

if [ "$miss" -eq 0 ]; then echo "REPO_CHECK name=disclosure-check result=pass"; exit 0; fi
echo "REPO_CHECK name=disclosure-check result=fail detail=$miss missing"
exit 1
