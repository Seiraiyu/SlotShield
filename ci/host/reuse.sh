#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/reuse.sh: the reuse-lint check (design 1597, "REUSE check"). Runs on Subaya's host lane.
#   sh ci/host/reuse.sh         install reuse from ci/host/reuse.lock (every hash checked), run reuse lint
#   sh ci/host/reuse.sh --lock  print a fresh lock for ci/host/reuse.in between markers in the log
# Ends with one line: REPO_CHECK name=reuse-lint result=pass|fail|error
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
TMP=${TMPDIR:-/tmp}
VENV=$TMP/reuse-venv        # outside the checkout, so reuse doesn't lint it
PY=/usr/bin/python3         # the host image's Python (3.11); the lock is made for it
out() { echo "REPO_CHECK name=reuse-lint result=$1${2:+ detail=$2}"; }

if [ "${1:-}" = --lock ]; then
  uv pip compile --quiet --generate-hashes --python "$PY" -o "$TMP/reuse.lock" "$HERE/reuse.in" || exit 1
  echo "--- ci/host/reuse.lock begin ---"
  cat "$TMP/reuse.lock"
  echo "--- ci/host/reuse.lock end ---"
  exit 0
fi

if ! { uv venv --quiet --python "$PY" "$VENV" &&
       uv pip install --quiet --python "$VENV/bin/python" --require-hashes -r "$HERE/reuse.lock"; }; then
  out error "installing reuse from ci/host/reuse.lock failed"
  exit 1
fi
cd "$ROOT" || exit 1
if "$VENV/bin/reuse" lint; then out pass; exit 0; fi
out fail "reuse lint: see the files listed above"
exit 1
