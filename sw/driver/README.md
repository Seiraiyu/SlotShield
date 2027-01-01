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
image is register map v3 or v4; 0 forces poll mode), `irq_hold_us` (default 20, at most 1023: on a v4
image, the least time between two interrupts; 0 turns it off).

Interrupt mode (plan 6.B, reworked in ss 7.C), on a v3 or v4 image: the MSI's threaded handler clears
`IRQ_PEND`'s completion bit, reads `IRQ_PEND` once and reaps. The kernel thread reaps every 10 ms, as a
watchdog for deadlines and lost MSIs, and rests after a second without a job. Poll mode on a v2 image,
with `irq=0`, or if the MSI can't be set up; the probe log names the mode. `SS_IOC_INFO` reports `mode`,
`irqs` and `irq_hold_us`.
In poll mode, if the card's status write for a request itself fails, the thread keeps polling until the
next job times out and resets the card: the request's buffer isn't wiped until then, so it can't rest.

**What a job costs, and why the code looks as it does** (ss 7.C). A register read crosses PCIe
and back while the CPU waits, and waking a sleeping thread costs a context switch. At 150,000 jobs/s
there are 6.7 µs a job for everything done under one lock. (`times` measures each; ss 7.C's results in
`ci/README.md` have the figures.) So:
- **One register read an interrupt.** It flushes the clear to the card, pushes the statuses already on
  the link into memory, and shows a halt. **It leaves a gap,** which the driver had before ss 7.C too:
  PF_PCIE answers the card's status write before it sends it, and sends a register read's completion
  ahead of writes it still holds (Microchip DS50003188K, 1.4.2 and 1.4.2.1). A job whose status is
  still in there when the read is answered isn't found, and no interrupt announces it again. The next
  job's interrupt finds it, or else the watchdog thread, up to 10 ms later. A debug build counts those
  (`wd_missed`, in `times`, `times-low` and `SS_IOC_DBG_TIMES`).
- **Interrupts are shared.** With `irq_hold_us`, the first answer interrupts at once and the ones in the
  next 20 µs share the next interrupt. One engine's answers are more than 20 µs apart, so nothing is
  shared and nothing waits. Jobs sent one after another less than 20 µs apart, as on the loopback
  image, can wait for the hold-off.
  With eight engines the default of 20 µs gives 0.36 interrupts a job at full load (`docs/hw/runs/hw-748-818.md`,
  which also says why it isn't 50 µs).
  The hold-off is a trade: it saves the driver CPU time and makes callers sleep longer, and a caller's own
  CPU time grows with its sleep (hw run 611: 5.5 µs a job after 140 µs, 22 µs after 512 µs).
- **One wake-up per file per reap,** however many of its jobs finished.
- **SUBMIT copies outside the ring's lock.** It copies requests into spare buffers under a mutex of its
  own (`d->sub`), then trades them for the slots' empty ones under `d->lock`. A slow page fault in a
  request holds up other SUBMITs, not completions. What stays: while a request's page fault never ends
  (userfaultfd, a dead network file system), every other SUBMIT on the card waits. Those processes can be
  killed. Removing the driver also waits, and can't be interrupted; the card is already stopped by then.
- **SUBMIT doesn't wake the watchdog thread** unless it rests.
- **Deadlines are scanned once a millisecond,** and buffers are wiped by the length used: the rest was
  zero when the buffer was posted (`ss-ring-test` checks every length).

The module has no `MODULE_DEVICE_TABLE`, so nothing auto-loads it and it never loads at boot. It
does have an `id_table`, so once it is loaded it binds the card at once if no other driver has it.

On bc2 it is loaded only through the root helper (`sw/bench/root/ss-pcie-helper`, installed in
David's window, `docs/hw/bench-host-setup.md`): `drv-load <commit> [poll] [debug]` builds the module
from that commit of our GitHub repository as an unprivileged user, signs it with the SlotShield MOK
and loads it; `drv-bind` binds the card to it; `drv-unload` removes it. The helper builds only a
commit reachable from a branch head of our repository, so a fork's commit is refused (David,
2026-12-27, choice 1; the helper's header says what that trusts). bc2 runs Secure Boot with kernel lockdown, so an unsigned
build will not load there. `poll` loads it with `irq=0`; `debug` builds it with `SS_DEBUG=y`, which
adds five ioctls that the release build doesn't have, so recovery can be tested and time measured on
the card:
- `SS_IOC_DBG_HOLD`: the ring core stops writing C2H tails until the next reset, so jobs time out
  (`slotshield-tool recover`);
- `SS_IOC_DBG_RESET`: the driver treats the card as faulty at once. It resets the card, ends the jobs
  in flight with `EIO` and carries on (`slotshield-tool reset`);
- `SS_IOC_DBG_TUNE`: sets the interrupt hold-off, and zeroes the time counters and turns them on or off
  (`slotshield-tool holdoff`, `times`, `times-low`, `idle`);
- `SS_IOC_DBG_TIMES`: reads those counters: time in SUBMIT, copying, the interrupt handler, waiting for
  the lock, and register reads; the watchdog thread's rounds, and the jobs it found before an interrupt did;
- `SS_IOC_DBG_ENG`: reads the card's engine registers, chooses which engines take jobs, and resets one
  (`slotshield-tool engines`, `engines-on`, `engine-reset`).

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
| `cost` (refuses `debug`) | loopback | ss 7.C: jobs per second and latency, in one process and in four, each with the CPU time a job costs: the caller's and the driver threads' apart |
| `times` (needs `debug`) | loopback | ss 7.C: where the driver's time goes, at full rate and one job at a time; on a v4 image also at each hold-off |
| `idle` (needs `debug`; run it with `poll` too) | loopback | ss 7.C: 20 jobs, each after two quiet seconds: SUBMIT must wake the driver's resting thread. `awake` and `unwoken` must be 0 |
| `einfo` | engine | load, bind, and check the link, the device node and the image |
| `kat` | engine | every NIST ML-KEM-768 case. Its jobs must come back by interrupt, or in poll mode without one |
| `chains` | engine | 100,000 random chains against the golden model, in 8 processes |
| `statuses` | engine | bad jobs get the right engine status, and the good jobs after them are right |
| `emodes` | engine | encaps rate and latency with interrupts, then with polling, and the engine's cycles |
| `ereset` (needs `debug`) | engine | 100 clients killed and 10,000 resets with jobs in flight (at least nine in ten must have some), then `kat`. The wait before a kill depends on how many engines are on |
| `eload` (refuses `debug`) | engine | ss 7.E: jobs per second with every answer compared: an equal mix in 4 processes (`min=N` fails the run below N, `engines=N` on an image with another number of engines), in 1, through library calls, and each operation alone |
| `elat` (refuses `debug`; also with `poll`) | engine | ss 7.E: 20,000 single library calls of each operation, and how often the CPUs slept |
| `escale` (needs `debug`) | cluster | ss 7.E: 1 engine, then 2, up to all |
| `ehold` (needs `debug`) | cluster | ss 7.E: throughput, latency and CPU time a job at a hold-off of 0, 10, 20 and 50 us. The CPU time is that of the debug driver, and `eload` and `elat` measure the release one: don't put them in one table without saying so |
| `estrike` (needs `debug`) | cluster | ss 7.E: 32,000 resets of single engines, 24,000 of them under full traffic, then every NIST case |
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
