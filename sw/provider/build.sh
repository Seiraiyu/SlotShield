#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# build.sh: build the OpenSSL provider and its tests (plan 8.A) into sw/provider/out/ (or SS_OUT).
#   sh sw/provider/build.sh [test]
# Always: slotshield.so (the card, through the driver), slotshield-provstat, slotshield-provcheck,
# ss-tlsload, the TLS load client, and ss-kemcost, which measures what an encapsulation costs the CPU.
# With OQS_DIR (a liboqs build tree): slotshield_swref.so, the software twin, and ss-kemraw, which times
# the same liboqs without OpenSSL or our provider around it.
# With "test": fake/slotshield.so (the same provider on the card fake), ss-prov-test and ss-fakectl, and
# with OQS_DIR ss-oqs-interop. SS_LDFLAGS adds linker flags to the programs (an rpath).
# OPENSSL_DIR is an OpenSSL 3.5 source tree with its libraries built in it; without it, the system's
# headers and libcrypto. CC picks the compiler, SS_SAN adds flags (a sanitizer) to our own files.
set -eu
D=$(cd "$(dirname "$0")" && pwd)
R=$(cd "$D/../.." && pwd)
O=${SS_OUT:-$D/out}
CC=${CC:-cc}
mkdir -p "$O/obj" "$O/fake"
STRICT="-std=c11 -D_GNU_SOURCE -O2 -fPIC -Wall -Wextra -Werror ${SS_SAN:-}"
INC="-I$D -I$R/sw/lib -I$R/sw/include"
OSSL_INC=${OPENSSL_DIR:+-I$OPENSSL_DIR/include}
OSSL_LIB="${OPENSSL_DIR:+-L$OPENSSL_DIR} -lcrypto"
MOD="-shared -Wl,-z,defs -Wl,--version-script=$D/provider.map ${SS_SAN:-}"
cc_o() { # cc_o <object> <source> [more flags]
  o=$1; s=$2; shift 2
  # shellcheck disable=SC2086
  $CC $STRICT $INC $OSSL_INC "$@" -c -o "$O/obj/$o" "$s"
}
objs() { for x in "$@"; do printf '%s ' "$O/obj/$x"; done; }

for f in ss_prov_stats ss_prov_keymgmt ss_prov_kem ss_prov_soft ss_prov_card ss_prov_open ss_prov; do
  cc_o $f.o "$D/$f.c"
done
cc_o ss_lib.o "$R/sw/lib/ss_lib.c"
cc_o ss_mlkem768.o "$R/sw/lib/ss_mlkem768.c"
CORE=$(objs ss_prov_stats.o ss_prov_keymgmt.o ss_prov_kem.o ss_prov_soft.o)
CARD="$CORE $(objs ss_prov.o ss_prov_card.o ss_lib.o ss_mlkem768.o)"
# shellcheck disable=SC2086
{
  $CC $MOD -o "$O/slotshield.so" $CARD "$O/obj/ss_prov_open.o" $OSSL_LIB -lpthread
  $CC $STRICT $INC -o "$O/slotshield-provstat" "$D/slotshield_provstat.c" "$O/obj/ss_prov_stats.o"
  $CC $STRICT $INC $OSSL_INC -o "$O/slotshield-provcheck" "$D/slotshield_provcheck.c" ${SS_LDFLAGS:-} $OSSL_LIB
  $CC $STRICT $INC $OSSL_INC -o "$O/ss-tlsload" "$D/tools/ss_tlsload.c" ${SS_LDFLAGS:-} ${OPENSSL_DIR:+-L$OPENSSL_DIR} -lssl -lcrypto
  $CC $STRICT $INC $OSSL_INC -o "$O/ss-kemcost" "$D/tools/ss_kemcost.c" ${SS_LDFLAGS:-} $OSSL_LIB
}
echo "build.sh: built slotshield.so, its two tools, ss-tlsload and ss-kemcost with $CC"

if [ -n "${OQS_DIR:-}" ]; then
  cc_o ss_prov_swref_main.o "$D/ss_prov.c" -DSS_PROV_NAME='"slotshield_swref"'
  cc_o ss_prov_swref.o "$D/ss_prov_swref.c" -DSS_PROV_NAME='"slotshield_swref"' "-I$OQS_DIR/include"
  # shellcheck disable=SC2086
  $CC $MOD -o "$O/slotshield_swref.so" $CORE $(objs ss_prov_swref_main.o ss_prov_swref.o) \
    "$OQS_DIR/lib/liboqs.a" $OSSL_LIB -lpthread
  # shellcheck disable=SC2086
  $CC $STRICT "-I$OQS_DIR/include" -o "$O/ss-kemraw" "$D/tools/ss_kemraw.c" "$OQS_DIR/lib/liboqs.a" -lpthread \
    -Wl,--wrap=PQCP_MLKEM_NATIVE_MLKEM768_X86_64_enc_derand_oqs -Wl,--wrap=PQCP_MLKEM_NATIVE_MLKEM768_C_enc_derand_oqs
  echo "build.sh: built slotshield_swref.so and ss-kemraw"
fi

if [ "${1:-}" = test ]; then
  FI="-I$D/test -I$R/sw/lib/test -I$R/sw/lib/tools -I$R/sw/driver -I$R/sw/bench -I$R/verif/golden -I$R/verif/mlkem/prog"
  for f in ss_mlkem ss_fips202; do # ss 1's golden model: built without our -Werror, as in sw/lib
    # shellcheck disable=SC2086
    $CC -std=c11 -O2 -fPIC ${SS_SAN:-} -c -o "$O/obj/$f.o" "$R/verif/golden/$f.c"
  done
  for f in verif/mlkem/prog/ss_mlkem_prog_exec sw/driver/ss_ring sw/bench/ssdma sw/bench/ssdma_fake \
           sw/lib/test/ss_fake sw/provider/test/ss_prov_open_fake sw/lib/tools/ss_vectors; do
    # shellcheck disable=SC2086
    cc_o "${f##*/}.o" "$R/$f.c" $FI
  done
  FAKE=$(objs ss_prov_open_fake.o ss_fake.o ss_ring.o ssdma_fake.o ssdma.o ss_mlkem_prog_exec.o ss_mlkem.o ss_fips202.o)
  # shellcheck disable=SC2086
  {
    $CC $MOD -o "$O/fake/slotshield.so" $CARD $FAKE $OSSL_LIB -lpthread
    $CC $STRICT $INC $OSSL_INC $FI -o "$O/ss-fakectl" "$D/test/ss_fakectl.c" $FAKE $(objs ss_lib.o ss_mlkem768.o) -lpthread
    $CC $STRICT $INC $OSSL_INC $FI -rdynamic -o "$O/ss-prov-test" "$D/test/ss_prov_test.c" \
      $(objs ss_prov_stats.o ss_vectors.o ss_mlkem.o ss_fips202.o) ${SS_LDFLAGS:-} $OSSL_LIB -lpthread
  }
  if [ -n "${OQS_DIR:-}" ]; then
    # shellcheck disable=SC2086
    $CC $STRICT $INC $OSSL_INC "-I$OQS_DIR/include" -o "$O/ss-oqs-interop" "$D/test/ss_oqs_interop.c" "$OQS_DIR/lib/liboqs.a" $OSSL_LIB
  fi
  echo "build.sh: built fake/slotshield.so, ss-prov-test and ss-fakectl"
fi
