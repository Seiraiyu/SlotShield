#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/public-audit.sh: the public-audit job (design 1711, "Pre-publication audit"). Subaya host
# lane, manual set. Scans every surface the flip exposes:
#   tree     the uploaded commit's tracked files
#   history  a mirror of every GitHub ref, refs/pull/* included            (secret SS_AUDIT_GH)
#   text     issue, PR, review and comment text, commit messages, and the output of every check
#            run GitHub holds (public once the repo is; subaya-platform #1159)  (SS_AUDIT_GH)
#   logs     every Subaya sim, build (log + reports), host and bench run the tree or that text
#            cites, every build of every App, and the 200 most recent sim and host runs: the
#            stand-in for check-run output if SS_AUDIT_GH can't read it    (secret SS_AUDIT_SUYA)
#   paths    every blob in history whose path is a document, vendor IP or output, or a licence
# Writes /out (the job's artifact): gitleaks-<surface>.json (redacted), ids.txt, paths.txt,
# fetch-errors.txt, coverage.txt, audit-report.json. Never prints a token.
# Ends with one line: REPO_CHECK name=public-audit result=pass|fail|error
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
PY=/usr/bin/python3
AUD=$HERE/public_audit.py
OUT=${AUDIT_OUT:-/out}
CANARY=51384489f3ae5576a7435bed5b9318dee7b63bed   # env 3's red-proof commit: only on refs/pull/13
SUYA_V=0.45.0                                      # = ci/suya.version
SUYA_SHA=611bcc41585a270d11f38f5a32c49a883da42cb2926d17cdb0449c9356a45302
out() { echo "REPO_CHECK name=public-audit result=$1${2:+ detail=$2}"; }
# Every exit goes through finish. The artifact is uploaded as is: Subaya masks secrets in logs but
# doesn't scan artifacts. So before the result line, /out is checked for either token, raw or as
# the base64 the clone header used, and emptied if one is there (coxswain, 2026-12-24).
finish() { # <pass|fail|error> [detail]
  for name in SS_AUDIT_GH SS_AUDIT_SUYA; do
    eval "v=\${$name:-}"
    [ -n "$v" ] || continue
    b=$(printf 'x-access-token:%s' "$v" | base64 | tr -d '\n')
    if grep -rqF -- "$v" "$OUT" 2>/dev/null || grep -rqF -- "$b" "$OUT" 2>/dev/null; then
      rm -rf "${OUT:?}"/*
      out error "$name's value was found under $OUT; the artifact was emptied. Fix the script, and rotate $name"
      exit 1
    fi
  done
  out "$@"
  # Subaya returns artifacts only from a run that succeeds ("the run did not succeed", host run
  # 23449), and a failing audit is when the report matters most. So a judged result, pass or fail,
  # exits 0; ci/run and the check judge it by the REPO_CHECK line. Only an error exits 1.
  [ "$1" = error ] && exit 1
  exit 0
}

[ -n "${SS_AUDIT_GH:-}" ] || { finish error "secret SS_AUDIT_GH not passed (ci/jobs.toml secrets)"; }
[ -n "${SS_AUDIT_SUYA:-}" ] || { finish error "secret SS_AUDIT_SUYA not passed (ci/jobs.toml secrets)"; }
W=$(mktemp -d "${TMPDIR:-/tmp}/public-audit.XXXXXX") || { finish error "mktemp failed"; }
mkdir -p "$OUT" "$W/bin" "$W/text" "$W/logs" || { finish error "cannot create $OUT"; }
. "$HERE/gitleaks-fetch.sh"
fetch_gitleaks "$W/bin" || { finish error "$WHY"; }

# suya, pinned like gitleaks, to fetch logs with the read-only project token.
SUYA_TGZ=suya_${SUYA_V}_linux_amd64.tar.gz
curl -sfL --proto '=https' -o "$W/$SUYA_TGZ" "https://subaya-dev.com/cli/v$SUYA_V/$SUYA_TGZ" \
  || { finish error "suya download failed"; }
got=$(sha256sum "$W/$SUYA_TGZ" | awk '{print $1}')
[ "$got" = "$SUYA_SHA" ] || { finish error "sha256 mismatch for $SUYA_TGZ: expected $SUYA_SHA, got $got"; }
mkdir -p "$W/suya-x" && tar -xzf "$W/$SUYA_TGZ" -C "$W/suya-x" || { finish error "unpacking $SUYA_TGZ failed"; }
SUYA=$(find "$W/suya-x" -type f -name suya | head -n 1)
[ -x "$SUYA" ] || { finish error "no suya binary in $SUYA_TGZ"; }

# History: a mirror clone fetches +refs/*:refs/*, which on GitHub includes refs/pull/*. The token
# goes in through git's environment config, never argv or a URL.
B64=$(printf 'x-access-token:%s' "$SS_AUDIT_GH" | base64 | tr -d '\n')
GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.extraHeader GIT_CONFIG_VALUE_0="Authorization: Basic $B64" \
  git clone --mirror --quiet https://github.com/Seiraiyu/SlotShield.git "$W/mirror.git" \
  || { finish error "mirror clone failed"; }
unset B64
git -C "$W/mirror.git" cat-file -e "$CANARY^{commit}" 2>/dev/null \
  || { finish error "refs/pull/* missing from the mirror: commit $CANARY (only on refs/pull/13) isn't there"; }
echo "mirror: $(git -C "$W/mirror.git" for-each-ref | wc -l) refs, $(git -C "$W/mirror.git" rev-list --all | wc -l) commits"

# Text: commit messages, then GitHub's issue/PR/review/comment text and check-run output.
git -C "$W/mirror.git" log --all --format='commit %H%n%B' > "$W/text/commit-messages.txt"
"$PY" -I "$AUD" gather-github "$W/text" "$W/mirror.git" "$OUT/coverage.txt" || { finish error "GitHub gather failed (above)"; }

# Logs: every Subaya id the tree or the text cites. An id that can't be fetched is a row, not a skip.
SUBAYA_PROJECT=$(cat "$ROOT/ci/subaya.project")
export SUBAYA_API_KEY="$SS_AUDIT_SUYA" SUBAYA_PROJECT
"$PY" -I "$AUD" ids "$ROOT" "$W/text" > "$W/ids-cited.txt" || { finish error "id scan failed"; }
"$PY" -I "$AUD" subaya-ids "$SUYA" "$ROOT/.subaya/project.toml" > "$W/ids-listed.txt" \
  || { finish error "listing the project's builds and runs failed"; }
sort -u "$W/ids-cited.txt" "$W/ids-listed.txt" > "$OUT/ids.txt"
echo "subaya: $(wc -l < "$W/ids-cited.txt") ids cited, $(wc -l < "$W/ids-listed.txt") listed (every App build, recent runs)" | tee -a "$OUT/coverage.txt"
: > "$OUT/fetch-errors.txt"
L=$W/logs
fetch() { # <kind> <id>
  case $1 in
    sim)   "$SUYA" sim fetch "$id" --kind log -o "$L/sim-$id.log" ;;
    build) "$SUYA" build fetch "$id" --kind log -o "$L/build-$id.log" \
             && { "$SUYA" build fetch "$id" --kind reports -o "$L/build-$id-reports.tgz" \
                    && mkdir -p "$L/build-$id-reports" \
                    && tar -xzf "$L/build-$id-reports.tgz" -C "$L/build-$id-reports" 2>/dev/null; true; } ;;
    host)  "$SUYA" host fetch "$id" --kind log -o "$L/host-$id.log" ;;
    hw)    "$SUYA" hw fetch "$id" --out "$L/hw-$id" ;;
  esac > "$W/fetch.err" 2>&1
}
while read -r kind id; do
  # One retry: a transient TLS timeout isn't a finding (sim 23356, host run 23510). The error text
  # keeps no URL query string: suya prints presigned storage URLs, whose query carries credentials.
  fetch "$kind" "$id" || { sleep 5; fetch "$kind" "$id"; } \
    || printf '%s\t%s\t%s\n' "$kind" "$id" "$(tr '\n\t' '  ' < "$W/fetch.err" | sed -E 's/\?[^ "]*/?<query removed>/g' | cut -c1-200)" >> "$OUT/fetch-errors.txt"
done < "$OUT/ids.txt"
echo "subaya: $(wc -l < "$OUT/ids.txt") ids cited, $(wc -l < "$OUT/fetch-errors.txt") not fetched"

# Scan. Paths in the reports are relative (stable fingerprints for audit.gitleaksignore).
CFG=$HERE/gitleaks-audit.toml
IGN=$HERE/audit.gitleaksignore
# gitleaks resolves gitleaks-audit.toml's [extend] path from the working directory, and the history,
# text and log scans run from $W (so their report paths stay relative and their fingerprints stable).
mkdir -p "$W/ci/host" && ln -sf "$HERE/gitleaks.toml" "$W/ci/host/gitleaks.toml" \
  || { finish error "cannot link gitleaks.toml into $W"; }
scan() { # <surface> <dir to run in> <gitleaks args...>
  s=$1 d=$2; shift 2
  ( cd "$d" && "$GITLEAKS" "$@" --config "$CFG" --gitleaks-ignore-path "$IGN" --redact --no-banner \
      --no-color --exit-code 0 --report-format json --report-path "$OUT/gitleaks-$s.json" ) \
    || { finish error "gitleaks failed on $s"; }
}
scan tree "$ROOT" dir .
scan history "$W" git --log-opts=--all mirror.git
scan text "$W" dir text
scan logs "$W" dir logs
"$PY" -I "$AUD" paths "$W/mirror.git" > "$OUT/paths.txt" || { finish error "path pass failed"; }

"$PY" -I "$AUD" verdict "$OUT" "$HERE/audit-accept.txt"
rc=$?

case $rc in
  0) finish pass ;;
  3) finish fail "blocking findings above; full list in the artifact's audit-report.json" ;;
  *) finish error "verdict failed" ;;
esac
