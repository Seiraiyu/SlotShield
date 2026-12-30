#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/prov-deps.sh <directory> [oqs]: fetch and build what ss 8's host jobs link against, unmodified:
# OpenSSL 3.5.10's libraries in <directory>/ossl, and with "oqs" liboqs 0.17.0 (ML-KEM-768 only) in
# <directory>/oqs/b, both at once. Each archive must have the sha256 pinned here (design 1829,
# "Versions and installation"). Each, and cmake (cmake.lock), has a row in THIRD_PARTY.md; none is shipped. Exits 1 on failure.
set -u
W=$1
HERE=$(cd "$(dirname "$0")" && pwd)
J=$(nproc)
get() { # get <name> <sha256> <url>: into $W/<name>, checked before it is unpacked
  mkdir -p "$W/$1" || return 1
  curl -fsSL --proto '=https' --retry 3 -o "$W/$1.tar.gz" "$3" || { echo "fetching $3 failed"; return 1; }
  echo "$2  $W/$1.tar.gz" | sha256sum -c - || return 1
  tar xzf "$W/$1.tar.gz" -C "$W/$1" --strip-components=1
}
ossl() {
  get ossl 809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03 \
    https://github.com/openssl/openssl/releases/download/openssl-3.5.10/openssl-3.5.10.tar.gz || return 1
  cd "$W/ossl" && ./Configure linux-x86_64 no-apps no-docs no-tests enable-ec_nistp_64_gcc_128 && make -j"$J" build_libs
}
oqs() {
  get oqs 1f80061524a1db057e18197492cb5dc7aeea6210d24050fb314e2c94c22e11e7 \
    https://github.com/open-quantum-safe/liboqs/archive/refs/tags/0.17.0.tar.gz || return 1
  uv venv --quiet "$W/cmake" &&
    uv pip install --quiet --python "$W/cmake/bin/python" --require-hashes -r "$HERE/cmake.lock" || return 1
  PATH="$W/cmake/bin:$PATH"
  cmake -S "$W/oqs" -B "$W/oqs/b" -G 'Unix Makefiles' -DCMAKE_BUILD_TYPE=Release -DOQS_USE_OPENSSL=OFF \
    -DOQS_BUILD_ONLY_LIB=ON -DOQS_MINIMAL_BUILD=KEM_ml_kem_768 && cmake --build "$W/oqs/b" -j"$J"
}
ossl > "$W/ossl.log" 2>&1 &
P=$!
R2=0
if [ "${2:-}" = oqs ]; then
  oqs > "$W/oqs.log" 2>&1
  R2=$?
fi
wait $P
R1=$?
[ $R1 = 0 ] || { echo "OpenSSL 3.5.10 didn't build:"; tail -n 30 "$W/ossl.log"; }
[ $R2 = 0 ] || { echo "liboqs 0.17.0 didn't build:"; tail -n 30 "$W/oqs.log"; }
[ $R1 = 0 ] && [ $R2 = 0 ] || exit 1
echo "prov-deps.sh: OpenSSL 3.5.10${2:+ and liboqs 0.17.0} built, checksums as pinned"
