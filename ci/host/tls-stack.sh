#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/tls-stack.sh: the archive that plan 8.C runs on the bench host (design 1829, "On bc2, without
# touching the system"): unmodified nginx and OpenSSL, our provider and its software twin, the load
# client, the gate. Every program finds its libraries in ../lib beside itself, so it runs from any
# directory. The archive is unpacked somewhere else and tried there before it is kept. It holds no
# keys and nothing of the card fake. Subaya host lane, nightly; writes /out/tls-stack.tar.gz.
# Ends with one line: REPO_CHECK name=tls-stack result=pass|fail|error
set -u
JOB=tls-stack
. "$(dirname "$0")/tls-lib.sh"
tls_setup oqs nginx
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
if grep -q ss_fake "$W/names"; then die fail "the card fake is in the archive"; fi
# built here, run on bc2: its glibc must be at least the newest version that any of our files asks for
: > "$W/glibc"
for f in "$A"/bin/* "$A"/lib/*; do
  [ "$(head -c 4 "$f" | tail -c 3)" = ELF ] || continue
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
"$A/bin/nginx" -V || die fail "nginx doesn't run from the archive"
[ "$("$A/bin/openssl" version | cut -d' ' -f2)" = 3.5.10 ] || die fail "openssl doesn't run from the archive"
up fail "$FAKE" || die fail "nginx didn't start"
gate "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n 50 || { logs; die fail "the gate"; }
down
sha256sum "$O/tls-stack.tar.gz" | sed 's|  .*/|  |'
at "done"
out pass
