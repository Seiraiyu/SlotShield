# SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# make              build slotshield.ko against the running kernel (bc2, in a bench run: plan 6.C)
# make KDIR=<tree>  against another prepared kernel tree (drv-build on Subaya's host lane)
# make clean
KDIR ?= /lib/modules/$(shell uname -r)/build

all:
	$(MAKE) -C $(KDIR) M=$(CURDIR) modules

clean:
	$(MAKE) -C $(KDIR) M=$(CURDIR) clean

.PHONY: all clean
