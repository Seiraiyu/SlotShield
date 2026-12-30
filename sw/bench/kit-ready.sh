#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# kit-ready.sh: may a kit run start? Reads a preflight run's log on stdin (plan 5.D, "The load rule").
#   sh sw/bench/kit-ready.sh < preflight.log
# The log must be fresh, from a preflight just before the run: nothing here can tell an old one.
# The bench host is shared. If its memory runs out while the kit is programmed, the kernel could kill the
# programmer and leave a half-written device. A stalled page read could hold the tool past its deadline.
# The limits are judgement, not measured. A figure that is missing, repeated or unreadable refuses.
# Last line: KIT_READY result=pass|fail and the figures. Exit 0 only for pass.
tr -d '\r' | awk '
function put(k, v) { n[k]++; f[k] = v }
function val(s, name,   i, a, c, m, v, k) { # the value of name= in a pressure line, or "bad"
  m = split(s, a, " ")
  for (i = 1; i <= m; i++) if (split(a[i], c, "=") == 2 && c[1] == name) { v = c[2]; k++ }
  return k == 1 ? v : "bad"
}
function chk(k, lim, floor) {
  out = out " " k "=" (n[k] ? f[k] : "none")
  if (n[k] != 1 || f[k] !~ /^[0-9]+(\.[0-9]+)?$/) { ok = 0; return }
  if (floor ? f[k] + 0 < lim : f[k] + 0 > lim) ok = 0
}
/^\/proc\/pressure\/cpu:some / { put("cpu_some_avg60", val($0, "avg60")) }
/^\/proc\/pressure\/memory:full / { put("mem_full_avg60", val($0, "avg60")); put("mem_full_avg300", val($0, "avg300")) }
/^\/proc\/pressure\/io:full / { put("io_full_avg60", val($0, "avg60")) }
/^MemAvailable:/ { put("mem_avail_kib", $3 == "kB" ? $2 : "bad") }
/^KIT_PRE result=/ { put("preflight", $2 == "result=pass" ? 1 : 0) }
END {
  ok = 1
  chk("preflight", 1, 1)
  chk("cpu_some_avg60", 20, 0)
  chk("mem_full_avg60", 1, 0)
  chk("mem_full_avg300", 5, 0)
  chk("io_full_avg60", 20, 0)
  chk("mem_avail_kib", 4194304, 1)
  print "KIT_READY result=" (ok ? "pass" : "fail") out
  exit !ok
}'
