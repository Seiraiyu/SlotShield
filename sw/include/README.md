# sw/include

Headers shared by everything on the host side: the bench tools (`sw/bench/`), the kernel driver
(`sw/driver/`) and the library (`sw/lib/`). Design 1765, "Shared headers".

| File | What | Written by |
|---|---|---|
| `ssdma_regs.h` | the DMA's register map, descriptor bits and error codes, every `rtl/dma/ssDmaPkg.sv` constant | `gen_regs.py` (bench-build checks it is fresh) |
| `ssmlkem_job.h` | the ML-KEM engine's job format, every `rtl/mlkem/ssMlkemPkg.sv` constant | `rtl/mlkem/tools/mlkem_prog.py` (mlkem-prog checks it is fresh) |
| `uapi/slotshield.h` | the driver's ioctl interface | by hand |
| `gen_regs.py` | the generator for `ssdma_regs.h` | — |

**Licence: `GPL-2.0-only OR Apache-2.0`** for every header, so the kernel module (GPL-2.0) and the
library (Apache-2.0) include the same file. Never edit a generated header: change the package and
rerun its generator.
