# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# poly.sdc: ss 3's target clock, 200 MHz (design 1629 "Target clock and budget", Q2340), for the
# measurement-only SsPolySynthTop. No PDC: the build is never programmed, so Libero places the pins.
# No input or output delays: i_seed and o_fold only keep logic alive, so their I/O paths stay
# unconstrained; every path that matters is register to register inside the units.
create_clock -name {clk} -period 5 [get_ports {i_clk}]
