# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# 100 MHz: the smoke test must meet timing (Subaya's CI reads "met" only with a constrained clock).
create_clock -name {clk} -period 10 [get_ports {clk}]
