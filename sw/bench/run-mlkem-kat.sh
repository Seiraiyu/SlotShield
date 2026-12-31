#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# run-mlkem-kat.sh: the ss 5 bench script (design 1738, "On the kit"; plans 5.C and 5.D). Subaya runs
# it on bc2, from the repo at the build's commit:
#   suya hw run --runner polarfire-bench-1 --board splash-a --build <mlkem-image build> \
#     [--program splash-a] --script-source repo --script 'sh sw/bench/run-mlkem-kat.sh <mode> [chains] [seed]' \
#     --capture 'out/*' --script-timeout 3600 --wait
# Modes: enum (rescan, bind, link 5GT/s x4, BAR0, ID SSPC v3), then ssmlkem-kat's nist, chains
# [default 100000 chains, seed 1], red, or all, or resets (soft resets with a job in the card, default
# 1000 rounds of eight; never retry it after a failure: program the card again). No mode may cause a DMAR fault, red included: its bad
# jobs are the engine's to refuse, not the IOMMU's. Everything else, the verdict line
# SSBENCH_RESULT and the captures in out/, is bench-lib.sh's; the tool's output is
# out/ssmlkem-<mode>.txt. Its test is run-mlkem-kat_test.sh.
set -u
MODE=${1:-all}
TOOL=ssmlkem-kat
LOOP=${SSBENCH_LOOP:-sw/bench/ssmlkem-kat}
BUILD=${SSBENCH_BUILD:-sh sw/bench/build-kat.sh}
N=100000
[ "$MODE" = resets ] && N=1000
ARGS="--chains ${2:-$N} --seed ${3:-1}"
CAP=ssmlkem
WANT_DMAR=no
. "$(dirname "$0")/bench-lib.sh"

case $MODE in
  enum)
    enum
    finish 0
    ;;
  nist | chains | red | resets | all)
    enum
    rc=0
    loop "$MODE" || rc=$?
    # A run that did less than it should have isn't a pass, though it found no error
    case $MODE in
      nist) want=167 ;;
      red) want=4 ;; # a good keygen, two bad jobs, a good keygen
      chains) want=$((${2:-$N} * 4)) ;; # keygen, encaps, decaps, and decaps of a changed ciphertext
      resets) want=$((${2:-$N} * 32)) ;;
      *) want= ;;
    esac
    if [ "$rc" = 0 ] && [ -n "$want" ] && ! grep -qE "^SSMLKEM_RESULT mode=$MODE .* cases=$want .*errors=0( |\$)" "out/$CAP-$MODE.txt"; then
      add "cases_wanted=$want"
      rc=1
    fi
    finish "$rc"
    ;;
  *)
    echo "usage: run-mlkem-kat.sh enum|nist|chains|red|resets|all [chains] [seed]"
    exit 2
    ;;
esac
