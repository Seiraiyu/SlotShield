#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/prov-mutants.sh: can the provider's tests fail? (plan 8.A). Each line below breaks one rule
# of design 1829 in a copy of the tree, and the named ss-prov-test mode has to report an error with
# that wording. Subaya host lane, manual set. PROV_DEPS as in prov.sh.
# Ends with one line: REPO_CHECK name=prov-mutants result=pass|fail|error
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
out() { echo "REPO_CHECK name=prov-mutants result=$1${2:+ detail=$2}"; }
W=$(mktemp -d "${TMPDIR:-/tmp}/mut.XXXXXX") || { out error "mktemp failed"; exit 1; }
trap 'rm -rf "$W"' EXIT
if [ -z "${PROV_DEPS:-}" ]; then
  PROV_DEPS=$W
  sh "$ROOT/ci/host/prov-deps.sh" "$W" || { out error "OpenSSL"; exit 1; }
fi
OPENSSL_DIR=$PROV_DEPS/ossl
LD_LIBRARY_PATH=$OPENSSL_DIR
export OPENSSL_DIR LD_LIBRARY_PATH

# mutant <name> <mode> <file in sw/provider> <sed expression> <what the test must say>
mutant() {
  M=$W/$1
  mkdir "$M" "$M/s"
  cp -r "$ROOT/sw" "$ROOT/verif" "$M/"
  sed -i "$4" "$M/sw/provider/$3"
  if cmp -s "$ROOT/sw/provider/$3" "$M/sw/provider/$3"; then echo "BAD  $1: the edit changed nothing"; return; fi
  if ! SS_OUT=$M/out sh "$M/sw/provider/build.sh" test > "$M/log" 2>&1; then
    echo "BAD  $1: doesn't build"; tail -n 5 "$M/log"; return
  fi
  timeout 300 "$M/out/ss-prov-test" "$2" "$M/out/fake/slotshield.so" slotshield "$ROOT/verif/kat/vectors" "$M/s" > "$M/log" 2>&1
  if grep -q '^PROV_RESULT .*errors=[1-9]' "$M/log" && grep -qF "CHECK FAILED $5" "$M/log"; then
    echo "ok   $1: $(grep -m1 -F "CHECK FAILED $5" "$M/log")"
  else
    echo "BAD  $1: not caught as expected"; grep -m5 'CHECK FAILED\|PROV_RESULT' "$M/log"
  fi
}
{
  mutant dk-not-wiped secrets ss_prov_keymgmt.c 's/OPENSSL_secure_clear_free(k->dk, SS_DK_BYTES)/OPENSSL_secure_free(k->dk)/' \
    "no secret in freed memory" &
  mutant m-logged secrets ss_prov_kem.c 's|^  o.a = c->k->ek;|&\n  ss_prov_log("m = %02x%02x%02x%02x%02x%02x%02x%02x", c->m[0], c->m[1], c->m[2], c->m[3], c->m[4], c->m[5], c->m[6], c->m[7]);|' \
    "no secret in the log or the counters" &
  mutant load-marks-down fault ss_prov_card.c 's|^    } else if (rc == -EBUSY) {.*|&\n      mark_down(p, rc, seen);|' \
    "counted busy after slot_wait_ms, not down" &
  mutant bad-key-to-software fault ss_prov_card.c 's/r == SS_BE_FAIL \&\& p->software/r != SS_BE_OK \&\& p->software/' \
    "never retried, never sent to software" &
  mutant fork-keeps-context procs ss_prov_card.c '/t->pid != getpid()/d' \
    "each child, and its thread, opened its own; the parent kept its own" &
  mutant stale-context procs ss_prov_card.c '/t->outage != outage/d' \
    "a thread with an old context checks a returning card first" &
  mutant slow-check-marks-down fault ss_prov_card.c 's/      if (!load) mark_down(p, err, outage);/      mark_down(p, err, outage);/' \
    "slow calls in a row: the policy, never down" &
  mutant every-thread-retries procs ss_prov_card.c 's/    again = now_ns() + DOWN_NS;/    again = down;/' \
    "one thread tries the card again, not each of them" &
  mutant looks-twice procs ss_prov_card.c 's/    if (!(t->c = open_checked(p, b, &err, &load))) {/    if (!(t->c = open_checked(p, b, \&err, \&load)) \&\& !(t->c = open_checked(p, b, \&err, \&load))) {/' \
    "and none looks for a new card more than once" &
  mutant lock-kept procs ss_prov_stats.c '/flock(fd, LOCK_UN)/d' \
    "another program loads the provider while this one runs" &
  mutant tries-with-no-time-left fault ss_prov_card.c 's/return now_ns() + RING_NS + PROBE_NS <= b->end;/return b->end != 0;/' \
    "and no wait may end after 130 ms" &
  wait
} | tee "$W/all"
[ "$(grep -c '^ok ' "$W/all")" = 11 ] || { out fail "a mutant got through"; exit 1; }
out pass
