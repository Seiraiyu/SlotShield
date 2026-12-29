#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# build-kat.sh: build ssmlkem-kat and its unit tests with the host's C compiler (plan 5.C).
#   sh sw/bench/build-kat.sh      writes sw/bench/ssmlkem-kat and sw/bench/mlkem-kat-test
# CC picks the compiler (default cc). Our files get -Werror; the golden model (ss 1's verification C)
# is built without it, as sw/lib/build.sh does. Used by ci/host/bench-build.sh and, on bc2, by
# run-mlkem-kat.sh.
set -eu
D=$(cd "$(dirname "$0")" && pwd)
R=$(cd "$D/../.." && pwd)
CC=${CC:-cc}
O=$D/kat-obj
mkdir -p "$O"
STRICT="-std=c11 -D_DEFAULT_SOURCE -O2 -Wall -Wextra -Werror"
INC="-I$D -I$R/sw/include -I$R/sw/lib/tools -I$R/verif/golden -I$R/verif/mlkem/prog"
# shellcheck disable=SC2086
{
  $CC -std=c11 -O2 -c -o "$O/ss_mlkem.o" "$R/verif/golden/ss_mlkem.c"
  $CC -std=c11 -O2 -c -o "$O/ss_fips202.o" "$R/verif/golden/ss_fips202.c"
  $CC $STRICT $INC -c -o "$O/ss_mlkem_prog_exec.o" "$R/verif/mlkem/prog/ss_mlkem_prog_exec.c"
  $CC $STRICT $INC -c -o "$O/ss_vectors.o" "$R/sw/lib/tools/ss_vectors.c"
  $CC $STRICT $INC -c -o "$O/ssdma.o" "$D/ssdma.c"
  $CC $STRICT $INC -c -o "$O/ssdma_fake.o" "$D/ssdma_fake.c"
  $CC $STRICT $INC -c -o "$O/ssdma_vfio.o" "$D/ssdma_vfio.c"
  $CC $STRICT $INC -c -o "$O/mlkem_kat.o" "$D/mlkem_kat.c"
}
OBJ="$O/mlkem_kat.o $O/ssdma.o $O/ssdma_fake.o $O/ss_vectors.o $O/ss_mlkem_prog_exec.o $O/ss_mlkem.o $O/ss_fips202.o"
# shellcheck disable=SC2086
$CC $STRICT $INC -o "$D/mlkem-kat-test" "$D/mlkem_kat_test.c" $OBJ
# shellcheck disable=SC2086
$CC $STRICT $INC -o "$D/ssmlkem-kat" "$D/ssmlkem_kat.c" $OBJ "$O/ssdma_vfio.o"
echo "build-kat.sh: built mlkem-kat-test and ssmlkem-kat with $CC"
