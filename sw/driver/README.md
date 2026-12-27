# sw/driver

The SlotShield Linux kernel driver, `slotshield.ko` (design 1765; plan 6.A). It owns the card's two
DMA rings and moves job packets between them and userspace through `/dev/slotshield<N>`. It reads
only each packet's tag, never its contents: framing ML-KEM jobs is libslotshield's job (`sw/lib`).

| File | Holds |
|------|-------|
| `ss_ring.c`, `ss_ring.h`, `ss_ring_os.h` | the ring core: reset, descriptors, bounce buffers, tags, deadlines, recovery. Pure C with no kernel calls, so `sw/lib`'s tests run it in userspace on the card fake |
| `ss_pci.c`, `ss_drv.h` | PCI probe and remove: the BAR0 ID check, the 32-bit DMA mask, the coherent buffers, the image probe |
| `ss_cdev.c` | the misc device: `SS_IOC_INFO`, `SS_IOC_SUBMIT`, `SS_IOC_REAP`, `poll()`; the MSI's threaded handler and the completion thread |
| `Kbuild`, `Makefile` | `make KDIR=<kernel build dir>`; the UAPI is `../include/uapi/slotshield.h` |
| `KERNEL` | the upstream kernel `drv-build` compiles against (bc2's major.minor) |
| `probe-host.sh` | the read-only bc2 probe run by plan 6.A Task 2 |
| `70-slotshield.rules` | the udev rule bc2 installs: `/dev/slotshield<N>` is group `slotshield`, mode 0660 |
| `run-driver.sh`, `fetch-run.sh`, `run-driver_test.sh` | the bench script a Subaya bench run on bc2 runs (plan 6.C), its bootstrap, and its test against fakes |

Parameters: `ring_log2` (default 8: 256 jobs in flight), `job_timeout_ms` (1000), `poll_us`
(completion polling interval in poll mode), `irq` (bool, default 1: use the card's MSI when its
image is register map v3; 0 forces poll mode).

Interrupt mode (plan 6.B), on a v3 image: the MSI's threaded handler reaps, clears `IRQ_PEND`,
reads it back and reaps again; the kernel thread reaps every 10 ms while jobs are in flight, as a
watchdog for deadlines and lost MSIs. Poll mode on a v2 image, with `irq=0`, or if the MSI can't be
set up; the probe log names the mode. `SS_IOC_INFO` reports `mode` and `irqs`.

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

`drv-build` (`ci/host/drv-build.sh`, in `pr`) builds the module with `W=1 -Werror` against the
kernel in `KERNEL` and runs `checkpatch.pl --strict`. It checks compiling and style only: with no
`vmlinux` there's no kernel `Module.symvers` to resolve symbols against, so that check is the
real build on bc2 (plan 6.C).
