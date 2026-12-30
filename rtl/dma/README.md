# rtl/dma

ss 4's scatter-gather DMA (design 1670): our own SystemVerilog, written from the AMBA AXI4 specification and design 1670. No third-party RTL; Microchip's PF_PCIE is generated from configuration under `fpga/`, never copied here.

**Status: verified in UVM on RyuSim (frontdoor only) and plain SV.** The UVM environment `verif/dma/uvm/` (plan 1672 Tasks 13–18) and every `dma-plain-*` scenario are green on RyuSim 2.4.2-9b1369c (re-proved in ss 2W: `ci/README.md`, "ss 2W results"; first on 2.4.1-44e4a2d); `dma-smoke` is the block's `pr` check, the rest run `nightly` (runs in `ci/README.md`, "ss 4.A.0 results" and "ss 4.A results"). Integrated in `fpga/pcie/SsPcieTop` behind PF_PCIE (`pcie-regen` build 890, timing met; "ss 4.B results"); on the kit: Gen2 x4, loopback green, 404 MB/s each way, 119,582 pkt/s (plan 4.C, build 912, bench runs 325–331). Under 2.4.0 the plain runs were red from [RyuSimAlt #901](https://github.com/Seiraiyu/RyuSimAlt/issues/901), a simulator scheduling bug, not ours.

| File | What it is |
|------|------------|
| `ssDmaPkg.sv` | the shared numbers: descriptor layout, status bits, error codes, register word indices, AXI IDs, the burst-size rule and the descriptor check |
| `SsDmaFifo.sv` | a show-ahead FIFO of 64-bit beats plus TLAST, always LSRAM (an attribute; `rtl/mlkem/README.md`, "Reading a word just written"); used for H2C's read buffer, C2H's write buffer and the loopback |
| `SsDmaRegs.sv` | the BAR0 register block, an AXI4 slave behind PF_PCIE's AXI master; replaced env 2.B's `SsPcieAxiResp` in plan 4.B |
| `SsDmaFetch.sv` | reads descriptors ahead of their use, up to eight in one burst, checks each and queues it with its error, if any; one per channel (ss 7.C) |
| `SsDmaH2c.sv` | host-to-card channel: takes descriptors from its `SsDmaFetch`, reads their buffers in credit-limited bursts, streams them out and writes each status back. The next buffer's reads start while the last one's are in flight |
| `SsDmaC2h.sv` | card-to-host channel: takes descriptors from its `SsDmaFetch`, fills their buffers from the stream in write bursts sized from whole packets, and writes each status once its own data is answered for. The next buffer's data goes out meanwhile |
| `SsDmaAxiMux.sv` | shares PF_PCIE's one AXI slave port between the channels (round-robin; W bursts never interleave; R and B routed by ID) and holds the declassification point |
| `SsDmaLoop.sv` | ss 4's loopback: the H2C stream into the C2H stream through one 16 KiB FIFO. `fpga/pcie/SsPcieUser.sv` puts it in the loopback image; the engine image's own `SsPcieUser` (`fpga/mlkem-image/`) puts `SsMlkemTop` there instead |
| `SsDmaTop.sv` | the top plan 4.B instantiates: BAR0 slave port, DMA master port, the stream pair, and `o_clr` (soft reset) |

**Register map and descriptor format:** the numbers live in `ssDmaPkg.sv`, and design 1670 ("Register map", "Descriptor and ring format") explains them. In short:
- BAR0 holds ID (`SSPC` v4), SCRATCH, LINK, CTRL (enables, soft reset), STATUS, CYCLES, IRQ_EN (0x038), IRQ_PEND (0x040, write 1 to clear) and IRQ_HOLD (0x048, microseconds), plus one block per channel at 0x100 (H2C) and 0x200 (C2H): ring BASE, LOG2, TAIL, HEAD, BYTES, BUSY and ERR. 0x300–0x3FF is kept for ss 7.D's dispatcher and reads 0.
- A descriptor error halts its channel and clears that channel's CTRL enable; only the soft reset (CTRL[8]) recovers. The soft reset waits until neither channel has anything on the AXI port (no request, burst, W beat or response owed), then clears.
- **A C2H burst can't hang the card** (ss 7.C). C2H starts a burst only for beats its FIFO holds, so its data is always there. If a fault ever broke that count, the burst would wait for ever, and so would the soft reset; before ss 7.C only programming the card again helped (PR #84 review, finding 1). Now a burst that has waited 1,024 cycles is finished with zeros, its descriptor gets `ERR_STARVED` (6), the channel halts, and the soft reset works. The zeros stay inside that descriptor's own buffer. `dma-starve` shows it.
- The soft reset empties the two FIFOs by their counts. Their RAMs keep the last words that passed through, requests and answers included, until later traffic overwrites them.
- Rings live in host memory: 32-byte descriptors with the status written back in place. The host polls them, or since v3 waits for an interrupt (below).

**Reading ahead (ss 7.C, design 1828).** PF_PCIE takes four reads at a time and each took about 2.5 µs on the kit, so a DMA that waits for one read before it asks for the next spends most of its time waiting. ss 4's did, three times a job.
- **Descriptors come eight at a time,** in one read per aligned group of eight slots. A batch ends at TAIL, so the card reads only descriptors the host has posted, and an aligned group never crosses the ring's end or a 4 KiB boundary.
- **The next packet starts early.** H2C asks for the next buffer while the last one is on its way. Its read buffer has room for every beat it has asked for.
- **Statuses don't hold up data.** A status is written once every write into *its own* buffer has been answered. So a DONE slot's data is always in host memory.
- **Order.** Statuses are written in ring order. An earlier write can still be reported as failed after a later status is already in memory: HEAD then stays at the failed one, and the channel halts. A driver that reaps in ring order never sees the later one first.
- **Errors take their turn.** A bad descriptor inside a batch is found when it is read, but acted on only when every descriptor before it has finished. None after it gets a status.

**Interrupts (v3, ss 6.B; the hold-off is v4, ss 7.C):**
- `IRQ_PEND[0]` is set when C2H writes back the status of an EOP descriptor and the write's response is OKAY: a packet has come back. `IRQ_PEND[1]` is set on the rising edge of a halt on either channel.
- `o_irq` is one cycle per rising edge of `|(IRQ_PEND & IRQ_EN)`. While a bit stays pending, more completions make no new pulse. The host clears `IRQ_PEND`, reads it, then reaps the ring. The read makes sure the clear has reached the card before the host looks at memory, and it pushes every status already on the link into memory. (PF_PCIE may still hold one it has accepted: `sw/driver/README.md`, "One register read an interrupt".) A completion that lands after the clear raises the level again and gives a new pulse.
- **`IRQ_HOLD`** (0x048, bits [9:0], microseconds; 0 after reset, which is v3's behaviour) spaces interrupts out. After one, the next waits until the hold-off is over. An edge in that time is owed and goes out then, unless the host clears `IRQ_PEND` first: it has then seen the completions. The first answer after a quiet time interrupts at once, so low-load latency doesn't pay for it.
- A write-1-to-clear wins over a set in the same cycle. PF_PCIE has that set's status by then, and the host's reap after the clear finds it. If the set won, the bit would stay pending with nothing new behind it, and a later completion would make no new edge, so no MSI. The host's poll fallback would then be the only way out.
- `LINK[15:8]` reads `i_irq_hw`. In the `pcie-regen` shell that is `SsPcieIrq`'s status (`fpga/pcie/CORES.md`, "Interrupts"), so the host can see whether the bridge's mask was set and whether the pulses were sent.
- The soft reset (CTRL[8]) clears all three registers.

**Clocking:** one clock, the 100 MHz AXI clock that `SsPcieTop` runs BAR0 on. There's no clock crossing inside the DMA.

**Constant time and the one declassification point** (design 1670, "Secrets and constant time"):
- Payload nets end in `_sec`. Pointers, counts, lengths, addresses and IDs are public, and no `if`, `case`, `?:`, FSM transition or address depends on a `_sec` net. The four greps in `docs/coding-standard.md` check this.
- PF_PCIE's AXI read data carries both descriptors (public) and H2C payload (secret). `SsDmaAxiMux` assigns it to the public `o_desc_rdata`, masked to zero except on a valid R beat whose public AXI ID marks a descriptor fetch, so payload never reaches the public net. The channels read it only in their descriptor states. This is the only such line in `rtl/dma/`, and the coding standard records the waiver.
- The bench backs this up by running two copies of the DMA in lockstep with different payloads and comparing every public control signal on every cycle (`verif/dma/tb/ss_dma_tb.sv`). `neg-dma-plain-leak` shows that check catching a payload-dependent stall.
