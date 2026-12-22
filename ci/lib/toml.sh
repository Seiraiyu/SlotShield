# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# ci/lib/toml.sh: read SlotShield's job files (ci/jobs.toml and its side files).
# Sourced by ci/run. The format is a one-line-per-key TOML subset:
#   [job."<name>"] headers; key = "string"; key = ["a", "b"] on one line;
#   full-line # comments; blank lines.
# Not supported: commas or '#' inside strings, multi-line arrays, nested tables.
# It knows nothing about lanes: a new lane's keys are read with toml_get as they are.

# toml_jobs FILE: every job name, in file order.
toml_jobs() {
  awk '/^\[job\."[^"]+"\][ \t]*$/ { j = $0; sub(/^\[job\."/, "", j); sub(/"\][ \t]*$/, "", j); print j }' "$1"
}

# toml_get FILE JOB KEY: the value; an array prints one item per line.
# Exit status 1 when the job or the key is absent.
toml_get() {
  awk -v want_job="$2" -v want_key="$3" '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    /^[ \t]*#/ || /^[ \t]*$/ { next }
    /^\[job\."[^"]+"\][ \t]*$/ { cur = $0; sub(/^\[job\."/, "", cur); sub(/"\][ \t]*$/, "", cur); next }
    /^\[/ { cur = ""; next }
    cur == want_job {
      eq = index($0, "="); if (!eq) next
      if (trim(substr($0, 1, eq - 1)) != want_key) next
      v = trim(substr($0, eq + 1))
      if (substr(v, 1, 1) == "[") {
        sub(/\][^]]*$/, "", v); v = substr(v, 2)
        n = split(v, parts, ",")
        for (i = 1; i <= n; i++) { p = trim(parts[i]); if (p == "") continue; gsub(/^"|"$/, "", p); print p }
      } else if (substr(v, 1, 1) == "\"") {
        v = substr(v, 2); sub(/".*$/, "", v); print v
      } else {
        sub(/[ \t]+#.*$/, "", v); print v
      }
      found = 1; exit
    }
    END { exit (found ? 0 : 1) }' "$1"
}
