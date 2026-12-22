#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# ci/lib/toml_test.sh: local test of ci/lib/toml.sh (pure shell; no Subaya).
# Run: sh ci/lib/toml_test.sh  -> prints "toml.sh: ok" and exits 0.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
. "$here/toml.sh"
t=$(mktemp)
trap 'rm -f "$t"' EXIT
cat > "$t" <<'EOF'
# a comment
[job."a-one"]
lane     = "sim"
sets     = ["pr", "manual"]
timeout  = "15m"
plusargs = ["+test=count"]

[job."b.two"]
lane = "libero"
  # indented comment
path = "fpga/smoke"
empty = []
EOF
fail() { printf 'toml.sh: FAIL: %s\n' "$*" >&2; exit 1; }
[ "$(toml_jobs "$t" | tr '\n' ' ')" = "a-one b.two " ] || fail "toml_jobs"
[ "$(toml_get "$t" a-one lane)" = "sim" ] || fail "string"
[ "$(toml_get "$t" a-one sets | tr '\n' ' ')" = "pr manual " ] || fail "array"
[ "$(toml_get "$t" a-one plusargs)" = "+test=count" ] || fail "one-item array"
[ "$(toml_get "$t" b.two lane)" = "libero" ] || fail "second job, dotted name"
[ "$(toml_get "$t" b.two path)" = "fpga/smoke" ] || fail "key after comment"
[ -z "$(toml_get "$t" b.two empty)" ] || fail "empty array"
if toml_get "$t" a-one path >/dev/null; then fail "missing key must exit 1"; fi
if toml_get "$t" nope lane >/dev/null; then fail "missing job must exit 1"; fi
if toml_get "$t" a-one lan >/dev/null; then fail "key prefix must not match"; fi
printf 'toml.sh: ok\n'
