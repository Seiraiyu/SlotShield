#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# slotshield-start.sh <server> [argument...]: start a TLS server only if ML-KEM-768 goes to the card's provider.
# OpenSSL carries on without a provider that it couldn't load, and with a configuration file that it couldn't
# read, and then the CPU does the work. HAProxy and OpenVPN say nothing about it. So slotshield-provcheck asks
# first, with this OPENSSL_CONF, and the server doesn't start if the answer is wrong.
# With on_card_failure = software it starts without a card too, because the CPU is allowed to help then.
# It looks once. Afterwards the counters are the proof (slotshield-provstat).
# In systemd, ExecStartPre=/path/to/slotshield-provcheck does the same.
set -u
[ $# -gt 0 ] || { echo "usage: slotshield-start.sh <server> [argument...]" >&2; exit 2; }
PATH=$(cd "$(dirname "$0")" && pwd):$PATH
slotshield-provcheck >&2 || { echo "slotshield-start.sh: $1 not started" >&2; exit 1; }
exec "$@"
