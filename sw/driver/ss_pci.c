// SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0
// SPDX-FileCopyrightText: 2026 The SlotShield authors
/*
 * ss_pci.c: the SlotShield driver's PCI side (design 1765). It binds the card, checks the image by
 * BAR0's ID register, allocates the rings and bounce buffers in 32-bit DMA memory, starts the ring
 * core, the MSI when the image has one (plan 6.B) and the kernel thread, and registers
 * /dev/slotshield<N>. Remove fails every job in flight with ENODEV, stops the card, frees what
 * probe allocated, and leaves open files returning ENODEV until they close.
 *
 * There is deliberately no MODULE_DEVICE_TABLE: without a modalias nothing auto-loads this module,
 * so it runs only when a bench run loads it (design 1765, "The module never loads at boot"). Once
 * loaded, though, its id_table binds the card at once if no other driver has it.
 */
#include <linux/delay.h>
#include <linux/dma-mapping.h>
#include <linux/idr.h>
#include <linux/interrupt.h>
#include <linux/io.h>
#include <linux/kthread.h>
#include <linux/ktime.h>
#include <linux/module.h>
#include <linux/pci.h>
#include <linux/sizes.h>
#include <linux/slab.h>

#include "ss_drv.h"
#include "ssdma_regs.h"
#include "uapi/slotshield.h"

static unsigned int ring_log2 = 8;
module_param(ring_log2, uint, 0444);
MODULE_PARM_DESC(ring_log2, "jobs in flight per card: 2^ring_log2, 1 to 12 (default 8)");

static unsigned int job_timeout_ms = 1000;
module_param(job_timeout_ms, uint, 0444);
MODULE_PARM_DESC(job_timeout_ms, "a job not back in this time resets the card (default 1000)");

static bool use_irq = true;
module_param_named(irq, use_irq, bool, 0444);
MODULE_PARM_DESC(irq, "use the card's MSI on a v3 or v4 image; 0 forces poll mode (default 1)");

static unsigned int irq_hold_us = 20;
module_param(irq_hold_us, uint, 0444);
MODULE_PARM_DESC(irq_hold_us,
		 "v4 image: least microseconds between two interrupts, 0 to 1023 (default 20)");

static DEFINE_IDA(ss_ida);

static_assert(SS_RING_IMAGE_LOOPBACK == SS_IMAGE_LOOPBACK);
static_assert(SS_RING_IMAGE_ENGINE == SS_IMAGE_ENGINE);
static_assert(SS_RING_BUF_BYTES == SS_MAX_JOB_BYTES);

static u64 ss_mmio_rd(void *ctx, u32 off)
{
	struct ssd *d = ctx;
	u64 t = ss_t0(d), v = readq(d->bar + off);

	ss_t1(&d->t.mmio_ns, t);
	ss_tn(d, &d->t.mmio_reads, 1);
	return v;
}

static void ss_mmio_wr(void *ctx, u32 off, u64 val)
{
	struct ssd *d = ctx;

	writeq(val, d->bar + off);
}

static u64 ss_now(void *ctx)
{
	return ktime_get_ns();
}

static void ss_delay(void *ctx, unsigned int us)
{
	usleep_range(us, us * 2);
}

/*
 * Ends the card's DMA (plan 6.D Task 20). Clearing the bus-master bit stops new requests, but
 * pci_clear_master() doesn't read back, and a config write's completion may overtake writes
 * the card sent before it. pci_wait_for_pending_transaction() starts with a config read,
 * whose completion may not (relaxed and ID-based ordering are off, ss_strict_order()), and
 * then waits for the card's outstanding reads. After it the buffers can be wiped or freed.
 * Sleeps, up to 0.7 s if the card is gone.
 */
static void ss_dma_off(void *ctx)
{
	struct ssd *d = ctx;

	pci_clear_master(d->pdev);
	if (!pci_wait_for_pending_transaction(d->pdev))
		dev_warn(&d->pdev->dev, "the card still shows a read pending, or is gone\n");
}

/*
 * Lets the card do DMA: ss_ring_init() calls it once the soft reset has finished (plan 6.D Task
 * 20). A card an earlier load left stuck may still hold a write to memory that load has freed.
 * With the bus-master bit off it can't send it; if its soft reset then times out, probe fails and
 * the bit was never on. One case is left: the PCIe guide lets PF_PCIE accept a write before
 * sending it, so the reset could finish with the write still inside PF_PCIE. So reprogram a stuck
 * card, don't reload the driver on it. Nothing in probe needs the bit earlier: MMIO doesn't, and
 * the MSI comes after ss_ring_init().
 */
static void ss_dma_on(void *ctx)
{
	struct ssd *d = ctx;

	pci_set_master(d->pdev);
}

/*
 * No relaxed or ID-based ordering from the card (plan 6.D Task 20). The kernel leaves relaxed
 * ordering on, and Microchip's PCIe guide doesn't say if PF_PCIE ever asks for it. We need strict
 * order twice: a response must be in memory before the status that announces it, and ss_dma_off()'s
 * read must push every write ahead of it.
 */
static void ss_strict_order(struct pci_dev *pdev)
{
	pcie_capability_clear_word(pdev, PCI_EXP_DEVCTL, PCI_EXP_DEVCTL_RELAX_EN);
	pcie_capability_clear_word(pdev, PCI_EXP_DEVCTL2,
				   PCI_EXP_DEVCTL2_IDO_REQ_EN | PCI_EXP_DEVCTL2_IDO_CMP_EN);
}

static void ss_free_dma(struct ssd *d)
{
	struct device *dev = &d->pdev->dev;
	u32 n = 1u << ring_log2, i;
	int ch;

	for (ch = 0; ch < 2; ch++) {
		for (i = 0; d->mem.buf[ch] && i < n; i++) {
			if (!d->mem.buf[ch][i])
				continue;
			memzero_explicit(d->mem.buf[ch][i], SS_RING_BUF_BYTES);
			dma_free_coherent(dev, SS_RING_BUF_BYTES, d->mem.buf[ch][i],
					  (dma_addr_t)d->mem.buf_bus[ch][i]);
		}
		kfree(d->mem.buf[ch]);
		kfree(d->mem.buf_bus[ch]);
		if (d->mem.desc[ch])
			dma_free_coherent(dev, (size_t)n * SSDMA_DESC_BYTES, d->mem.desc[ch],
					  (dma_addr_t)d->mem.desc_bus[ch]);
	}
	for (i = 0; i < SS_SPARES; i++) {
		if (!d->spare[i])
			continue;
		memzero_explicit(d->spare[i], SS_RING_BUF_BYTES);
		dma_free_coherent(dev, SS_RING_BUF_BYTES, d->spare[i], (dma_addr_t)d->spare_bus[i]);
		d->spare[i] = NULL;
	}
	kfree(d->jobs);
	d->jobs = NULL;
	memset(&d->mem, 0, sizeof(d->mem));
}

/*
 * Descriptor rings and one 4 KiB bounce buffer per slot, each its own coherent allocation, so
 * nothing needs a large contiguous block. dma_alloc_coherent() aligns to the allocation's page
 * order, which gives the ring bases the 4 KiB alignment ss 4 requires.
 */
static int ss_alloc_dma(struct ssd *d)
{
	struct device *dev = &d->pdev->dev;
	u32 n = 1u << ring_log2, i;
	dma_addr_t bus;
	int ch;

	d->jobs = kcalloc(n, sizeof(*d->jobs), GFP_KERNEL);
	if (!d->jobs)
		return -ENOMEM;
	for (ch = 0; ch < 2; ch++) {
		d->mem.desc[ch] = dma_alloc_coherent(dev, (size_t)n * SSDMA_DESC_BYTES, &bus,
						     GFP_KERNEL);
		if (!d->mem.desc[ch])
			return -ENOMEM;
		d->mem.desc_bus[ch] = bus;
		d->mem.buf[ch] = kcalloc(n, sizeof(*d->mem.buf[ch]), GFP_KERNEL);
		d->mem.buf_bus[ch] = kcalloc(n, sizeof(*d->mem.buf_bus[ch]), GFP_KERNEL);
		if (!d->mem.buf[ch] || !d->mem.buf_bus[ch])
			return -ENOMEM;
		for (i = 0; i < n; i++) {
			d->mem.buf[ch][i] = dma_alloc_coherent(dev, SS_RING_BUF_BYTES, &bus,
							       GFP_KERNEL);
			if (!d->mem.buf[ch][i])
				return -ENOMEM;
			d->mem.buf_bus[ch][i] = bus;
		}
	}
	/* SUBMIT's spares (ss 7.C): ss_ring_post() trades them for the slots' own */
	for (i = 0; i < SS_SPARES; i++) {
		d->spare[i] = dma_alloc_coherent(dev, SS_RING_BUF_BYTES, &bus, GFP_KERNEL);
		if (!d->spare[i])
			return -ENOMEM;
		d->spare_bus[i] = bus;
	}
	return 0;
}

static const char *ss_image_name(int image)
{
	if (image == SS_IMAGE_ENGINE)
		return "engine";
	if (image == SS_IMAGE_LOOPBACK)
		return "loopback";
	return "unknown";
}

/*
 * Interrupt mode (plan 6.B): one MSI vector, a threaded handler, IRQ_EN for C2H completions and
 * halts. Returns 0, or a negative errno with nothing left allocated (the card stays in poll mode).
 */
static int ss_irq_on(struct ssd *d)
{
	struct pci_dev *pdev = d->pdev;
	int ret;

	if (d->ring.version < 3)
		return -EOPNOTSUPP;
	ret = pci_alloc_irq_vectors(pdev, 1, 1, PCI_IRQ_MSI);
	if (ret < 0)
		return ret;
	ret = pci_irq_vector(pdev, 0);
	if (ret < 0)
		goto err_vec;
	d->irq = ret;
	ret = request_threaded_irq(d->irq, NULL, ss_irq_thread, IRQF_ONESHOT, d->name, d);
	if (ret)
		goto err_vec;
	mutex_lock(&d->lock);
	if (d->ring.version >= 4 &&
	    ss_ring_irq_hold(&d->ring, min(irq_hold_us, SS_RING_HOLD_MAX)))
		dev_warn(&pdev->dev, "no interrupt hold-off\n");
	ret = ss_ring_irq_enable(&d->ring, SSDMA_IRQ_C2H | SSDMA_IRQ_HALT);
	mutex_unlock(&d->lock);
	if (ret) {
		free_irq(d->irq, d);
		goto err_vec;
	}
	return 0;
err_vec:
	d->irq = 0;
	pci_free_irq_vectors(pdev);
	return ret;
}

/* After the card is quiet (ss_mark_dead's soft reset) and the thread has stopped */
static void ss_irq_off(struct ssd *d)
{
	if (!d->irq)
		return;
	free_irq(d->irq, d);
	d->irq = 0;
	pci_free_irq_vectors(d->pdev);
}

/*
 * ss_ring_id_check()'s one reset, when BAR0's ID reads all ones (bench runs 351 and 354: after
 * vfio-pci releases the card, its MMIO reads all ones until a bus reset). The card's only reset
 * method is a secondary bus reset (reset_method "bus"; its PM reset is out, as it advertises
 * NoSoftRst+), so reset only when that touches nothing but this function: alone on a bus below
 * a bridge, not a bridge itself and single-function. The kernel's bus and slot resets check the
 * same and return -ENOTTY otherwise; this refuses first, so nothing else is ever reset. Probe
 * holds the device lock, as pci_reset_function_locked() needs. That sets D0, saves config space,
 * resets and restores it, so the BAR address, the memory enable and the iomap hold afterwards.
 * Unlike pci_reset_function(), it doesn't take the config-access lock of the bridge above, so the
 * kernel logs "unlocked secondary bus reset" once per boot. Taking that bridge's locks here, inside
 * probe, would invert pci_reset_function()'s lock order (bridge before device), so we don't.
 */
static int ss_id_reset(void *ctx)
{
	struct ssd *d = ctx;
	struct pci_dev *pdev = d->pdev;
	struct pci_bus *bus = pdev->bus;

	if (pci_is_root_bus(bus) || !bus->self || pdev->subordinate || pdev->multifunction ||
	    !list_is_singular(&bus->devices))
		return -ENOTTY;
	return pci_reset_function_locked(pdev);
}

static int ss_probe(struct pci_dev *pdev, const struct pci_device_id *id)
{
	struct ss_id_check idc;
	struct ssd *d;
	int ret;

	if (ring_log2 < 1 || ring_log2 > 12)
		return -EINVAL;
	d = kzalloc_obj(*d, GFP_KERNEL);
	if (!d)
		return -ENOMEM;
	kref_init(&d->kref);
	mutex_init(&d->lock);
	mutex_init(&d->sub);
	INIT_LIST_HEAD(&d->files);
	INIT_LIST_HEAD(&d->wakes);
	init_waitqueue_head(&d->kick);
	d->pdev = pdev;

	ret = pci_enable_device(pdev);
	if (ret)
		goto err_free;
	/* off until the soft reset has finished (ss_dma_on()), whoever had the card before */
	pci_clear_master(pdev);
	ret = pci_request_region(pdev, 0, KBUILD_MODNAME);
	if (ret)
		goto err_disable;
	if (pci_resource_len(pdev, 0) < SZ_4K) {
		ret = -ENODEV;
		goto err_region;
	}
	d->bar = pci_iomap(pdev, 0, SZ_4K);
	if (!d->bar) {
		ret = -ENOMEM;
		goto err_region;
	}
	ret = ss_ring_id_check(ss_mmio_rd, ss_id_reset, d, &idc);
	if (idc.reset_tried && idc.reset_rc)
		dev_info(&pdev->dev, "BAR0 ID read %016llx; function reset: %d; not read again\n",
			 idc.first, idc.reset_rc);
	else if (idc.reset_tried)
		dev_info(&pdev->dev, "BAR0 ID read %016llx; function reset: 0; reread: %016llx\n",
			 idc.first, idc.second);
	d->bar0_id = idc.second;
	if (ret < 0) {
		dev_info(&pdev->dev, "BAR0 ID %016llx is not a SlotShield image; not binding\n",
			 d->bar0_id);
		ret = -ENODEV;
		goto err_unmap;
	}
	ret = dma_set_mask_and_coherent(&pdev->dev, DMA_BIT_MASK(32));
	if (ret)
		goto err_unmap;
	ss_strict_order(pdev);
	ret = ss_alloc_dma(d);
	if (ret)
		goto err_dma;

	d->plat.ctx = d;
	d->plat.rd = ss_mmio_rd;
	d->plat.wr = ss_mmio_wr;
	d->plat.now_ns = ss_now;
	d->plat.delay_us = ss_delay;
	d->plat.done = ss_cdev_done;
	d->plat.dma_off = ss_dma_off;
	d->plat.dma_on = ss_dma_on;
	mutex_lock(&d->lock);
	ret = ss_ring_init(&d->ring, &d->plat, &d->mem, d->jobs, ring_log2,
			   (u64)job_timeout_ms * NSEC_PER_MSEC);
	if (ret) {
		mutex_unlock(&d->lock);
		dev_err(&pdev->dev,
			"the card did not start: %d, STATUS %llx; reprogram it before loading the driver again\n",
			ret, ss_mmio_rd(d, SSDMA_OFF_R_STATUS));
		goto err_dma;
	}
	ret = ss_ring_probe_image(&d->ring);
	mutex_unlock(&d->lock);
	if (ret < 0) {
		dev_err(&pdev->dev, "the card did not answer its probe job: %d\n", ret);
		goto err_ring;
	}
	d->image = ret;

	ret = ida_alloc(&ss_ida, GFP_KERNEL);
	if (ret < 0)
		goto err_ring;
	d->index = ret;
	snprintf(d->name, sizeof(d->name), "slotshield%d", d->index);
	if (use_irq) {
		ret = ss_irq_on(d);
		if (ret == -EOPNOTSUPP)
			dev_info(&pdev->dev, "register map v%d has no interrupt; poll mode\n",
				 d->ring.version);
		else if (ret)
			dev_warn(&pdev->dev, "no MSI (%d); poll mode\n", ret);
	}
	d->thread = kthread_run(ss_thread, d, "%s", d->name);
	if (IS_ERR(d->thread)) {
		ret = PTR_ERR(d->thread);
		goto err_irq;
	}
	d->misc.minor = MISC_DYNAMIC_MINOR;
	d->misc.name = d->name;
	d->misc.fops = &ss_fops;
	d->misc.mode = 0660;
	d->misc.parent = &pdev->dev;
	pci_set_drvdata(pdev, d);
	ret = misc_register(&d->misc);
	if (ret)
		goto err_thread;
	dev_info(&pdev->dev, "%s: SSPC v%d, %s image, %u slots, %s mode, hold-off %u us\n", d->name,
		 d->ring.version, ss_image_name(d->image), d->ring.n,
		 d->irq ? "interrupt" : "poll", d->ring.irq_hold_us);
#ifdef SS_DEBUG
	dev_info(&pdev->dev,
		 "%s: debug build: the SS_IOC_DBG_* ioctls are available\n",
		 d->name);
#endif
	return 0;

err_thread:
	kthread_stop(d->thread);
err_irq:
	ss_irq_off(d);
	ida_free(&ss_ida, d->index);
err_ring:
	mutex_lock(&d->lock);
	ss_stop_card(d);
	mutex_unlock(&d->lock);
err_dma:
	ss_dma_off(d);			/* no DMA once the memory goes */
	ss_free_dma(d);
err_unmap:
	pci_iounmap(pdev, d->bar);
err_region:
	pci_release_region(pdev, 0);
err_disable:
	pci_disable_device(pdev);
err_free:
	kfree(d);
	return ret;
}

static void ss_remove(struct pci_dev *pdev)
{
	struct ssd *d = pci_get_drvdata(pdev);

	misc_deregister(&d->misc);
	kthread_stop(d->thread);
	mutex_lock(&d->lock);
	ss_mark_dead(d);		/* the soft reset also clears IRQ_EN */
	mutex_unlock(&d->lock);
	ss_irq_off(d);			/* waits for a running handler, which sees dead */
	mutex_lock(&d->sub);		/* a SUBMIT still copying into a spare finishes first */
	mutex_lock(&d->lock);
	ss_dma_off(d);			/* already so since ss_mark_dead(); cheap to repeat */
	ss_free_dma(d);
	mutex_unlock(&d->lock);
	mutex_unlock(&d->sub);
	pci_iounmap(pdev, d->bar);
	pci_release_region(pdev, 0);
	pci_disable_device(pdev);
	ida_free(&ss_ida, d->index);
	kref_put(&d->kref, ss_free);
}

void ss_free(struct kref *kref)
{
	kfree(container_of(kref, struct ssd, kref));
}

static const struct pci_device_id ss_ids[] = {
	/*
	 * PF_PCIE's default IDs with our class code (design 1670, "PCI identity"). Other Microchip
	 * images share the IDs, so probe also requires BAR0's ID register to read SSPC.
	 */
	{ PCI_DEVICE(0x11aa, 0x1556), .class = 0x108000, .class_mask = 0xffffff },
	{ }
};

static struct pci_driver ss_driver = {
	.name = KBUILD_MODNAME,
	.id_table = ss_ids,
	.probe = ss_probe,
	.remove = ss_remove,
};

static int __init ss_init(void)
{
	return pci_register_driver(&ss_driver);
}

static void __exit ss_exit(void)
{
	pci_unregister_driver(&ss_driver);
	ida_destroy(&ss_ida);
}

module_init(ss_init);
module_exit(ss_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("SlotShield ML-KEM-768 offload card: DMA rings and a job char device");
MODULE_AUTHOR("The SlotShield authors");
