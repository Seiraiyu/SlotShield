#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# kit-text.sh: kit-run.sh as a bench run sends it, without comments, blank lines and indentation.
# Subaya refuses a step longer than 4096 characters, and the file with its comments is longer.
# The caller adds the last line itself, which starts by logging how busy the shared bench host is
# (kit-ready.sh judges the figures of a preflight):
#   kit() { sh sw/bench/kit-text.sh; echo "grep . /proc/pressure/*; grep MemAv /proc/meminfo; $1"; }
# So if this script fails, that line still arrives, fails on an unknown command, and nothing is programmed.
grep -vE '^ *(#|$)' "$(dirname "$0")/kit-run.sh" | sed 's/^ *//'
