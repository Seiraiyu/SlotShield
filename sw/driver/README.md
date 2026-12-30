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

The module has no `MODULE_DEVICE_TABLE`, so nothing auto-loads it and it never loads at boot. It
does have an `id_table`, so once it is loaded it binds the card at once if no other driver has it.

On bc2 it is loaded only through the root helper (`sw/bench/root/ss-pcie-helper`, installed in
David's window, `docs/hw/bench-host-setup.md`): `drv-load <commit> [poll] [debug]` builds the module
from that commit of our GitHub repository as an unprivileged user, signs it with the SlotShield MOK
and loads it; `drv-bind` binds the card to it; `drv-unload` removes it. The helper builds only a
commit reachable from a branch head of our repository, so a fork's commit is refused (David,
2026-12-27, choice 1; the helper's header says what that trusts). bc2 runs Secure Boot with kernel lockdown, so an unsigned
build will not load there. `poll` loads it with `irq=0`; `debug` builds it with `SS_DEBUG=y`, which
adds two ioctls that the release build doesn't have, so recovery can be tested on the card:
- `SS_IOC_DBG_HOLD`: the ring core stops writing C2H tails until the next reset, so jobs time out
  (`slotshield-tool recover`);
- `SS_IOC_DBG_RESET`: the driver treats the card as faulty at once. It resets the card, ends the jobs
  in flight with `EIO` and carries on (`slotshield-tool reset`).

A bench run starts `run-driver.sh` through `fetch-run.sh`: the run's `--script` is that file's text
and one line, `ss_fetch_run <seconds> <mode> <commit> [poll] [debug]`, which fetches the commit and runs the
script there. Each run ends with one `SSDRV_RESULT` line and unloads the module, also when its time
limit, SIGINT or SIGHUP ends it. The bench guard around it (`sw/bench/kit-run.sh`) then prints `KIT_RESULT`. **A run
passes only if both say `pass`.** Two cases leave the driver loaded: the script gets SIGKILL,
or a tool is stuck inside the kernel (state D) and can't be ended. The next run then refuses to start
(`driver_loaded`), and nobody starts another until that is looked at.

| Modes | Image on the card | What they do |
|---|---|---|
| `build` | any | build the module and the library; nothing is loaded |
| `info`, `loop`, `procs`, `recover` (needs `debug`), `reload`, `modes`, `handback` | loopback | plan 6.C; the runs are in `docs/hw/runs/hw-339-356.md` |
| `einfo` | engine | load, bind, and check the link, the device node and the image |
| `kat` | engine | every NIST ML-KEM-768 case. Its jobs must come back by interrupt, or in poll mode without one |
| `chains` | engine | 100,000 random chains against the golden model, in 8 processes |
| `statuses` | engine | bad jobs get the right engine status, and the good jobs after them are right |
| `emodes` | engine | encaps rate and latency with interrupts, then with polling, and the engine's cycles |
| `ereset` (needs `debug`) | engine | 100 clients killed and 10,000 resets, all with jobs in flight, then `kat` |
| `ct-a`, `ct-b`, `ct-c`, `ct-dec`, `ct-enc` (refuse `poll` and `debug`) | engine | the timing harness (`../lib/README.md`): its own checks; decaps and encaps; the job behind another one. `seed=N` picks the coin flips and secrets; repeat a detection with another one. `result=pass` says the run worked: what a comparison found is in `<cmp>_verdict=`. Each capture's size and sha256 are printed: compare them with what `suya hw fetch` returns (`../bench/kit-captures.sh`), because a failed upload is only a warning. The host's load is printed beside each verdict. The rules for the real runs: `../../docs/hw/ct-rules.md` |
| `tls-<step>` (needs `stack=<sha256>` and the run's input `stack`; `tls-resets` and `tls-limit` need `debug`) | engine | nginx and the OpenSSL provider on the card (`../provider/tools/kit-tls.sh` lists the steps) |

`tls-gone` takes the card off the PCIe bus. If a run ends before the card is back (`rescan=0` in its result
line), `run-driver.sh` has already brought it back, once the driver was unloaded. Two cases are left for a person:

| What you see | What to do |
|---|---|
| the next preflight says `detail=no_card`, and the kernel log has no line that the card `did not come back`, `did not start` or `stopped answering` (the run was killed before it could clean up) | check that the driver is unloaded, then `sudo -n /usr/local/sbin/ss-pcie-helper rescan` and a preflight |
| `card=off_the_bus card_lost=1`, or one of those lines in the kernel log | don't rescan and don't load the driver: reprogram the card first |

`info` fails on the engine image and `einfo` on the loopback image, on purpose. The engine runs are in
`docs/hw/runs/hw-532-563.md`.

**When BAR0's ID reads all ones, probe resets the card once** (plan 6.C Task 20). After vfio-pci
releases the card (a bus reset, then, by the kernel's code, an idle D3hot and back to D0 with its
config space restored), its MMIO reads all ones until another bus reset; a remove and rescan doesn't cure it (runs 351–354). So `ss_ring_id_check()` resets it with
`pci_reset_function_locked()`, only if the card is alone on its bus below a bridge, and reads the
ID again; both reads and the reset's return are logged. The cause is a finding for ss 9
(`docs/hw/runs/hw-339-356.md`).

## Known limits

**If a card's soft reset timed out, reprogram the card. Don't load the driver again.** The kernel log
then says `the card did not come back from its soft reset` or `the card did not start`. This is a rule
for people: the driver doesn't enforce it.
- **Why:** the driver ends the card's DMA before it wipes or frees its buffers. But a write can still
  be inside the PCIe block (PF_PCIE), which may accept a write before it has sent it. The driver can't
  see that. The next load turns bus mastering on, and the old write could then go out to memory that
  no longer belongs to the driver. The IOMMU is the only backstop.
- **On a healthy card** the write would have to sit there through the 1 ms the driver waits after a
  finished reset. We think that very unlikely, but Microchip's guide gives no bound, so it isn't
  proven.
- Reprogramming reloads the whole fabric, the PCIe block included, so nothing the card held survives.
- We have never seen a card that didn't come back: 20,000 resets with engine jobs in flight all
  finished (`docs/hw/runs/hw-532-563.md`).

## Licence and checks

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
real build on bc2: bench run 339 (plan 6.C Task 11) built it there with every symbol resolved.
