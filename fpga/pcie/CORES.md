<!-- SPDX-FileCopyrightText: 2026 The SlotShield authors -->
<!-- SPDX-License-Identifier: Apache-2.0 -->
# Core facts for fpga/pcie (env 2.B, design 1537)

These come from `core-probe` builds on cox-fpga-1 (Libero SoC 2026.1, the vault at
`/usr/local/microchip/common/vault`). The component Tcl in `components/` is written from
this file, never from memory or the GUI. This file records names, versions, ports and
parameter names and values. It copies no Microchip text.

| Build | Commit | What it showed |
|---|---|---|
| 798 | `8a10320` | each core's newest VLNV, its ports with default parameters, and `export_component_to_tcl` of the defaults (the *exported* source below) |
| 800 | `da7b709` | the vault's own core definitions (`pkg/*.zip`, nested), grepped for the parameters and ports below (the *coredef* source) |
| 801 | `68182e8` | the same, for PF_PCIE's lane-rate values, TX lanes, TX PLL hookup and PERST |

Where a fact comes from: **exported** means build 798's `export: …` lines (the defaults
as Libero records them). **ports** means build 798's port list of the generated `_C0.v`.
**coredef** means the vault's core definition (`<core>.xml` or the core's `ADLTCL` Tcl),
from builds 800 and 801.

## Cores

| Core | VLNV | Ports we connect | Parameters we set (name: default → ours, why) |
|---|---|---|---|
| PF_PCIE | `Actel:SgCore:PF_PCIE:2.0.121` | AXI master `PCIESS_AXI_0_M_*` (ports); `AXI_CLK`, `AXI_CLK_STABLE` (ports); `PCIE_0_TL_CLK_125MHz`, `PCIE_0_TX_BIT_CLK`, `PCIE_0_TX_PLL_REF_CLK`, `PCIE_0_TX_PLL_LOCK`, `PCIE_0_PERST_N` (ports); lane pads `PCIESS_LANE_RXD{0..3}_P/N`, `PCIESS_LANE_TXD{0..3}_P/N` and CDR references `PCIESS_LANE{0..3}_CDR_REF_CLK_0` (coredef: lanes 1–3 appear at x4); `PCIE_0_INTERRUPT[7:0]`, `PCIE_0_M_RDERR`, `PCIE_0_S_WDERR` inputs tied low; outputs `PCIE_0_LTSSM[4:0]`, `PCIE_0_DLUP_EXIT`, `PCIE_0_HOT_RST_EXIT`, `PCIE_0_INTERRUPT_OUT`, `PCIE_0_M_WDERR`, `PCIE_0_S_RDERR` left open (ports) | `UI_PCIE_0_NUMBER_OF_LANES`: `x1` → `x4` (the card is x4; `x4` is a value the coredef tests). `UI_PCIE_0_LANE_RATE`: `Gen1 (2.5 Gbps)` → `Gen2 (5.0 Gbps)` (Gen2; the coredef's Tcl compares against the string `Gen1 (2.5 Gbps)`, and the Gen2 string is confirmed by Task 8's components export, not assumed). `UI_PCIESS_LANE{1,2,3}_IS_USED`: `false` → `true` (lanes 1–3 in use). Kept at default: `UI_PCIE_0_PORT_TYPE` `End Point`; `UI_PCIE_0_REF_CLK_FREQ` `100`; `UI_PCIE_0_CDR_REF_CLK_SOURCE` `Dedicated`; BAR0 `UI_PCIE_0_MASTER_TYPE_BAR_0_TABLE` `64-bit prefetchable memory`, `UI_PCIE_0_MASTER_SIZE_BAR_0_TABLE` `4 KB` (the responder's 4 KiB window); BARs 1–5 `Disabled`; AXI slave tables `Disabled`; `UI_PCIE_0_VENDOR_ID` `0x11AA` and `UI_PCIE_0_DEVICE_ID` `0x1556` (ss 4 decides the IDs) |
| PF_XCVR_REF_CLK | `Actel:SgCore:PF_XCVR_REF_CLK:1.0.103` | `REF_CLK_PAD_P`, `REF_CLK_PAD_N`, `REF_CLK` (ports) | none: `ENABLE_REF_CLK_0` `true`, `REF_CLK_MODE_0` `DIFFERENTIAL` are already what the PCIe edge REFCLK needs (exported) |
| PF_TX_PLL | `Actel:SgCore:PF_TX_PLL:2.0.304` | `REF_CLK`; `BIT_CLK` → `PCIE_0_TX_BIT_CLK`, `LOCK` → `PCIE_0_TX_PLL_LOCK`, `REF_CLK_TO_LANE` → `PCIE_0_TX_PLL_REF_CLK` (coredef: PF_PCIE's TX PLL bus maps those names); `CLK_125` (coredef: present when `TxPLL_CLK_125_EN` is true); `PLL_LOCK` left open (ports) | `TxPLL_REF`: `200` → `100` (the 100 MHz PCIe REFCLK). `TxPLL_CLK_125_EN`: `false` → `true` (the TL clock after init, DG0756 §1.3.2.1). Kept: `TxPLL_OUT` `5000` (5.0 Gbps); `TxPLL_SOURCE` `DEDICATED` |
| PF_OSC | `Actel:SgCore:PF_OSC:1.0.102` | `RCOSC_160MHZ_CLK_DIV` (coredef: present when `RCOSC_160MHZ_CLK_DIV_EN` is true) | `RCOSC_160MHZ_CLK_DIV_EN`: `false` → `true` (the oscillator feeds the clock divider). `RCOSC_160MHZ_GL_EN`: `true` → `false` (the global output is unused) |
| PF_CLK_DIV | `Actel:SgCore:PF_CLK_DIV:1.0.103` | `CLK_IN`, `CLK_OUT` (ports) | none: `DIVIDER` is already `2` (exported) |
| PF_NGMUX | `Actel:SgCore:PF_NGMUX:1.0.101` | `CLK0`, `CLK1`, `SEL`, `CLK_OUT` (ports) | none (exported: only `ENABLE_NON_TOGGLING_CLK_SWITCH_SUPPORT` `false`) |
| PF_CCC | `Actel:SgCore:PF_CCC:2.2.222` | `REF_CLK_0`, `OUT0_FABCLK_0`, `PLL_LOCK_0`, `PLL_POWERDOWN_N_0` tied high (ports) | `PLL_IN_FREQ_0`: `100` → `50` (the board's 50 MHz). Kept: `GL0_0_OUT_FREQ` `100` (the AXI clock), `GL0_0_IS_USED` `true` |
| PF_INIT_MONITOR | `Actel:SgCore:PF_INIT_MONITOR:2.0.308` | `DEVICE_INIT_DONE`, `PCIE_INIT_DONE` (ports) | defaults, the same as `fpga/bringup`'s (banks 0/1/2/4 shown; FCG484 has no banks 5/6/7) |

## Clock constraints the cores declare

These are from build 798's `.sdc` dumps. They are pin-relative to each component, and
`pcie.sdc` re-roots them to `SsPcieTop`'s instances.

- PF_TX_PLL (defaults): clocks on `txpll_isnt_0/REF_CLK_P` (period 5 at the default 200 MHz) and `txpll_isnt_0/DIV_CLK` (period 8, 125 MHz).
- PF_CLK_DIV: a generated clock, divide by 2, from `I_CD/A` to `I_CD/Y_DIV`.
- PF_CCC (defaults): base clock on `pll_inst_0/REF_CLK_0` (period 10 at the default 100 MHz) and a generated clock on `pll_inst_0/OUT0`.
- PF_PCIE: false paths to `PCIE_0/INTERRUPT[*]`, `WAKEREQ` and `MPERST_N`, and from `PCIE_0/TL_CLK`.

## Not shown by the probe

- How Libero places the transceiver lanes and REFCLK (quad, lanes 0–3, R20). That comes from Task 11's first build, as `pcie.pdc` says.
- PF_PCIE has no DMA parameter in 2.0.121's export, so "DMA off" needs no setting.
- How a parameter we set takes is checked by Task 8's components run (core-probe with `sources = ["fpga/pcie/components"]`), which exports the configured components.
