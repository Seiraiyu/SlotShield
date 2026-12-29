# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# mlkem.sdc: the engine's measurement clock, 200 MHz (design 1738, "Libero": libero-mlkem-synth at
# 5.0 ns), for the measurement-only SsMlkemSynthTop. No PDC: the build is never programmed, so Libero
# places the pins. No input or output delays: i_seed and o_fold only keep logic alive, so their I/O
# paths stay unconstrained; every path that matters is register to register inside the engine.
create_clock -name {clk} -period 5 [get_ports {i_clk}]
