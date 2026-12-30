#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# tls-certs.sh <directory> [name...]: a test CA and a server certificate, both ECDSA P-384 with SHA-384,
# never P-256 (design 1829, "Configuration": Chrome distrusts P-256 CAs from 2027-03-15). Writes ca.crt,
# server.crt and server.key, and client.crt and client.key for OpenVPN; names default to localhost. The keys are for one run: the CA's is deleted
# at once and none is ever committed. OPENSSL picks the openssl program.
set -eu
D=$1
shift
[ $# -gt 0 ] || set -- localhost
O=${OPENSSL:-openssl}
umask 077
mkdir -p "$D"
SAN=IP:127.0.0.1
for n in "$@"; do SAN="$SAN,DNS:$n"; done
cat > "$D/req.cnf" <<END
[req]
distinguished_name = dn
[dn]
[ca]
basicConstraints = critical,CA:TRUE,pathlen:0
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
[server]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = serverAuth
subjectAltName = $SAN
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid
[client]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = clientAuth
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid
END
key() { "$O" genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-384 -out "$1"; }
key "$D/ca.key"
key "$D/server.key"
key "$D/client.key"
"$O" req -x509 -new -config "$D/req.cnf" -key "$D/ca.key" -sha384 -days 30 -subj "/CN=SlotShield test CA" \
  -extensions ca -out "$D/ca.crt"
for c in server client; do
  if [ $c = server ]; then n=$1; else n=client; fi
  "$O" req -new -config "$D/req.cnf" -key "$D/$c.key" -sha384 -subj "/CN=$n" -out "$D/$c.csr"
  "$O" x509 -req -in "$D/$c.csr" -CA "$D/ca.crt" -CAkey "$D/ca.key" -set_serial "0x$("$O" rand -hex 16)" -sha384 -days 30 \
    -extfile "$D/req.cnf" -extensions $c -out "$D/$c.crt"
done
rm -f "$D/ca.key" "$D/server.csr" "$D/client.csr" "$D/req.cnf"
for c in ca server client; do
  "$O" x509 -in "$D/$c.crt" -noout -text > "$D/text"
  grep -q 'NIST CURVE: P-384' "$D/text" && grep -q 'ecdsa-with-SHA384' "$D/text" ||
    { echo "tls-certs.sh: $c.crt isn't P-384 with SHA-384"; exit 1; }
done
rm -f "$D/text"
echo "tls-certs.sh: P-384 CA and server certificate for $SAN"
