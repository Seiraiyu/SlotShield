#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/tls-smoke.sh: ss 8's one smoke on every PR (design 1829, "Testing approach"; plan 8.B).
# Unmodified nginx serves 50 X25519MLKEM768 handshakes through the provider on the card fake, and
# tls-gate.sh finds the same count in the client, the provider and the card. Before that, one NIST case
# of each ML-KEM-768 operation goes through OpenSSL's EVP interface. Subaya host lane.
# Ends with one line: REPO_CHECK name=tls-smoke result=pass|fail|error
set -u
JOB=tls-smoke
. "$(dirname "$0")/tls-lib.sh"
tls_setup nginx
mkdir "$W/t"
LD_LIBRARY_PATH=$S/lib "$B/ss-prov-test" smoke "$FAKE" slotshield "$ROOT/verif/kat/vectors" "$W/t" || die fail "a NIST case through EVP"
up fail "$FAKE" || die fail "nginx didn't start"
check_start || { cat "$W/provcheck.err"; die fail "slotshield-provcheck"; }
gate "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n 50 -P 2 || { logs; die fail "the gate"; }
down
at "done"
out pass
