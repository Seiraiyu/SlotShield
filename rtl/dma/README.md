# rtl/dma

ss 4's scatter-gather DMA (design 1670): our own SystemVerilog, written from the AMBA AXI4 specification and design 1670. No third-party RTL; Microchip's PF_PCIE is generated from configuration under `fpga/`, never copied here.

**Status: verified in UVM on RyuSim (frontdoor only) and plain SV.** The UVM environment `verif/dma/uvm/` (plan 1672 Tasks 13–18) and every `dma-plain-*` scenario are green on RyuSim 2.4.2-9b1369c (re-proved in ss 2W: `ci/README.md`, "ss 2W results"; first on 2.4.1-44e4a2d); `dma-smoke` is the block's `pr` check, the rest run `nightly` (runs in `ci/README.md`, "ss 4.A.0 results" and "ss 4.A results"). Integrated in `fpga/pcie/SsPcieTop` behind PF_PCIE (`pcie-regen` build 890, timing met; "ss 4.B results"); on the kit: Gen2 x4, loopback green, 404 MB/s each way, 119,582 pkt/s (plan 4.C, build 912, bench runs 325–331). Under 2.4.0 the plain runs were red from [RyuSimAlt #901](https://github.com/Seiraiyu/RyuSimAlt/issues/901), a simulator scheduling bug, not ours.

| File | What it is |
|------|------------|
| `ssDmaPkg.sv` | the shared numbers: descriptor layout, status bits, error codes, register word indices, AXI IDs, the burst-size rule and the descriptor check |
| `SsDmaFifo.sv` | a show-ahead FIFO of 64-bit beats plus TLAST, always LSRAM (an attribute; `rtl/mlkem/README.md`, "Reading a word just written"); used for H2C's read buffer, C2H's write buffer and the loopback |
| `SsDmaRegs.sv` | the BAR0 register block, an AXI4 slave behind PF_PCIE's AXI master; replaced env 2.B's `SsPcieAxiResp` in plan 4.B |
| `SsDmaH2c.sv` | host-to-card channel: fetch descriptor, check it, read its buffer in credit-limited bursts, stream it out, write status back |
| `SsDmaC2h.sv` | card-to-host channel: fetch descriptor, check it, fill its buffer from the stream in write bursts sized from whole packets, write status back |
| `SsDmaAxiMux.sv` | shares PF_PCIE's one AXI slave port between the channels (round-robin; W bursts never interleave; R and B routed by ID) and holds the declassification point |
| `SsDmaLoop.sv` | ss 4's loopback: the H2C stream into the C2H stream through one 16 KiB FIFO. `fpga/pcie/SsPcieUser.sv` puts it in the loopback image; the engine image's own `SsPcieUser` (`fpga/mlkem-image/`) puts `SsMlkemTop` there instead |
| `SsDmaTop.sv` | the top plan 4.B instantiates: BAR0 slave port, DMA master port, the stream pair, and `o_clr` (soft reset) |

**Register map and descriptor format:** the numbers live in `ssDmaPkg.sv`, and design 1670 ("Register map", "Descriptor and ring format") explains them. In short:
- BAR0 holds ID (`SSPC` v3), SCRATCH, LINK, CTRL (enables, soft reset), STATUS, CYCLES, IRQ_EN (0x038) and IRQ_PEND (0x040, write 1 to clear), plus one block per channel at 0x100 (H2C) and 0x200 (C2H): ring BASE, LOG2, TAIL, HEAD, BYTES, BUSY and ERR.
- A descriptor error halts its channel and clears that channel's CTRL enable; only the soft reset (CTRL[8]) recovers. The soft reset waits until neither channel has anything on the AXI port (no request, burst, W beat or response owed), then clears.
- **Known weakness, for ss 7's design:** C2H can't leave a data burst (`S_DW`) without data. It starts a burst only for beats its FIFO holds, so in a correct design it always has them. But if a fault ever broke that count, C2H would never go quiet, the soft reset would wait for it for ever, and only programming the card again would recover it. A bounded wait or a forced clear needs an answer for the AXI burst left open, so ss 5 records it and doesn't change it (PR #84 review, finding 1).
- The soft reset empties the two FIFOs by their counts. Their RAMs keep the last words that passed through, requests and answers included, until later traffic overwrites them.
- Rings live in host memory: 32-byte descriptors with the status written back in place. The host polls them, or since v3 waits for an interrupt (below).

**Interrupts (v3, ss 6.B):**
- `IRQ_PEND[0]` is set when C2H writes back the status of an EOP descriptor and the write's response is OKAY: a packet has come back. `IRQ_PEND[1]` is set on the rising edge of a halt on either channel.
- `o_irq` is one cycle per rising edge of `|(IRQ_PEND & IRQ_EN)`. While a bit stays pending, more completions make no new pulse. The host reaps the ring, clears `IRQ_PEND`, reads it back, then reaps again. A completion that lands after the clear raises the level again and gives a new pulse.
- A write-1-to-clear wins over a set in the same cycle. That set's completion is already in host memory, and the host's reap after the clear finds it. If the set won, the bit would stay pending with nothing new behind it, and a later completion would make no new edge, so no MSI. The host's poll fallback would then be the only way out.
- `LINK[15:8]` reads `i_irq_hw`. In the `pcie-regen` shell that is `SsPcieIrq`'s status (`fpga/pcie/CORES.md`, "Interrupts"), so the host can see whether the bridge's mask was set and whether the pulses were sent.
- The soft reset (CTRL[8]) clears both registers.

**Clocking:** one clock, the 100 MHz AXI clock that `SsPcieTop` runs BAR0 on. There's no clock crossing inside the DMA.

**Constant time and the one declassification point** (design 1670, "Secrets and constant time"):
- Payload nets end in `_sec`. Pointers, counts, lengths, addresses and IDs are public, and no `if`, `case`, `?:`, FSM transition or address depends on a `_sec` net. The four greps in `docs/coding-standard.md` check this.
- PF_PCIE's AXI read data carries both descriptors (public) and H2C payload (secret). `SsDmaAxiMux` assigns it to the public `o_desc_rdata`, masked to zero except on a valid R beat whose public AXI ID marks a descriptor fetch, so payload never reaches the public net. The channels read it only in their descriptor states. This is the only such line in `rtl/dma/`, and the coding standard records the waiver.
- The bench backs this up by running two copies of the DMA in lockstep with different payloads and comparing every public control signal on every cycle (`verif/dma/tb/ss_dma_tb.sv`). `neg-dma-plain-leak` shows that check catching a payload-dependent stall.
