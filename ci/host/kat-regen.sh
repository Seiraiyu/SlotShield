#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/kat-regen.sh: the kat-regen check (SlotShield #10; design 1595 "Vector files").
# Runs on Subaya's host lane. Fetches every NIST ACVP-Server file pinned in
# verif/kat/tools/acvp2hex.py, re-runs the converter on them (it refuses any file whose
# sha256 isn't pinned) and compares its output with verif/kat/vectors/*.hex byte for byte.
# Ends with one line: REPO_CHECK name=kat-regen result=pass|fail|error
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
TMP=${TMPDIR:-/tmp}
PY=/usr/bin/python3                 # the host image's Python (3.11); the converter is stdlib only
CONV=$ROOT/verif/kat/tools/acvp2hex.py
out() { echo "REPO_CHECK name=kat-regen result=$1${2:+ detail=$2}"; }

WORK=$(mktemp -d "$TMP/kat-regen.XXXXXX") || { out error "mktemp failed"; exit 1; }
IN=$WORK/acvp       # untrusted downloads, in a directory of their own; only acvp2hex.py reads them
OUT=$WORK/out

# The pin and the directory names come from the converter, so there is one source of truth.
PIN=$(sed -n 's/^PIN = "\([0-9a-f]\{40\}\)"$/\1/p' "$CONV")
DIRS=$(sed -n 's/^    "\([A-Za-z0-9.-]*\)": "[0-9a-f]\{64\}",$/\1/p' "$CONV")
[ -n "$PIN" ] || { out error "no PIN in acvp2hex.py"; exit 1; }
set -- $DIRS
# 3 ML-KEM (ss 1.A) + 6 FIPS 202 (ss 2.A); a new source must change this count on purpose.
[ $# -eq 9 ] || { out error "expected 9 SOURCES in acvp2hex.py, found $#"; exit 1; }
echo "ACVP-Server $PIN: $(echo $DIRS)"

BASE=https://raw.githubusercontent.com/usnistgov/ACVP-Server/$PIN/gen-val/json-files
for d in $DIRS; do
  mkdir -p "$IN/$d"
  if ! curl -fsSL --proto '=https' --retry 3 -o "$IN/$d/internalProjection.json" \
       "$BASE/$d/internalProjection.json"; then
    out error "fetching $d at $PIN failed"
    exit 1
  fi
done

if ! "$PY" -I "$CONV" "$IN" "$OUT"; then
  out fail "acvp2hex.py refused the pinned inputs"
  exit 1
fi

# Compare both ways: every committed file regenerated identically, and nothing extra generated.
if "$PY" -I - "$ROOT/verif/kat/vectors" "$OUT" <<'EOF'
import hashlib, os, sys
have, made = sys.argv[1], sys.argv[2]
names = sorted(set(f for f in os.listdir(have) if f.endswith(".hex")) |
               set(f for f in os.listdir(made) if f.endswith(".hex")))
bad = 0
for n in names:
    a = open(os.path.join(have, n), "rb").read() if os.path.exists(os.path.join(have, n)) else None
    b = open(os.path.join(made, n), "rb").read() if os.path.exists(os.path.join(made, n)) else None
    if a is None or b is None:
        print(f"{n}: {'not committed' if a is None else 'not regenerated'}")
        bad += 1
    elif a != b:
        i = next((i for i in range(min(len(a), len(b))) if a[i] != b[i]), min(len(a), len(b)))
        print(f"{n}: DIFFERS at byte {i} (committed {hashlib.sha256(a).hexdigest()}, regenerated {hashlib.sha256(b).hexdigest()})")
        bad += 1
    else:
        print(f"{n}: identical, sha256 {hashlib.sha256(a).hexdigest()}")
sys.exit(1 if bad else 0)
EOF
then
  out pass
  exit 0
fi
out fail "the regenerated vectors differ from verif/kat/vectors (see above)"
exit 1
