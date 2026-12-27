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
| 802–806 | `…`–`4521b9e` | components runs: PF_PCIE at x4 on controller PCIE_0 fails to generate ("Unable to generate core", no reason given) at Gen1 or Gen2, with or without the lane-used flags or `UI_IS_CONFIGURED`. x1 Gen2 and x2 on PCIE_0 generate, and so does x4 Gen2 on PCIE_1 |
| **807** | `cfc9235` | **the components check**: `components/*.tcl` sourced into one fresh project (the job's `sources` ships them to `_shared/`). Every value below under "ours" reads back from the export, and the ports listed are the configured ones |
| 930 | `a25020d` | ss 6.B: the components check again, with PF_PCIE's APB link (`UI_EXPOSE_PCIE_APBLINK_PORTS` true) and `UI_PCIE_1_INTERRUPTS` MSI1 stated: both read back as configured, and the `APB_S_*` ports and `PCIE_1_INTERRUPT[7:0]` are as listed under Cores (plus the existing `PCIE_1_INTERRUPT_OUT` output, left open) |

Where a fact comes from: **exported** means build 798's `export: …` lines (the defaults
as Libero records them). **ports** means build 798's port list of the generated `_C0.v`.
**coredef** means the vault's core definition (`<core>.xml` or the core's `ADLTCL` Tcl),
from builds 800 and 801. **configured** means build 807's export and port list of our
components. It is the final word, and where it differs from the defaults the PCIe
names change from `PCIE_0` to `PCIE_1` (see below).

## Cores

| Core | VLNV | Ports we connect | Parameters we set (name: default → ours, why) |
|---|---|---|---|
| PF_PCIE | `Actel:SgCore:PF_PCIE:2.0.121` | (configured) AXI master `PCIESS_AXI_1_M_*` (32-bit address, 64-bit data, 4-bit ID, 8-bit LEN, **2-bit** A*SIZE); `AXI_CLK`, `AXI_CLK_STABLE`; `PCIE_1_TL_CLK_125MHz`, `PCIE_1_TX_BIT_CLK`, `PCIE_1_TX_PLL_REF_CLK`, `PCIE_1_TX_PLL_LOCK`, `PCIE_1_PERST_N`; lane pads `PCIESS_LANE_RXD{0..3}_P/N`, `PCIESS_LANE_TXD{0..3}_P/N`; CDR references `PCIESS_LANE{0..3}_CDR_REF_CLK_0`; inputs `PCIE_1_INTERRUPT[7:1]`, `PCIE_1_M_RDERR`, `PCIE_1_S_WDERR` tied low; outputs `PCIE_1_LTSSM[4:0]`, `PCIE_1_DLUP_EXIT`, `PCIE_1_HOT_RST_EXIT`, `PCIE_1_INTERRUPT_OUT`, `PCIE_1_M_WDERR`, `PCIE_1_S_RDERR` left open; (ss 6.B, build 930) the APB link `APB_S_PCLK`, `APB_S_PRESET_N`, `APB_S_PADDR[25:0]`, `APB_S_PSEL`, `APB_S_PENABLE`, `APB_S_PWRITE`, `APB_S_PWDATA[31:0]`, `APB_S_PRDATA[31:0]`, `APB_S_PREADY`, `APB_S_PSLVERR`, and `PCIE_1_INTERRUPT[0]` (driven by `SsPcieIrq`; [7:1] tied low) | `UI_PCIE_0_CONTROLLER_ENABLED`: `Enabled` → `Disabled` and `UI_PCIE_1_CONTROLLER_ENABLED`: `Disabled` → `Enabled`, because x4 generates only on PCIE_1 (builds 802–807; DG0756's x4 Gen2 endpoint is on PCIE_1 too). `UI_PCIE_1_NUMBER_OF_LANES`: `x1` → `x4` (the card is x4). `UI_PCIE_1_LANE_RATE`: `Gen1 (2.5 Gbps)` → `Gen2 (5.0 Gbps)` (configured: reads back). The `UI_PCIESS_LANE*_IS_USED` flags are not set; they made no difference to generation (builds 805–806). Kept at default (configured): `UI_PCIE_1_PORT_TYPE` `End Point`; `REF_CLK_FREQ` `100`; `CDR_REF_CLK_SOURCE` `Dedicated`; BAR0 `64-bit prefetchable memory`, `4 KB` (the responder's 4 KiB window); BARs 1–5 `Disabled`; AXI slave tables `Disabled`; vendor `0x11AA`, device `0x1556` (ss 4 decides the IDs). `UI_EXPOSE_PCIE_APBLINK_PORTS`: `false` → `true` (SsPcieIrq's bridge access). `UI_PCIE_1_INTERRUPTS`: `MSI1`, the default, stated (one vector) |
| PF_XCVR_REF_CLK | `Actel:SgCore:PF_XCVR_REF_CLK:1.0.103` | `REF_CLK_PAD_P`, `REF_CLK_PAD_N`, `REF_CLK` (ports) | none: `ENABLE_REF_CLK_0` `true`, `REF_CLK_MODE_0` `DIFFERENTIAL` are already what the PCIe edge REFCLK needs (exported) |
| PF_TX_PLL | `Actel:SgCore:PF_TX_PLL:2.0.304` | `REF_CLK`; `BIT_CLK` → `PCIE_1_TX_BIT_CLK`, `LOCK` → `PCIE_1_TX_PLL_LOCK`, `REF_CLK_TO_LANE` → `PCIE_1_TX_PLL_REF_CLK` (coredef: PF_PCIE's TX PLL bus maps those names); `CLK_125` (coredef: present when `TxPLL_CLK_125_EN` is true); `PLL_LOCK` left open (ports) | `TxPLL_REF`: `200` → `100` (the 100 MHz PCIe REFCLK). `TxPLL_CLK_125_EN`: `false` → `true` (the TL clock after init, DG0756 §1.3.2.1). `TxPLL_OUT`: `5000` → `2500` (ss 4.C Task 9a). UG0685 (DS50003188K), PCIESS port list, `CLKS_FROM_TXPLL_TO_PCIE_#`: the TX bit clock is "Gen1 2.5 G, Gen2 5 G, and mix of Gen 1 and Gen 2 is 2.5 G", and a Gen2 endpoint trains at Gen1 first, so it is the mixed case. **Until ss 4.C this row said "Kept: `TxPLL_OUT` `5000` (5.0 Gbps)". That was our misreading: we took the bit-clock setting for the lane rate, and with it our link never left Polling (`docs/hw/runs/hw-313.md` to `hw-318-322.md`).** Kept: `TxPLL_SOURCE` `DEDICATED` |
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
- PF_PCIE (defaults, PCIE_0): false paths to `PCIE_0/INTERRUPT[*]`, `WAKEREQ` and `MPERST_N`, and from `PCIE_0/TL_CLK`. `pcie.sdc` applies the `MPERST_N` one to `PCIE_1` (env 2.B) and, from ss 6.B, the `INTERRUPT[*]` one too (`SsPcieIrq` drives `INTERRUPT[0]`).

## Not shown by the probe

- How Libero places the transceiver lanes and REFCLK. Answered by build 850: see "Placement in build 850" below (REFCLK P/N R19/R20 from `fcg484.ddf`, core-probe 849).
- PF_PCIE has no DMA parameter in 2.0.121's export, so "DMA off" needs no setting.
- The components check (core-probe with `sources = ["fpga/pcie/components"]`, build 807) exports and lists the configured components. Re-run it after any edit to `components/`.
- Why PF_PCIE 2.0.121 refuses x4 on PCIE_0. Libero gives no reason. Which lanes PCIE_1 drives: XCVR_0 lanes 0–3, per build 850's pin report (below).

## The 50 MHz reference into PF_CCC (H7, builds 808-841)

PF_CCC makes the 100 MHz AXI clock from the board's 50 MHz oscillator. The oscillator is wired to package pin H7 only.

- **Build 808** (PLL left to the placer): PDCPF-13 on H7, "This package pin doesn't have a dedicated connection to the specific PLL/DLL and pin which is placed".
- **Build 817**: `set_location` in the I/O PDC was refused (PDCPF-302). The fix was subaya-platform #1105, which made `constraints/*.fp.pdc` a floorplan PDC.
- **Build 828** (`pcie.fp.pdc` at 15,13): PDCPF-16, "Location is incompatible with type of macro". The pair (15, 13) from `ips_mapping.ddf` is not the PLL's site.
- **Build 837** (at 0,5): the site was accepted (0 PDC errors in `pcie.fp.pdc`), but PDCPF-13 on H7 remained.

What Libero's device data says (core-probe builds; read from the install, nothing copied into the design):

- **Build 812, `PA5M300/fcg484.ddf`:** H7 is pad `w8amp5b573`, `GPIO239PB5/CLKIN_W_2/CCC_SW_CLKIN_W_2/CCC_SW_PLL0_OUT0`. Build 840 confirmed it.
- **Build 812, `PA5M300/placement_rules.ddf`:** PLL_SW_0 OUT0 drives `IOA_W_0_P<2>` and `P<4>`, and OUT1 drives `P<5>`.
- **Build 841, `PA5M300/placement_rules.ddf`, every source of a PLL_SW_0/1 REF_CLK_0/1 pin:**
  - Direct pad routes come only from `IOA_W_0_P<0>`, `IOA_W_0_P<3>`, `IOA_S_0_P<0>` and `IOA_S_0_P<1>`. Each reaches both reference pins of both SW PLLs.
  - The other sources are HS_IO_CLK_W_0..5, CRNINT_SW_4/5 (the fabric entry), DLL_SW_0/1, the other PLL's OUT2/3, and PLL_DELAY.

**The pad mapping is an inference, not a lookup.** No file maps `w8amp5b573` to an IOA name (`io_xy.csv` has no row for it, build 840). In package order the west pins are:

| package site | function |
|---|---|
| w0 | CLKIN_W_0 |
| w4 | PLL0_OUT0 |
| w6 | CLKIN_W_1 |
| w8 | CLKIN_W_2 + PLL0_OUT0 (H7) |
| w10 | PLL0_OUT1 |
| w12 | CLKIN_W_3 |

Reading `IOA_W_0_P<k>` as site w(2k) fits every known row:
- `P<0>` is CLKIN_W_0, and `P<3>` is CLKIN_W_1. Both have direct routes.
- `P<2>` and `P<4>` are the two PLL0_OUT0 pins.
- `P<5>` is PLL0_OUT1.

Under that reading, H7 is `P<4>`: CLKIN_W_2 has no direct pad route into either SW PLL, so no PLL site or REF_CLK choice can satisfy PDCPF-13. That matches builds 808 and 837. `PLL_REF_CLK_SEL_0` only exposes a REF_CLK_1 port (PF_CCC `core.tcl`, build 841), so it doesn't help.

**What we do:** `SsPcieTop` feeds H7 through `CLKINT` (A → Y; Libero 2026.1 `Synplify_Pro/lib/generic/acg5.v:489`, the same macro PF_NGMUX instantiates in build 828) into PF_CCC `REF_CLK_0`. The PLL stays at PLL_SW_0 (0, 5). The reference then takes the fabric entry CRNINT_SW_4/5.

**Trade-off:** a fabric-routed reference adds jitter to the PLL's output. It affects only the 100 MHz AXI clock that runs our register responder. The PCIe lanes and the 125 MHz TL clock come from the PCIe REFCLK through PF_XCVR_REF_CLK and PF_TX_PLL, which this doesn't touch.

## The PCIe REFCLK pins (builds 843-849)

- **Build 843:** place and route stopped with PRPF_009: the dedicated XCVR reference clock port of `u_refclk` must be placed and locked.
- **Build 847:** `set_io i_refclk_p` on R20 failed PDCPF-141, "The dedicate pin does not match the design port ... package pin having the function as PAD_P". Synthesis had tied `i_refclk_p` to PF_XCVR_REF_CLK's `I_IO.PAD_P` (`SsPcieTop_cck.rpt`), so the port was right and the pin was wrong.
- **Core-probe build 849, `PA5M300/fcg484.ddf`:** `R19 ... XCVR_0A_REFCLK_P` and `R20 ... XCVR_0A_REFCLK_N`. Likewise U19/U20 are 0B P/N, and N19/N20 are 0C P/N.

**Why we had R20:** it came from the kit schematic's text (pdftotext, sheet 13). There, each pin number sits one line above the row of its net: `R19` above `XCVR_0A_REFCLK_P`, and `R20` on that row, which belongs to N. The lane pin list taken the same way (RX0 M21 ... TX3 AB21) is therefore not trusted. The lanes' pins come from the build's pin report instead.

The board wiring is unchanged: PCIe_Refclk_P reaches the P pad through R395 (0R).

**Rule from here on:** Libero's package data (`PA5M300/fcg484.ddf`, read by core-probe) is the authority for every transceiver pin. Lane pins come from the build's pin report (`designer/SsPcieTop/*pinrpt*`), never from the schematic's pdftotext layout.

**What this means for `fpga/bringup/constraints/bringup.pdc`,** which was transcribed from the schematic text in the same way:
- **Proved on hardware by bench runs 189 and 190 (build 796):** H7 (50 MHz in), R5 (UART RX), R4 (UART TX) and LED1 (P7).
- **Schematic-derived only:** LED2–LED8 (P8, N7, N8, N6, N5, M8, M9). They stay that way until 2.C types a character and the LEDs show it.

## Placement in build 850 (the first full pass)

Source: `designer/SsPcieTop/SsPcieTop_pinrpt_name.rpt`. Every pin is Fixed. The controller is PCIE_1 (instance pin `u_pcie/PF_PCIE_C0_0/PCIE_1:MPERST_N`).

| Signal | P | N | Libero pin function |
|---|---|---|---|
| RX0 | M22 | M21 | XCVR_0_RX0 |
| RX1 | T22 | T21 | XCVR_0_RX1 |
| RX2 | W20 | W19 | XCVR_0_RX2 |
| RX3 | AA20 | AA19 | XCVR_0_RX3 |
| TX0 | P22 | P21 | XCVR_0_TX0 |
| TX1 | V22 | V21 | XCVR_0_TX1 |
| TX2 | Y22 | Y21 | XCVR_0_TX2 |
| TX3 | AB22 | AB21 | XCVR_0_TX3 |
| REFCLK | R19 | R20 | XCVR_0A_REFCLK |

- PERST# is on T3 (GPIO181NB4, Bank4).
- The 50 MHz clock is on H7 (GPIO239PB5, which Libero puts in Bank5 at 3.30 V).
- The earlier comment's "RX0 M21" was the N leg. That confirms the schematic-text offset described above.

## The AXI slave (ss 4.A, builds 858-859)

Design 1670's DMA bus-masters into PF_PCIE through its AXI slave port. Build 858 read the parameter names from the core definition (`coredefs.txt`, PF_PCIE line). Build 859 configured them in a probe-only copy of the component (`fpga/core-probe/pcie-dma/PF_PCIE_C0.tcl`) and read the result back. Plan 4.B put these values into `fpga/pcie/components/PF_PCIE_C0.tcl` (commit 2ce54da). The components check, core-probe build 886, reads every one back from the real component (`SLAVE_STATE_TABLE_0` Enabled, `SLAVE_SIZE_TABLE_0` 4 GB, both address tables 0x0000, `CLASS_CODE` 0x108000), with the 29 `PCIESS_AXI_1_S_*` ports. The first full build with them is `pcie-regen` build 888: timing met, worst slack 4.077 ns on `clk_axi_100m`, 0 unconstrained paths.

**Parameters** (PCIE_1; PCIE_0 has the same set):

| Parameter | Default | Probe value (read back in 859) |
|---|---|---|
| `UI_PCIE_1_SLAVE_STATE_TABLE_0` .. `_7` | Disabled | table 0 Enabled |
| `UI_PCIE_1_SLAVE_SIZE_TABLE_0` .. `_7` | 4 KB | table 0 4 GB |
| `UI_PCIE_1_SLAVE_SOURCE_ADDRESS_TABLE_0` .. `_7` | 0x0000 | 0x0000 |
| `UI_PCIE_1_SLAVE_TRANS_ADDRESS_TABLE_0` .. `_7` | 0x0000 | 0x0000 |
| `UI_PCIE_1_CLASS_CODE` | 0x0000 | 0x108000 |
| `UI_PCIE_1_VENDOR_ID` / `_DEVICE_ID` | 0x11AA / 0x1556 | defaults kept (Q2398) |
| `UI_PCIE_1_SUB_VENDOR_ID` / `_SUB_SYSTEM_ID` / `_REVISION_ID` | 0x0000 | defaults kept |

- The slave has no separate enable parameter. The core's bus-interface condition turns on `PCIESS_AXI_1_S_*` when any `SLAVE_STATE_TABLE_n` is Enabled.
- The size is a free string parameter: the definition lists no choices, only the default `4 KB`. `4 GB` read back, but whether the generator accepts it as a window size is first proven when plan 4.B builds. The generator's register-level names behind the table are `AXI_SLAVE_PCIE_ATR_SIZE`, `_TRSL_ADDR_L` and `_TRSL_ADDR_U`.

**The slave's ports as configured (build 859):**

| Signal | Width | Notes |
|---|---|---|
| `AWADDR`, `ARADDR` | 32 | `DMA_ADDR_W` = 32 |
| `WDATA`, `RDATA` | 64 | `WSTRB` 8 |
| `AWID`, `ARID`, `BID`, `RID` | 4 | `DMA_ID_W` = 4; the DMA uses IDs 0-2 |
| `AWLEN`, `ARLEN` | 8 | AXI4 bursts up to 256 beats |
| `AWSIZE`, `ARSIZE` | 2 | 8-byte beats are size 3 |
| `AWBURST`, `ARBURST` | 2 | INCR only in our use |
| `BRESP`, `RRESP` | 2 | |

There are no `*LOCK`, `*CACHE`, `*PROT` or `*QOS` ports, so nothing to tie off. The `PCIE_1_S_WDERR` (input) and `PCIE_1_S_RDERR` (output) sideband pins were already present in env 2.B's configuration; plan 4.B ties the input low.

**Go/no-go for the DMA RTL (plan 1672, Task 2):** 64-bit data, 32-bit address, a 4-bit ID. All three hold, so `SsDmaTop` keeps design 1670's addressing and ID scheme.

**Unknown until hardware:** whether a window with source and translated base 0 really passes AXI addresses through as host bus addresses. That is plan 4.C's first bench check.

Whether `4 GB` generates as a window size: yes (core-probe build 886, `pcie-regen` build 888).

## Interrupts (ss 6.B)

How a fabric interrupt becomes an MSI on PF_PCIE 2.0.121, from Microchip's documents in the
`polarfire-splash-docs@v7` file set, build 912's initialisation report and core-probe builds 908
and 930. The design that uses it is design 1765, "Completion interrupts in the DMA". The wiring
is in `SsPcieIrq.sv` (plan 6.B).

| Fact | Source |
|---|---|
| `PCIE_1_INTERRUPT[7:0]` is an input: the fabric pulses a bit high to raise that interrupt source. Any bit can be used for MSI; bit 0 also for INTx. The hard block monitors it on `TL_CLK` | PolarFire PCIe User Guide DS50003188K, PCIESS port list |
| A local interrupt sets `ISTATUS_HOST.INT_REQUEST` (bits [31:24]; bit 24 for `INTERRUPT[0]`). The bridge sends an MSI (if the host enabled MSI, otherwise INTx) when `ISTATUS_HOST & IMASK_HOST` has a bit set. Writing 1 to a status bit clears it. `IMASK_HOST` resets to 0 | DS50003188K §4, "Configuration Registers"; register map V11, `pcie_bridge` rows 98–99 |
| Bridge offsets: `BRIDGE_VER` 0x000 (`PRODUCT_ID` [23:12] = 0x511), `IMASK_HOST` 0x188 (RW), `ISTATUS_HOST` 0x18C (RW1C). Controller PCIE_1's bridge is at fabric address **0x3008000** | register map V11, sheets `pcie_bridge` and `page_instances` (column BaseAddrFabric, `SERDES_0/PCIE1_BRDG`) |
| Libero leaves `IMASK_HOST` and `ISTATUS_HOST` at 0x00000000, so nothing is unmasked. `BRIDGE_VER` reads 0x02511154. `PCIE_PCI_IRQ_DW0` is 0x80000004 (`NUM_MSI_MSGS` 0: one vector) | build 912, `designer/SsPcieTop/Design_Initialization_Data_Report.txt`, `PCIE1_PCIE_BRIDGE` |
| With `UI_EXPOSE_PCIE_APBLINK_PORTS` true, PF_PCIE has an APB3 completer, `APB_S_*` (ports above). `APB_S_PCLK` runs at 50–125 MHz. It reaches the bridge registers (DMA, address translation, interrupt status). PCIe link and lane registers are behind DRI instead (`docs/hw/runs/hw-315-316.md`) | DS50003188K, PCIe configurator notes 3–4; core-probe builds 908 and 930 |
| Microchip's AN4597 demo reaches the same registers from the host through a 64 KB BAR0 and clears `ISTATUS_HOST` in its handler. Read for reference, not copied. Our BAR0 is 4 KB and maps only `SsDmaRegs` | `mpf_an4597_df.zip` (file set) |

So a pulse alone sends at most one MSI, ever: `IMASK_HOST` starts at 0, and a set `INT_REQUEST`
bit stays set. `SsPcieIrq` therefore writes `IMASK_HOST = 1 << 24` and `ISTATUS_HOST = 1 << 24`
over the APB link before each one-TL-cycle pulse. Whether the APB link's `PADDR` takes the
full fabric address (0x3008188) or only an offset is checked on the kit: `SsPcieIrq` reads
`BRIDGE_VER` after `PCIE_INIT_DONE` and reports `PRODUCT_ID` 0x511 in BAR0 `LINK[8]` (plan 6.B
Task 16). ss 4.C's parked `SsApbProbe` setup assumed the same full address (`fpga/pcie-diag`).

Not shown by any of these, and so not relied on: whether the bridge re-sends an MSI while a
masked-in status bit stays set (we always clear first), and whether `INTERRUPT` is edge- or
level-sampled (we drive one TL cycle from a TL-clocked flop, which either reading takes as one
event).

### Timing of the TL side (builds 931 and 932)

`SsPcieIrq`'s TL-side flops (`u_irq`: `trst_s`, `req_s`, `int_q`, `ack_q`) are the only fabric logic
on the TL clock. Both TL clocks reach them through `u_tlmux` (PF_NGMUX): 80 MHz `clk_tl_80m`
until `PCIE_INIT_DONE`, 125 MHz `clk_tl_125m` after. SmartTime therefore propagates both clocks to
every one of those flops and times paths launched by one and captured by the other.

**Build 931** (`e7d633b`) failed on exactly that, and on nothing else. From
`SsPcieTop_max_timing_multi_corner.xml`:

```
SET clk_tl_125m to clk_tl_80m
Path 1  u_irq/trst_s[1]:CLK  u_irq/int_q:ALn     delay 0.840  slack -8.190  arrival 11.135  required 2.945
Path 2  u_irq/trst_s[1]:CLK  u_irq/req_s[2]:ALn  delay 0.839  slack -8.189
...     (req_s[1], req_s[0], ack_q: the same)
```

The arrival runs from `txpll_isnt_0:DIV_CLK` through `u_tlmux/PF_NGMUX_C0_0/I_NGMUX:CLK1`. The
required time is an 80 MHz edge reached through the same mux's other input. The intra-clock paths
between the same flops met, with about 11 ns of slack. The AXI↔TL crossings (`req_q`→`req_s[0]`,
`ack_q`→`ack_s[0]`, `axi_rst_n`→`trst_s`) read "No Path": the existing asynchronous clock groups cut
them, and each lands on a two-flop synchroniser.

**Why cutting 80↔125 is right** (`a5414c4`, two `set_false_path` lines in `constraints/pcie.sdc`):
- The mux drives the flops from one clock at a time, so no real launch on one clock is captured by
  the other, except across the single switch at `PCIE_INIT_DONE`.
- PF_NGMUX is the glitch-free clock mux. It switches without a runt pulse, so the switch itself
  makes no short cycle. Its exact switching waveform is in Microchip's clocking guide, which isn't
  in our file set. We don't rely on it beyond "no runt pulse".
- Nothing is in flight across that switch. `SsPcieIrq` is reset by `axi_rst_n`, which `SsPcieTop`
  releases after `DEVICE_INIT_DONE` and the CCC lock. Our documents don't say whether that comes
  before or after `PCIE_INIT_DONE`. If it comes after, the TL flops are held in reset through the
  switch. If it comes before, `trst_s` has already settled at 1, and `req_q` hasn't toggled:
  `SsPcieIrq`'s AXI side waits in `S_INIT` for `PCIE_INIT_DONE`, then reads `BRIDGE_VER`, and only
  then serves `o_irq`, which needs a DMA completion. Either way, every TL flop holds a steady value
  through the switch. `trst_s` is a reset synchroniser, and
  `req_s` a two-flop synchroniser, so they would tolerate an odd edge there anyway.
- After the switch, every path is launched and captured on `clk_tl_125m`, and before it on
  `clk_tl_80m`. Both are still timed.
- `pcie-irq` (`verif/pcie/tb/ss_pcie_irq_tb.sv`) runs the switch in simulation: TL mode 0 starts at
  80 MHz and changes to 125 MHz at `PCIE_INIT_DONE`. Modes 1 and 2 hold 80 and 125 MHz throughout,
  all against the 100 MHz AXI clock (sim run 26062).

**Build 932** (`a5414c4`) met timing:

| Clock | Worst setup slack |
|---|---|
| `clk_axi_100m` | +3.475 ns |
| `clk_tl_80m` | +10.802 ns |
| `clk_tl_125m` | +6.767 ns |

- **Coverage:** every check is constrained (setup 3953 and recovery 1380, none unconstrained).
- **Clock crossings:** all six inter-clock sets read "No Path", and there are no max or min
  violations.
- **Utilisation:** 4LUT 3874 and DFF 2074, against build 912's 3713 and 1991.
- **Initialisation data:** the same as 912 (`IMASK_HOST` 0, `ISTATUS_HOST` 0,
  `PCIE_PCI_IRQ_DW0` 0x80000004).
