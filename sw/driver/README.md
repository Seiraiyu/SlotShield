# sw/driver

The SlotShield Linux kernel driver (ss 6). Empty until then.

**Licence: `GPL-2.0-only OR Apache-2.0`**, at the recipient's choice, with
`MODULE_LICENSE("GPL")` (design 1597, decided 2026-12-22). A kernel module
under Apache-2.0 alone would taint the kernel and couldn't use the GPL-only DMA
and PCI interfaces. The dual licence keeps the permissive terms open to anyone
who wants them. Every source file here starts with:

    // SPDX-FileCopyrightText: 2026 The SlotShield authors
    // SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0

The driver runs on the bench host `cox-worker-3`. A driver crash can take that
box down.
