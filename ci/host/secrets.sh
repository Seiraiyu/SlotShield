#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/secrets.sh: the secret-scan check (design 1597, "Secret scan"). Runs on Subaya's host lane.
# Fetches the pinned gitleaks (ci/host/gitleaks-fetch.sh) and scans the uploaded tree (tracked
# files, no .git) with ci/host/gitleaks.toml. Findings are redacted. History is the public-audit
# job's (design 1711), not this check's.
# Ends with one line: REPO_CHECK name=secret-scan result=pass|fail|error
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/gitleaks.XXXXXX")
out() { echo "REPO_CHECK name=secret-scan result=$1${2:+ detail=$2}"; }
. "$HERE/gitleaks-fetch.sh"

fetch_gitleaks "$T" || { out error "$WHY"; exit 1; }
if "$GITLEAKS" dir --config "$HERE/gitleaks.toml" --redact --no-banner --no-color -v "$ROOT"; then
  out pass; exit 0
fi
out fail "findings above (redacted): remove them, and rotate anything real"
exit 1
