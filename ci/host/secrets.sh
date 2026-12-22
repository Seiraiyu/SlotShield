#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/secrets.sh: the secret-scan check (design 1597, "Secret scan"). Runs on Subaya's host lane.
# Fetches gitleaks (MIT), checks its sha256, and scans the uploaded tree (tracked files, no .git)
# with ci/host/gitleaks.toml. Findings are redacted. History is env 4's audit, not this check's.
# Ends with one line: REPO_CHECK name=secret-scan result=pass|fail|error
set -u
V=8.30.1
SHA=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb
TGZ=gitleaks_${V}_linux_x64.tar.gz
URL=https://github.com/gitleaks/gitleaks/releases/download/v$V/$TGZ
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/gitleaks.XXXXXX")
out() { echo "REPO_CHECK name=secret-scan result=$1${2:+ detail=$2}"; }

curl -sfL -o "$T/$TGZ" "$URL" || { out error "download failed: $URL"; exit 1; }
got=$(sha256sum "$T/$TGZ" | awk '{print $1}')
[ "$got" = "$SHA" ] || { out error "sha256 mismatch for $TGZ: expected $SHA, got $got"; exit 1; }
tar -xzf "$T/$TGZ" -C "$T" gitleaks || { out error "unpacking $TGZ failed"; exit 1; }

if "$T/gitleaks" dir --config "$HERE/gitleaks.toml" --redact --no-banner --no-color -v "$ROOT"; then
  out pass; exit 0
fi
out fail "findings above (redacted): remove them, and rotate anything real"
exit 1
