#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/prov.sh kat|secrets: the prov-kat and prov-secrets checks of ss 8's OpenSSL provider (design
# 1829, "Testing approach"; plan 8.A). Subaya host lane, no hardware: the provider runs on ss 6's
# fake card, under OpenSSL 3.5.10 built here.
#   kat      every NIST case, 1,000 chains and the hybrid through EVP, for the provider and for its
#            liboqs twin; each row of the failure table under both policies; slotshield.so holds no
#            liboqs code, exports one symbol, and refuses its work without a card; slotshield-provcheck
#   secrets  seeds and keys searched for in freed memory, logs and counters; threads and forks; then
#            threads, forks and the failure table again under ASan and UBSan
# PROV_DEPS, if set, is a directory prov-deps.sh has already filled.
# Ends with one line: REPO_CHECK name=prov-<mode> result=pass|fail|error
set -u
MODE=$1
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
P=$ROOT/sw/provider
out() { echo "REPO_CHECK name=prov-$MODE result=$1${2:+ detail=$2}"; }
case $MODE in kat) OQS=oqs ;; secrets) OQS= ;; *) out error "usage: prov.sh kat|secrets"; exit 1 ;; esac
W=$(mktemp -d "${TMPDIR:-/tmp}/prov.XXXXXX") || { out error "mktemp failed"; exit 1; }
trap 'rm -rf "$W"' EXIT
CC=$(command -v cc || command -v gcc || true)
[ -n "$CC" ] || { out error "no C compiler on the host image"; exit 1; }
export CC
if [ -z "${PROV_DEPS:-}" ]; then
  PROV_DEPS=$W
  # shellcheck disable=SC2086
  sh "$ROOT/ci/host/prov-deps.sh" "$W" $OQS || { out error "OpenSSL or liboqs"; exit 1; }
fi
OPENSSL_DIR=$PROV_DEPS/ossl
LD_LIBRARY_PATH=$OPENSSL_DIR
export OPENSSL_DIR LD_LIBRARY_PATH
python3 -I "$P/gen_selftest.py" --check || { out fail "ss_prov_selftest.h is stale"; exit 1; }

build() { # build <directory> <sanitizer flags>
  SS_OUT=$W/$1 SS_SAN=$2 sh "$P/build.sh" test || { out fail "sw/provider doesn't build cleanly"; exit 1; }
}
# run <directory> <mode> <module> <provider name>: one test program, in the background
run() {
  D=$W/$1/s-$2-$4
  mkdir "$D"
  (
    timeout 600 "$W/$1/ss-prov-test" "$2" "$W/$1/$3" "$4" "$ROOT/verif/kat/vectors" "$D" > "$D/log" 2>&1
    echo "exit $?" >> "$D/log"
  ) &
  RUNS="${RUNS:-} $1:$2:$3:$4"
}
judge() { # wait for every run; any that didn't pass fails the check
  wait
  BAD=
  for x in $RUNS; do
    b=${x%%:*}; x=${x#*:}; m=${x%%:*}; x=${x#*:}; so=${x%%:*}; n=${x#*:}
    D=$W/$b/s-$m-$n
    echo "$b/$so: $(grep '^PROV_RESULT' "$D/log" || echo 'no result line')"
    if [ "$(tail -n 1 "$D/log")" = "exit 0" ] && grep -q "^PROV_RESULT mode=$m provider=$n .*errors=0\$" "$D/log"; then
      "$W/$b/slotshield-provstat" "$D/stats" | tr '\n' ' '; echo
      # how late a wait could end, limit 130 ms and bound 145, and at which try: a slow drift shows here
      if [ $m = fault ]; then grep '^late case' "$D/log" || { out fail "no late-retry times"; exit 1; }; fi
    else
      tail -n 60 "$D/log"; BAD="$BAD $b/$so:$m"
    fi
  done
  [ -z "$BAD" ] || { out fail "ss-prov-test:$BAD"; exit 1; }
}

if [ "$MODE" = kat ]; then
  OQS_DIR=$PROV_DEPS/oqs/b
  export OQS_DIR
  build plain ''
  run plain kat fake/slotshield.so slotshield
  run plain kat slotshield_swref.so slotshield_swref
  run plain fault fake/slotshield.so slotshield
  run plain nocard slotshield.so slotshield
  judge
  nm "$W/plain/slotshield.so" > "$W/nm"
  nm "$W/plain/slotshield_swref.so" > "$W/nm-swref"
  if grep -iq 'oqs' "$W/nm"; then out fail "slotshield.so holds liboqs code"; exit 1; fi
  grep -iq 'oqs' "$W/nm-swref" || { out fail "the search for liboqs symbols can't find any"; exit 1; }
  X=$(nm -D --defined-only "$W/plain/slotshield.so" | awk '{print $NF}')
  [ "$X" = OSSL_provider_init ] || { out fail "slotshield.so exports: $X"; exit 1; }
  echo "slotshield.so: no liboqs symbols, exports only OSSL_provider_init"
  # slotshield-provcheck with the example configuration, under both policies: only a provider that
  # would do its job may pass. chk <ok|FAIL> <what> <policy> <module> [setting]
  echo "not a module" > "$W/text.so"
  chk() {
    sed "s|/path/to/slotshield.so|$4|; s|/path/to/slotshield.stats|$W/chk.stats|; s|^on_card_failure = fail |on_card_failure = $3 |; s|^slot_wait_ms = 50|slot_wait_ms = ${5:-50}|" \
      "$P/conf/openssl-card.cnf" > "$W/chk.cnf"
    OPENSSL_CONF=${CONF:-$W/chk.cnf} "$W/plain/slotshield-provcheck" > "$W/chk.out" 2> "$W/chk.err"
    r=$?
    echo "$3, $2: $(cat "$W/chk.out")"
    { [ "$1" = ok ] && [ $r = 0 ]; } || { [ "$1" = FAIL ] && [ $r = 1 ]; } && return
    cat "$W/chk.err"
    out fail "provcheck: $3, $2: exit $r"
    exit 1
  }
  for pol in fail software; do
    chk ok "a working card" $pol "$W/plain/fake/slotshield.so"
    if [ $pol = software ]; then want=ok; else want=FAIL; fi
    chk $want "no card" $pol "$W/plain/slotshield.so"
    chk FAIL "a bad setting" $pol "$W/plain/fake/slotshield.so" 0
    chk FAIL "no module file" $pol "$W/none.so"
    chk FAIL "the path of something else" $pol "$W/text.so"
    CONF=$W/none.cnf
    chk FAIL "no configuration file" $pol "$W/plain/fake/slotshield.so"
    CONF=
  done
else
  build plain ''
  build asan '-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer'
  run plain secrets fake/slotshield.so slotshield
  run plain procs fake/slotshield.so slotshield
  run asan procs fake/slotshield.so slotshield
  run asan fault fake/slotshield.so slotshield
  judge
fi
out pass
