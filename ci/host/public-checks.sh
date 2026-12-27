#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/public-checks.sh: the public-checks job (env 4.C, design 1711; docs/public/audit.md row 12).
# Reads, with no token, the check runs anyone sees on GitHub (ci/host/public_checks.py), then
# scans their text with gitleaks under the audit rules (redacted). No secrets: it sees only what an
# anonymous visitor sees. Before the flip the repo is private, the read is refused, and the job fails.
# Ends with one line: REPO_CHECK name=public-checks result=pass|fail|error
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${SUBAYA_OUT:-/out}
W=$(mktemp -d)
out() { echo "REPO_CHECK name=public-checks result=$1${2:+ detail=$2}"; }
mkdir -p "$OUT" || { out error "cannot create $OUT"; exit 1; }

python3 -I "$HERE/public_checks.py" fetch "$W/text" "$OUT/public-checks.json"
case $? in
  0) ;;
  3) out fail "the anonymous read was refused (is the repo public?)"; exit 0 ;;
  *) out error "public_checks.py fetch failed"; exit 1 ;;
esac

. "$HERE/gitleaks-fetch.sh"
fetch_gitleaks "$W/bin" || { out error "$WHY"; exit 1; }
# gitleaks resolves gitleaks-audit.toml's [extend] path from the working directory (as public-audit).
mkdir -p "$W/ci/host" && ln -sf "$HERE/gitleaks.toml" "$W/ci/host/gitleaks.toml" || { out error "link failed"; exit 1; }
( cd "$W" && "$GITLEAKS" dir text --config "$HERE/gitleaks-audit.toml" --redact --no-banner --no-color \
    --exit-code 0 --report-format json --report-path "$OUT/gitleaks-public-checks.json" ) \
  || { out error "gitleaks failed"; exit 1; }

python3 -I "$HERE/public_checks.py" verdict "$OUT/public-checks.json" "$OUT/gitleaks-public-checks.json"
case $? in
  0) out pass ;;
  1) out fail "see the lines above; the artifact holds public-checks.json" ;;
  *) out error "verdict failed"; exit 1 ;;
esac
exit 0
