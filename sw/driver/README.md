# sw/driver

The SlotShield Linux kernel driver, `slotshield.ko` (design 1765; plan 6.A). It owns the card's two
DMA rings and moves job packets between them and userspace through `/dev/slotshield<N>`. It reads
only each packet's tag, never its contents: framing ML-KEM jobs is libslotshield's job (`sw/lib`).

| File | Holds |
|------|-------|
| `ss_ring.c`, `ss_ring.h`, `ss_ring_os.h` | the ring core: reset, descriptors, bounce buffers, tags, deadlines, recovery. Pure C with no kernel calls, so `sw/lib`'s tests run it in userspace on the card fake |
| `ss_pci.c`, `ss_drv.h` | PCI probe and remove: the BAR0 ID check, the 32-bit DMA mask, the coherent buffers, the image probe |
| `ss_cdev.c` | the misc device: `SS_IOC_INFO`, `SS_IOC_SUBMIT`, `SS_IOC_REAP`, `poll()`; the completion thread |
| `Kbuild`, `Makefile` | `make KDIR=<kernel build dir>`; the UAPI is `../include/uapi/slotshield.h` |
| `KERNEL` | the upstream kernel `drv-build` compiles against (bc2's major.minor) |
| `probe-host.sh` | the read-only bc2 probe run by plan 6.A Task 2 |

Parameters: `ring_log2` (default 8: 256 jobs in flight), `job_timeout_ms` (1000), `poll_us`
(completion polling interval). Completion interrupts are plan 6.B; until then the driver polls.

The module has no `MODULE_DEVICE_TABLE`, so it never loads at boot: it's loaded by hand on bc2,
signed with the SlotShield MOK, through `drv-load` (plan 6.C). bc2 runs Secure Boot with kernel
lockdown, so an unsigned build will not load there.

**Licence: `GPL-2.0-only OR Apache-2.0`**, at the recipient's choice, with
`MODULE_LICENSE("GPL")` (design 1597, decided 2026-12-22). A kernel module
under Apache-2.0 alone would taint the kernel and couldn't use the GPL-only DMA
and PCI interfaces. The dual licence keeps the permissive terms open to anyone
who wants them. Every source file here starts with:

    // SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0
    // SPDX-FileCopyrightText: 2026 The SlotShield authors

with the identifier first, where `checkpatch.pl` looks for it (plan 6.A decision 4).

The driver runs on the bench host `cox-worker-3`. A driver crash can take that
box down.

**Not yet compiled.** `drv-build` (`ci/host/drv-build.sh`) builds the module with `W=1 -Werror`
and runs `checkpatch.pl --strict`, but the hosted host lane can't prepare a kernel tree yet
(subaya-platform #1207), so it sits in the `pending` set. The code was checked by reading;
its first compile is `ci/run drv-build` once #1207 is fixed.
