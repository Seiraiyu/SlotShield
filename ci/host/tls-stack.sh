#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/tls-stack.sh: the archive that plan 8.C runs on the bench host (design 1829, "On bc2, without
# touching the system"): unmodified nginx and OpenSSL, our provider and its software twin, the load
# client, the gate, the other TLS clients, and the programs of the bench script (kit-tls.sh):
# slotshield-tool, ss-kemcost, ss-prov-test. Every program finds its libraries in ../lib beside itself, so it runs from any
# directory. The archive is unpacked somewhere else and tried there before it is kept. It holds no
# keys, and no provider built on the card fake (slotshield-tool has the fake for its own --fake only). Subaya host lane, nightly; writes /out/tls-stack.tar.gz.
# Ends with one line: REPO_CHECK name=tls-stack result=pass|fail|error
set -u
JOB=tls-stack
. "$(dirname "$0")/tls-lib.sh"
tls_setup oqs nginx oqsclient go haproxy openvpn
clients
sh "$ROOT/sw/lib/build.sh" > "$W/lib.log" 2>&1 || { cat "$W/lib.log"; die fail "sw/lib doesn't build cleanly"; }
cp "$ROOT/sw/lib/out/slotshield-tool" "$B/ss-prov-test" "$S/bin/"
(cd "$S" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs sha256sum) > "$W/sums" && mv "$W/sums" "$S/SHA256SUMS"
O=${SUBAYA_OUT:-/out} # the lane's artifact directory: a glob's leading out/ means this one
mkdir -p "$O"
tar --sort=name --owner=0 --group=0 --numeric-owner --mtime='2026-01-01 00:00Z' -C "$S" -cf - . | gzip -n > "$O/tls-stack.tar.gz" ||
  die error "tar"
A=$W/else/where
mkdir -p "$A"
tar xzf "$O/tls-stack.tar.gz" -C "$A" && (cd "$A" && sha256sum --quiet -c SHA256SUMS) || die fail "the archive isn't what went in"
if grep -rqE '^-----BEGIN [A-Z ]*PRIVATE KEY-----' "$A"; then die fail "a key is in the archive"; fi
# nm must work and show a name that is there, or finding no fake would mean nothing
nm "$A/lib/slotshield.so" > "$W/names" && grep -q ' OSSL_provider_init$' "$W/names" || die error "nm can't read slotshield.so"
nm "$A/lib/slotshield_swref.so" >> "$W/names"
if grep -q ss_fake "$W/names"; then die fail "the card fake is in the archive"; fi
# a library path of this machine, such as /tmp/..., is one that any user of the bench host could fill
for f in "$A"/bin/* "$A"/lib/* "$A"/lib34/*; do
  [ "$(head -c 4 "$f" | tail -c 3)" = ELF ] || continue
  objdump -p "$f" > "$W/dyn" || die error "objdump can't read ${f##*/}"
  if grep -E 'R(UN)?PATH' "$W/dyn" | grep -vE ' +\$ORIGIN/\.\./lib(34)?$'; then die fail "${f##*/} looks for libraries outside the archive"; fi
done
# built here, run on bc2: its glibc must be at least the newest version that any of our files asks for
: > "$W/glibc"
for f in "$A"/bin/* "$A"/lib/* "$A"/lib34/*; do
  [ "$(head -c 4 "$f" | tail -c 3)" = ELF ] || continue
  if [ "${f##*/}" = tlsgo ]; then continue; fi # static: Go brings its own runtime
  objdump -T "$f" > "$W/dyn" || die error "objdump can't read ${f##*/}"
  v=$(grep -o 'GLIBC_[0-9.]*' "$W/dyn" | sort -uV | tail -n 1)
  [ -n "$v" ] || die error "no glibc version in ${f##*/}"
  echo "$v ${f##*/}" >> "$W/glibc"
done
sort -V "$W/glibc"
echo "STACK_NEEDS $(sort -V "$W/glibc" | tail -n 1 | cut -d' ' -f1) built_on=\"$(. /etc/os-release && echo "$PRETTY_NAME")\" with $(getconf GNU_LIBC_VERSION)"
rm -rf "$S"
S=$A # from here on every program is the archive's, and what it was built from is gone
mv "$W/deps/ossl" "$W/deps/ossl-away"
mv "$W/deps/ossl34" "$W/deps/ossl34-away"
"$A/bin/nginx" -V || die fail "nginx doesn't run from the archive"
"$A/bin/haproxy" -v | grep 'version 3.4.11' || die fail "haproxy doesn't run from the archive"
"$A/bin/openvpn" --version | grep '^OpenVPN 2.7.10' || die fail "openvpn doesn't run from the archive"
[ "$("$A/bin/openssl" version | cut -d' ' -f2)" = 3.5.10 ] || die fail "openssl doesn't run from the archive"
up fail "$FAKE" || die fail "nginx didn't start"
gate "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n 50 || { logs; die fail "the gate"; }
gate "$S/bin/ss-tlsload34" -C "$R/certs/ca.crt" -n 20 -m "$S/lib34/oqsprovider" -l oqs-provider-0.12.0 ||
  { logs; die fail "the gate, oqs-provider"; }
gate "$S/bin/tlsgo" -ca "$R/certs/ca.crt" -n 20 || { logs; die fail "the gate, Go"; }
down
"$S/bin/slotshield-tool" --fake engine info || die fail "slotshield-tool doesn't run from the archive"
sha256sum "$O/tls-stack.tar.gz" | sed 's|  .*/|  |'
# what a bench run names (run-driver.sh, stack=): it stays the same if Subaya hands the archive over unpacked
echo "STACK_SUMS $(sha256sum < "$A/SHA256SUMS" | cut -d' ' -f1) files=$(wc -l < "$A/SHA256SUMS")"
at "done"
out pass
