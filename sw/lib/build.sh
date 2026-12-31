#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# build.sh: build sw/lib and its tests with the host's C compiler (plan 6.A).
#   sh sw/lib/build.sh      writes into sw/lib/out/
# CC picks the compiler (default cc). Our files get -Werror; the golden model (ss 1's verification
# C) is built without it, as mlkem-prog does. Used by ci/host/sw-build.sh and, in plan 6.C, on bc2.
set -eu
D=$(cd "$(dirname "$0")" && pwd)
R=$(cd "$D/../.." && pwd)
O=$D/out
CC=${CC:-cc}
mkdir -p "$O"
STRICT="-std=c11 -D_DEFAULT_SOURCE -O2 -Wall -Wextra -Werror"
INC="-I$D -I$D/test -I$D/tools -I$R/sw/include -I$R/sw/driver -I$R/sw/bench -I$R/verif/golden -I$R/verif/mlkem/prog"
# shellcheck disable=SC2086
{
  $CC -std=c11 -O2 -c -o "$O/ss_mlkem.o" "$R/verif/golden/ss_mlkem.c"
  $CC -std=c11 -O2 -c -o "$O/ss_fips202.o" "$R/verif/golden/ss_fips202.c"
  $CC $STRICT $INC -c -o "$O/ss_mlkem_prog_exec.o" "$R/verif/mlkem/prog/ss_mlkem_prog_exec.c"
  $CC $STRICT $INC -c -o "$O/ss_ring.o" "$R/sw/driver/ss_ring.c"
  $CC $STRICT $INC -c -o "$O/ssdma.o" "$R/sw/bench/ssdma.c"
  $CC $STRICT $INC -c -o "$O/ssdma_fake.o" "$R/sw/bench/ssdma_fake.c"
  $CC $STRICT $INC -c -o "$O/ss_fake.o" "$D/test/ss_fake.c"
  $CC $STRICT -fPIC $INC -c -o "$O/ss_lib.o" "$D/ss_lib.c"
  $CC $STRICT -fPIC $INC -c -o "$O/ss_mlkem768.o" "$D/ss_mlkem768.c"
  $CC $STRICT $INC -c -o "$O/ss_vectors.o" "$D/tools/ss_vectors.c"
  $CC $STRICT $INC -c -o "$O/ss_checks.o" "$D/tools/ss_checks.c"
  $CC $STRICT $INC -c -o "$O/ss_traffic.o" "$D/tools/ss_traffic.c"
  $CC $STRICT $INC -c -o "$O/ss_ct_stats.o" "$D/tools/ss_ct_stats.c"
  $CC $STRICT $INC -c -o "$O/ss_ct.o" "$D/tools/ss_ct.c"
}
# The library: its own two objects only (no fake, no golden model)
ar rcs "$O/libslotshield.a" "$O/ss_lib.o" "$O/ss_mlkem768.o"
$CC -shared -o "$O/libslotshield.so" "$O/ss_lib.o" "$O/ss_mlkem768.o"
FAKE="$O/ss_fake.o $O/ss_ring.o $O/ssdma_fake.o $O/ssdma.o $O/ss_mlkem_prog_exec.o $O/ss_mlkem.o $O/ss_fips202.o $O/ss_lib.o"
TOOLS="$O/ss_checks.o $O/ss_vectors.o $O/ss_ct.o $O/ss_ct_stats.o"
# shellcheck disable=SC2086
$CC $STRICT $INC -o "$O/ss-ring-test" "$D/test/ss_ring_test.c" $FAKE
echo "build.sh: built ss-ring-test with $CC"
# shellcheck disable=SC2086
$CC $STRICT $INC -o "$O/ss-lib-test" "$D/test/ss_lib_test.c" "$O/ss_traffic.o" $TOOLS $FAKE "$O/libslotshield.a" -lm
echo "build.sh: built ss-lib-test with $CC"
# shellcheck disable=SC2086
$CC $STRICT $INC -o "$O/ss-ct-test" "$D/test/ss_ct_test.c" $TOOLS $FAKE "$O/libslotshield.a" -lm
echo "build.sh: built ss-ct-test with $CC"
$CC $STRICT $INC -o "$O/ss-ct-study" "$D/tools/ss_ct_study.c" "$O/ss_ct_stats.o" -lm
echo "build.sh: built ss-ct-study with $CC"
# shellcheck disable=SC2086
$CC $STRICT $INC -o "$O/slotshield-tool" "$D/tools/slotshield_tool.c" "$O/ss_traffic.o" $TOOLS $FAKE "$O/libslotshield.a" -lm
echo "build.sh: built slotshield-tool with $CC"
