#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/tls-probe.sh: what ss 8's design needs to know about the CPU side of a TLS 1.3 handshake,
# and what the host lane has for building OpenSSL and liboqs. Changes nothing. Builds both, unmodified,
# side by side, then times each operation for 1 s on one core of whatever machine the lane gives us:
# indicative figures for the design, never a result (ss 9 measures on bc2).
# It passes whenever it ran: REPO_CHECK name=tls-probe result=pass.
set -u
W=$(mktemp -d "${TMPDIR:-/tmp}/tls-probe.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT
fail() { echo "REPO_CHECK name=tls-probe result=error detail=$1"; exit 1; }
grep -m1 'model name' /proc/cpuinfo; echo "nproc: $(nproc)"
grep -m1 '^flags' /proc/cpuinfo | tr ' ' '\n' | grep -E '^(avx2|avx512f|avx512ifma|avx_ifma|bmi2|adx|sha_ni|vaes)$' | tr '\n' ' '; echo
for t in cc make perl cmake ninja uv nginx go; do echo "tool $t: $(command -v $t || echo missing)"; done
J=$(( ($(nproc) + 1) / 2 ))
get() { mkdir -p "$W/$1" && curl -fsSL "$2" | tar xz -C "$W/$1" --strip-components=1; }
(
  get ossl https://github.com/openssl/openssl/releases/download/openssl-3.5.10/openssl-3.5.10.tar.gz \
    && cd "$W/ossl" && ./Configure linux-x86_64 no-docs no-tests enable-ec_nistp_64_gcc_128 && make -j"$J"
) > "$W/ossl.log" 2>&1 &
P1=$!
(
  get oqs https://github.com/open-quantum-safe/liboqs/archive/refs/tags/0.17.0.tar.gz \
    && uv tool install -q cmake && PATH="$(uv tool dir --bin):$PATH" \
    && cmake -S "$W/oqs" -B "$W/oqs/b" -G 'Unix Makefiles' -DCMAKE_BUILD_TYPE=Release -DOQS_USE_OPENSSL=OFF \
         -DOQS_MINIMAL_BUILD=KEM_ml_kem_768 && cmake --build "$W/oqs/b" -j"$J"
) > "$W/oqs.log" 2>&1 &
P2=$!
wait $P1; R1=$?; echo "built OpenSSL 3.5.10: $R1"
wait $P2; R2=$?; echo "built liboqs 0.17.0: $R2"
[ $R1 = 0 ] || { tail -n 30 "$W/ossl.log"; fail openssl; }
[ $R2 = 0 ] || tail -n 30 "$W/oqs.log"
LD_LIBRARY_PATH=$W/ossl; export LD_LIBRARY_PATH
"$W/ossl/apps/openssl" version
"$W/ossl/apps/openssl" speed -seconds 1 ecdsap256 ecdsap384 rsa3072 ecdhx25519 ML-KEM-768 X25519MLKEM768 2>&1 | tail -n 25
[ $R2 = 0 ] && "$W/oqs/b/tests/speed_kem" -d 1 ML-KEM-768 2>&1 | tail -n 12
echo "REPO_CHECK name=tls-probe result=pass"
