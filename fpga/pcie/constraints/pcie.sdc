# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
# pcie.sdc: timing for SsPcieTop (env 2.B, design 1537).
# Board clocks:
#   50 MHz Y2 -> H7 [SCH 8; UG0786 4.8]
create_clock -name {clk_50m} -period 20 [get_ports {i_clk_50mhz}]
#   100 MHz PCIe REFCLK from the host -> R19/R20 (P/N) [SCH 13; PCIe CEM: 100 MHz reference]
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
#   PF_OSC: the 160 MHz RC oscillator. It has no constraint file of its own (build 798),
#   and build 808's clocklist.txt names its clock pin u_osc/PF_OSC_C0_0/I_OSC_160:CLK.
create_clock -name {clk_osc_160m} -period 6.25 [get_pins {u_osc/PF_OSC_C0_0/I_OSC_160/CLK}]
#   PF_CLK_DIV: divide by 2 from I_CD/A to I_CD/Y_DIV (its own SDC, build 798): 80 MHz, the
#   TL clock until PCIE_INIT_DONE.
create_generated_clock -name {clk_tl_80m} -divide_by 2 -source [get_pins {u_div/PF_CLK_DIV_C0_0/I_CD/A}] [get_pins {u_div/PF_CLK_DIV_C0_0/I_CD/Y_DIV}]

# PERST#: the host's fundamental reset, i_perst_n (T3) -> PF_PCIE PCIE_1 MPERST_N.
# Build 850 left the MPERST_N recovery and removal checks as its only 2 unconstrained
# paths. PF_PCIE 2.0.121's own generated constraint file declares MPERST_N a false-path
# endpoint: PF_PCIE_C0_PF_PCIE_C0_0_PF_PCIE.sdc, as dumped by core-probe build 807, has
#   set_false_path -to [ get_pins { PCIE_0/INTERRUPT[0..7] PCIE_0/WAKEREQ PCIE_0/MPERST_N } ]
#   set_false_path -from [ get_pins { PCIE_0/TL_CLK } ]
# That file came from 807's defaults project, where the controller is PCIE_0; the components
# mode does not dump our configured PCIE_1 component's .sdc. So applying it to PCIE_1 is an
# inference: the two controllers are the same hard block, and Microchip's statement is that
# MPERST_N is taken asynchronously and handled inside it. Only MPERST_N is carried over:
# INTERRUPT[7:0] was tied to 8'h00 until ss 6.B (see below), WAKEREQ is no port of ours,
# and build 853's coverage reports 0 unconstrained paths without the TL_CLK false path.
set_false_path -to [get_pins {u_pcie/PF_PCIE_C0_0/PCIE_1/MPERST_N}]

# ss 6.B: PCIE_1_INTERRUPT[0] is now driven, by SsPcieIrq's TL-clocked flop. PF_PCIE's own
# generated constraints declare INTERRUPT[0..7] a false-path endpoint (core-probe build 807's dump,
# on PCIE_0, quoted above): the hard block takes it asynchronously and monitors it on TL_CLK. The
# same inference as MPERST_N's carries it to PCIE_1.
set_false_path -to [get_pins {u_pcie/PF_PCIE_C0_0/PCIE_1/INTERRUPT[*]}]

# ss 4 (design 1670, plan 4.B): the TL clocks and the AXI clock are asynchronous. The fabric paths
# between them are PF_PCIE's PCIE_1_LTSSM into SsPcieTop's two-flop synchroniser (ltssm_meta), a
# debug view, and (ss 6.B) SsPcieIrq's toggle handshake: req_q into req_s and ack_q into ack_s, single
# bits into two-flop synchronisers, plus axi_rst_n into its TL-side reset synchroniser (trst_s), so
# cutting them is right. SsPcieIrq's TL side (u_irq: trst_s, req_s, int_q, ack_q) is the only fabric
# logic on the TL clock; both TL clocks reach it through u_tlmux, and its paths within the TL domain
# are timed at each. The TL clock is 80 MHz (clk_tl_80m) until PCIE_INIT_DONE and 125 MHz
# (clk_tl_125m) after, through u_tlmux; both, their 160 MHz source and the PCIe REFCLK are one group,
# and the 50 MHz board clock and the 100 MHz AXI clock made from it are the other. So the mux output
# needs no clock of its own: every path through it is inside PF_PCIE, inside u_irq's TL side, or cut
# here.
set_clock_groups -asynchronous \
  -group [get_clocks {clk_50m clk_axi_100m}] \
  -group [get_clocks {refclk_100m clk_tl_125m clk_tl_80m clk_osc_160m}]

# ss 6.B (build 931): clk_tl_80m and clk_tl_125m both reach SsPcieIrq's TL-side flops through u_tlmux
# (PF_NGMUX), so SmartTime timed paths launched by one and captured by the other ("SET clk_tl_125m to
# clk_tl_80m": -8.19 ns on u_irq/trst_s[1] -> u_irq/*:ALn, and the req_s/ack_q chain). No such path
# exists: the NGMUX drives one of them at a time and switches glitch-free once, at PCIE_INIT_DONE,
# before SsPcieIrq sends anything (its AXI side waits for PCIE_INIT_DONE, then reads BRIDGE_VER).
# Within each clock those paths are timed, and met with about 11 ns of slack in build 931.
set_false_path -from [get_clocks {clk_tl_125m}] -to [get_clocks {clk_tl_80m}]
set_false_path -from [get_clocks {clk_tl_80m}] -to [get_clocks {clk_tl_125m}]
