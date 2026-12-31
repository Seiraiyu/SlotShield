#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/prov-deps.sh <directory> [oqs] [nginx] [oqsclient] [go] [haproxy] [openvpn]: fetch and build what ss 8's host jobs
# link against or talk to, unmodified and side by side:
#   always     OpenSSL 3.5.10's libraries in <directory>/ossl
#   oqs        liboqs 0.17.0 (ML-KEM-768 only) in <directory>/oqs/b
#   nginx      nginx 1.30.9 as <directory>/nginx/objs/nginx, and OpenSSL's own `openssl` program
#   oqsclient  the interop client that shares no ML-KEM with us: OpenSSL 3.4.8 in <directory>/ossl34 and
#              oqs-provider 0.12.0 as <directory>/oqsprov/b/lib/oqsprovider.so, on liboqs 0.16.0
#   go         Go 1.27.5's toolchain in <directory>/go
#   haproxy    HAProxy 3.4.11 as <directory>/haproxy/haproxy
#   openvpn    OpenVPN 2.7.10 as <directory>/openvpn/src/openvpn/openvpn, and libcap-ng 1.0, which it needs, as
#              <directory>/capng/lib/libcap-ng.so.0
# Each archive must have the sha256 pinned here (design 1829, "Versions and installation"). Each, and
# cmake (cmake.lock), has a row in THIRD_PARTY.md; none is shipped. nginx, `openssl`, HAProxy and
# OpenVPN look for their libraries in ../lib beside themselves (ci/host/tls-stack.sh lays them out so). Exits 1 on failure.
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
has() { case " $WANT " in *" $1 "*) return 0 ;; esac; return 1; }
venv() { # cmake from PyPI, by hash
  uv venv --quiet "$W/cmake" &&
    uv pip install --quiet --python "$W/cmake/bin/python" --require-hashes -r "$HERE/cmake.lock"
}
ossl() {
  get ossl 809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03 \
    https://github.com/openssl/openssl/releases/download/openssl-3.5.10/openssl-3.5.10.tar.gz || return 1
  cd "$W/ossl" || return 1
  # only the shared libraries, and `openssl` for nginx's jobs: building the static ones too takes twice as long
  # shellcheck disable=SC2016 # make and the linker expand $ORIGIN
  if has nginx; then set -- apps/openssl '-Wl,-rpath,\$$ORIGIN/../lib'; else set -- '' no-apps; fi
  # shellcheck disable=SC2086
  ./Configure linux-x86_64 no-docs no-tests enable-ec_nistp_64_gcc_128 "$2" && make -j"$J" build_generated &&
    make -j"$J" libcrypto.so libssl.so $1
}
nginx() { # after ossl: it links OpenSSL's libraries
  get nginx ac9d2bdee6da1f98e12eedf25775048dab2ca2253a4979f54f0402eaaf414039 \
    https://nginx.org/download/nginx-1.30.9.tar.gz || return 1
  cd "$W/nginx" || return 1
  echo "nginx 1.30.9 source tree: $(find . -type f | LC_ALL=C sort | xargs sha256sum | sha256sum | cut -d' ' -f1)"
  # LD_RUN_PATH, not an option: nginx puts its options in a C string, which $ORIGIN's escaping breaks
  ./configure --with-http_ssl_module --without-http_rewrite_module --without-http_gzip_module \
    --with-cc-opt="-I$W/ossl/include" --with-ld-opt="-L$W/ossl" &&
    LD_RUN_PATH='$ORIGIN/../lib' make -j"$J"
}
haproxy() { # after ossl. No PCRE, zlib, Lua or system libcrypt: nothing here needs them
  get haproxy 1aa2b702e4a8a9ee59840cfc93ee267df0184b8d8405807c54795ef91972efb7 \
    https://www.haproxy.org/download/3.4/src/haproxy-3.4.11.tar.gz || return 1
  cd "$W/haproxy" || return 1
  echo "HAProxy 3.4.11 source tree: $(find . -type f | LC_ALL=C sort | xargs sha256sum | sha256sum | cut -d' ' -f1)"
  # shellcheck disable=SC2016 # make and the linker expand $ORIGIN
  make -j"$J" TARGET=linux-glibc USE_OPENSSL=1 USE_LIBCRYPT= USE_CRYPT_H= SSL_INC="$W/ossl/include" SSL_LIB="$W/ossl" \
    LDFLAGS='-Wl,-rpath,\$$ORIGIN/../lib'
}
capng() { # its archive has no configure, and the lane no autotools: its two source files, compiled as they are
  # Release 1.0 has no file of its own, only the archive that GitHub makes from the tag. If GitHub ever packs it
  # differently, the checksum stops this job: compare the unpacked files with the old ones before changing it
  get capng c6d1d1bff16023846300bf73b6b06339a1c0753a9c0557500bc3d71e7764f865 \
    https://github.com/stevegrubb/libcap-ng/archive/refs/tags/v1.0.tar.gz || return 1
  cd "$W/capng" && mkdir lib && : > src/config.h || return 1
  for h in PTHREAD_H SYSCALL_H LINUX_SECUREBITS_H LINUX_MAGIC_H SYS_XATTR_H SYS_VFS_H SYS_STATFS_H; do echo "#define HAVE_$h 1" >> src/config.h; done
  cc -O2 -fPIC -shared -D_GNU_SOURCE -Isrc -Wl,-soname,libcap-ng.so.0 -o lib/libcap-ng.so.0 src/cap-ng.c src/lookup_table.c -lpthread &&
    ln -s libcap-ng.so.0 lib/libcap-ng.so
}
openvpn() { # after ossl and capng. No compression, no kernel offload, no plugins
  get openvpn 0584613ade97a5ab67bf3e7b99feaaf6a70d50f8a2600a66cc32ed2458d64d63 \
    https://swupdate.openvpn.org/community/releases/openvpn-2.7.10.tar.gz || return 1
  cd "$W/openvpn" || return 1
  echo "OpenVPN 2.7.10 source tree: $(find . -type f | LC_ALL=C sort | xargs sha256sum | sha256sum | cut -d' ' -f1)"
  OPENSSL_CFLAGS="-I$W/ossl/include" OPENSSL_LIBS="-L$W/ossl -lssl -lcrypto" LIBCAPNG_CFLAGS="-I$W/capng/src" LIBCAPNG_LIBS="-L$W/capng/lib -lcap-ng" \
    ./configure --disable-lzo --disable-lz4 --disable-dco --disable-plugins --disable-unit-tests &&
    LD_RUN_PATH='$ORIGIN/../lib' make -j"$J"
}
liboqs() { # liboqs <name> <sha256> <url>: ML-KEM-768 only
  get "$@" || return 1
  PATH="$W/cmake/bin:$PATH"
  cmake -S "$W/$1" -B "$W/$1/b" -G 'Unix Makefiles' -DCMAKE_BUILD_TYPE=Release -DOQS_USE_OPENSSL=OFF \
    -DOQS_BUILD_ONLY_LIB=ON -DOQS_MINIMAL_BUILD=KEM_ml_kem_768 && cmake --build "$W/$1/b" -j"$J"
}
oqs() {
  liboqs oqs 1f80061524a1db057e18197492cb5dc7aeea6210d24050fb314e2c94c22e11e7 \
    https://github.com/open-quantum-safe/liboqs/archive/refs/tags/0.17.0.tar.gz
}
oqs16() { # for oqs-provider 0.12.0, which doesn't compile with 0.17.0; its own CI uses 0.16.0
  liboqs oqs16 162d5b510518ee5f285f82fa1f16402a885176e818bf1b1a4c3c91c9a2f01eae \
    https://github.com/open-quantum-safe/liboqs/archive/refs/tags/0.16.0.tar.gz
}
ossl34() {
  get ossl34 9de9ce2f29e584044ae07ab93fc601637be01fdc91d109c5a655ec7419e6022b \
    https://github.com/openssl/openssl/releases/download/openssl-3.4.8/openssl-3.4.8.tar.gz || return 1
  cd "$W/ossl34" && ./Configure linux-x86_64 no-apps no-docs no-tests && make -j"$J" build_generated &&
    make -j"$J" libcrypto.so libssl.so
}
oqsprov() { # after oqs16 and ossl34
  get oqsprov 81b1362af4276cb44afc98213cf0d8caeed8b966130844847163ad3a3b54b18f \
    https://github.com/open-quantum-safe/oqs-provider/archive/refs/tags/0.12.0.tar.gz || return 1
  PATH="$W/cmake/bin:$PATH"
  cmake --install "$W/oqs16/b" --prefix "$W/oqs16/inst" || return 1 # it looks for an installed liboqs
  cmake -S "$W/oqsprov" -B "$W/oqsprov/b" -G 'Unix Makefiles' -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -DCMAKE_SKIP_RPATH=ON \
    -DCMAKE_PREFIX_PATH="$W/oqs16/inst" -DOPENSSL_INCLUDE_DIR="$W/ossl34/include" \
    -DOPENSSL_CRYPTO_LIBRARY="$W/ossl34/libcrypto.so" -DOPENSSL_SSL_LIBRARY="$W/ossl34/libssl.so" &&
    cmake --build "$W/oqsprov/b" -j"$J"
}
go() { get go 174b28eaedab04ef98bf14ee72d24122d14f66fcde618c76028b61d9f88fff91 https://go.dev/dl/go1.27.5.linux-amd64.tar.gz; }

# step <name>: run it with its output in <name>.log; its verdict and time go to <name>.done
step() {
  t0=$(date +%s)
  if ( "$1" ) > "$W/$1.log" 2>&1; then echo "ok $(($(date +%s) - t0))" > "$W/$1.done"; else echo fail > "$W/$1.done"; fi
  grep -q ok "$W/$1.done"
}
shift
WANT=$*
mkdir -p "$W" || exit 1
STEPS=ossl
if has oqs || has oqsclient; then venv > "$W/venv.log" 2>&1 || { cat "$W/venv.log"; exit 1; }; fi
{ step ossl && {
  if has nginx; then step nginx & fi
  if has haproxy; then step haproxy & fi
  if has openvpn; then { step capng && step openvpn; } & fi
  wait; }; } &
for s in nginx haproxy; do if has $s; then STEPS="$STEPS $s"; fi; done
if has openvpn; then STEPS="$STEPS capng openvpn"; fi
if has oqs; then STEPS="$STEPS oqs"; step oqs & fi
if has oqsclient; then
  STEPS="$STEPS ossl34 oqs16 oqsprov"
  { step ossl34 & step oqs16; A=$?; wait $! && [ $A = 0 ] && step oqsprov; } &
fi
if has go; then STEPS="$STEPS go"; step go & fi
wait
BAD=
for s in $STEPS; do
  case $(cat "$W/$s.done" 2>/dev/null) in
    ok*) echo "prov-deps.sh: $s ok, $(cut -d' ' -f2 "$W/$s.done") s, checksum as pinned" ;;
    *) BAD=1; echo "prov-deps.sh: $s failed:"; tail -n 30 "$W/$s.log" 2>/dev/null || echo "(not started)" ;;
  esac
done
for s in nginx haproxy openvpn; do if has $s; then grep 'source tree:' "$W/$s.log"; fi; done
[ -z "$BAD" ]
