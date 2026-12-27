#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# build.sh: build the ss 4 bench tool and its unit tests with the host's C compiler.
#   sh sw/bench/build.sh      writes sw/bench/ssdma-test and sw/bench/ssdma-loop
# CC picks the compiler (default cc). -Werror: a warning is a failed build. Used by
# ci/host/bench-build.sh (Subaya's host lane) and run-loopback.sh (bc2, before a bench run).
set -eu
D=$(cd "$(dirname "$0")" && pwd)
CC=${CC:-cc}
FLAGS="-std=c11 -O2 -Wall -Wextra -Werror -I$D/../include"
# shellcheck disable=SC2086
$CC $FLAGS -o "$D/ssdma-test" "$D/ssdma_test.c" "$D/ssdma.c" "$D/ssdma_fake.c"
echo "build.sh: built ssdma-test with $CC"
# shellcheck disable=SC2086
$CC $FLAGS -o "$D/ssdma-loop" "$D/ssdma_loop.c" "$D/ssdma.c" "$D/ssdma_fake.c" "$D/ssdma_vfio.c"
echo "build.sh: built ssdma-loop with $CC"
