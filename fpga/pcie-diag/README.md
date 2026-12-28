# fpga/pcie-diag: the loopback image with a UART status line

Plan 1726 (ss 4.C), Task 9a. Bench run 312 found no PCIe device on bc2 after David's sitting: none of the empty root ports had a link. The loopback image (`fpga/pcie`, `SsPcieTop`) has no UART and no LEDs, and its LINK register can only be read once it enumerates, so nothing showed how far the endpoint got. This image is the same endpoint, and it prints that on the kit's console UART.

**This is a frozen ss 4.C diagnostic.** Its shell is a copy of `fpga/pcie` as it was at commit `0a161e3`, the TX PLL fix. `fpga/pcie` has moved on (ss 6.B's completion interrupt, ss 5.C's `SsPcieUser`), and this copy is deliberately not kept in step. To diagnose a link on today's shell, make a new copy rather than resyncing this one. `rtl/dma` is not copied: a new build compiles the current DMA.

## What it is

- **`SsPcieDiagTop.sv`** is `fpga/pcie/SsPcieTop.sv` as at `0a161e3`, with one addition, `SsPcieStatus`. Every added line is marked `pcie-diag`. The only other changes are the module name, the `BUILD_COMMIT` parameter, the `o_uart_tx` port, and two connections ss 6.B added when `SsDmaTop` gained interrupt ports (`i_irq_hw` tied to 0, `o_irq` left open). The TX PLL's `PLL_LOCK`, which `SsPcieTop` leaves open, feeds the status line; it is the lock's fabric copy (`fpga/pcie/CORES.md`), so the PCIe controller's own `TX_PLL_LOCK` connection is unchanged.
- **`rtl/SsPcieStatus.sv`** writes one 80-byte line at 115200 8N1 whenever PERST#, the TX PLL lock, PCIE_INIT_DONE or the LTSSM state changes, and at least once a second:

  ```
  PCIE t=0000002A build=1A2B3C4D perstn=1 txpll=1 pinit=1 ltssm=10 seen=0001000F
  ```

  `t` is in 10 ms ticks since reset. `seen` has bit n set once the LTSSM has been in state n. Field meanings are in the module's header. It runs on the AXI clock, which comes from the board's 50 MHz, so it prints whether or not the host or the PCIe REFCLK are there.
- **`components/`** are `fpga/pcie/components/` as at `0a161e3`, byte for byte, plus `PF_DRI_C0.tcl`. So PF_PCIE and its clocking are configured as in that commit's loopback image.
- **`constraints/`** are `fpga/pcie/constraints/` as at `0a161e3`, byte for byte, except `pcie.pdc`, which adds the UART pin R4 at its end. bring-up proved R4 on this kit (bench runs 189 and 190).

Check the copies against that commit (it prints one line, for `pcie.pdc`):

```sh
c=0a161e3
for f in $(git ls-tree -r --name-only $c fpga/pcie/components fpga/pcie/constraints); do
  git show $c:$f | cmp -s - fpga/pcie-diag/${f#fpga/pcie/} || echo "differs: $f"
done
```

The silicon agreed when the image was first built: build 899's `Design_Initialization_Data_Report` (PCIe controller, lanes, TX PLL) is identical to `pcie-regen`'s build 891's apart from its header. Both builds predate `0a161e3`, which changed the TX PLL in both images.

## Jobs

| Job | Set | What |
|---|---|---|
| `pcie-status` | nightly | `verif/pcie-diag/tb/ss_pcie_status_tb.sv`: every line byte for byte through a power-up sequence, the sticky `seen`, a glitch that starts no line, the heartbeat |
| `pcie-diag` | manual | the Libero build (Subaya App `pcie-diag`), sources `rtl/dma` and `fpga/bringup/rtl` (for `SsUartTx`) |
| `lint-sv` | pr | covers `fpga/pcie-diag/SsPcieDiagTop.sv` and `rtl/` by its globs |

## Reading it on the bench

Program it and listen with the bench runner's UART capture, as env 2.C's runs did with the bring-up image. The lines answer, in order: is PERST# released (`perstn=1`), does the TX PLL lock on the slot's REFCLK (`txpll=1`), did PCIE_INIT_DONE rise (`pinit=1`), and how far did the LTSSM get (`ltssm`, `seen`). The LTSSM numbers are PF_PCIE's own encoding. The run record that reads a capture says where its decoding comes from.
