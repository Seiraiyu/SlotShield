#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# kit-captures.sh: is every capture of a fetched run the file the bench host had? (plan CT.B)
#   suya hw fetch <run> --out <dir>; sh sw/bench/kit-captures.sh <dir> <name the run must have listed>...
# Subaya only warns when an upload fails, so the bench script prints each capture's sha256 on bc2
# (SSDRV_CAPTURE, sw/driver/run-driver.sh). This compares every such line with the fetched file.
# Last line: KIT_CAPTURES result=pass|fail files=<listed> bad=<n>. Exit 0 only for pass.
set -u
d=$1
shift
n=0
bad=0
list=$(tr -d '\r' < "$d/bench.log" | sed -n 's/^SSDRV_CAPTURE name=\([^ /]*\) bytes=\([0-9]*\) sha256=\([0-9a-f]*\)$/\1 \3/p')
while read -r name sha; do
  [ -n "$name" ] || continue
  n=$((n + 1))
  f=$d/script/out/$name
  if [ ! -f "$f" ]; then echo "missing: $name"; bad=$((bad + 1))
  elif [ "$(sha256sum < "$f" | cut -d' ' -f1)" != "$sha" ]; then echo "differs: $name"; bad=$((bad + 1))
  else echo "same: $name $sha"; fi
done <<EOF
$list
EOF
for name in "$@"; do
  if ! printf '%s\n' "$list" | grep -qF -- "$name "; then echo "not listed by the run: $name"; bad=$((bad + 1)); fi
done
if [ "$n" -gt 0 ] && [ "$bad" -eq 0 ]; then
  echo "KIT_CAPTURES result=pass files=$n bad=0"
  exit 0
fi
echo "KIT_CAPTURES result=fail files=$n bad=$bad"
exit 1
