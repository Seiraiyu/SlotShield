# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# keccak.sdc: the Keccak core's target clock, 200 MHz (design 1630 "Clock and resource budget"), for the
# measurement-only SsKeccakMeasureTop. No PDC: the build is never programmed, so Libero places the pins.
# The reset and the output pin are false paths, so the verdict is about the core's register-to-register
# paths, which is what an engine inside the fabric will see.
create_clock -name {clk} -period 1 [get_ports {i_clk}]
set_false_path -from [get_ports {i_rst_n}]
set_false_path -to [get_ports {o_fold}]
