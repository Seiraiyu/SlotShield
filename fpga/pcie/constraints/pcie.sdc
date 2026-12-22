# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# pcie.sdc: timing for SsPcieTop (env 2.B, design 1537).
# Board clocks:
#   50 MHz Y2 -> H7 [SCH 8; UG0786 4.8]
create_clock -name {clk_50m} -period 20 [get_ports {i_clk_50mhz}]
#   100 MHz PCIe REFCLK from the host -> R20 [SCH 13; PCIe CEM: 100 MHz reference]
create_clock -name {refclk_100m} -period 10 [get_ports {i_refclk_p}]

# Generated clocks, from the component constraint files core-probe build 798 dumped
# (fpga/pcie/CORES.md, "Clock constraints the cores declare"), re-rooted to this top's
# instances. Each core's own instance inside its _C0 wrapper is <C0>_0 (build 807's
# generated files, e.g. PF_PCIE_C0_0).
#   PF_CCC: generated clock on pll_inst_0/OUT0 from pll_inst_0/REF_CLK_0 (100 MHz out of
#   50 MHz in, as configured: PLL_IN_FREQ_0 50, GL0_0_OUT_FREQ 100).
create_generated_clock -name {clk_axi_100m} -multiply_by 2 -divide_by 1 -source [get_pins {u_ccc/PF_CCC_C0_0/pll_inst_0/REF_CLK_0}] [get_pins {u_ccc/PF_CCC_C0_0/pll_inst_0/OUT0}]
#   PF_TX_PLL: create_clock on txpll_isnt_0/DIV_CLK at period 8 (the 125 MHz CLK_125).
create_clock -name {clk_tl_125m} -period 8 [get_pins {u_txpll/PF_TX_PLL_C0_0/txpll_isnt_0/DIV_CLK}]
#   PF_OSC has no constraint file in build 798, and PF_CLK_DIV's divide-by-2 generated
#   clock (I_CD/A -> I_CD/Y_DIV) needs a source clock on the oscillator's output. That
#   pin's name is not in any probe output, so the 160 MHz and 80 MHz clocks are left
#   to plan 1636 Task 11's constraint-coverage report rather than guessed.
