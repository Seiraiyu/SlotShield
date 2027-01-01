# Bench runs of ss 8.D: HAProxy and OpenVPN on the kit

Two sessions. The first was short, on one engine. The second was the full one, on ss 7's eight engines. Every step of both passed.

**Running servers use the card again after it was taken away** (session 2): nginx and HAProxy without a restart or a signal, OpenVPN with the same processes after a soft restart (SIGUSR1) while the card was away. The card was taken off the bus 12 times, 6 of them under load, and came back each time. With `on_card_failure = software` no handshake was lost, not even at the moment itself. The kernel's log had no bad line.

**Unmodified HAProxy and OpenVPN work on the real driver** (both sessions). Each time the gate accepted the run: the driver counted exactly the jobs that the handshakes and the provider's self-tests need.

**One figure is missing:** how many of the 200 resets beside OpenVPN found a job on the card. See "Resets" below.

# Session 1: one engine, 2026-12-30

Many threads of one process, and several programs at once, work on the real driver. HAProxy with 8 threads served 10,000 X25519MLKEM768 handshakes and none failed. OpenVPN used the card at both ends of its tunnels, for 40 handshakes.

256 new threads at the same moment are no problem at the default time limits. Up to 217 jobs were on the card at once, and no handshake failed.

| | |
|---|---|
| Image | build 1050: one engine at 100 MHz, `.job` sha256 `3c59da3d92a12f539de67d4dc860160ce2f94ce442ef8e0cab730f6e107736c6`, programmed by hw run 705 just before |
| Commit | 35cfcc5 (tag `evidence/ss-8d-kit`): driver, library, provider and scripts. **The driver is the one before ss 7.C,** which came into this branch after the run. An independent Claude session reviewed the commit before the run |
| Archive | host run 36034, `STACK_SUMS` `9eb63def887aeac88a31ac197816f22e9d621d9d93890a6b7ea64fe67b524447`: HAProxy 3.4.11, OpenVPN 2.7.10, OpenSSL 3.5.10 and our provider |
| Host | bc2, as in [`hw-ss-8c.md`](hw-ss-8c.md). Boot id `d84e92eb-bb29-4b88-8f8e-93b9e9db1f8b` before, between and after the steps |

## The steps (2026-12-30, 21:34:50 to 21:36:31 UTC)

| Run | What | Result | bench.log sha256 |
|---|---|---|---|
| 708 | `tls-nist` | pass, 4 checks: 167 NIST cases and 1,000 random chains through OpenSSL; the driver and the provider both count 5,253 jobs | `bc5609f82bf58e2c2ff97e2ed7854aac6a7e90be2d4db60de7fd2cc7636c3e41` |
| 710 | `tls-short` | pass, 17 checks | `e5aa03aacd842a3be15a53809eb51c442436288b816ec3e337a911d0bf6fb10f` |
| 712 | `tls-nist` again | pass, the same counts: the card is as good as before | `16a8d2f53c40ea8cf34558d1fa9391de8477803d7ad23f7333badaf8ff39bf47` |

707, 709, 711 and 713 are the preflights; all passed. In every step: no reset, no timeout, no bad kernel line, no DMAR fault, no uncorrectable PCIe error, and bus mastering off after the unload. The driver is unloaded.

## What `tls-short` did

**HAProxy, one process with 8 threads.** 10,000 handshakes, 0 failed. The driver counted 10,008 jobs: one per handshake and one self-test per thread. The log also prints a rate. Don't quote it: the box is shared, and this step doesn't measure what limited it.

**64 and 256 new threads at once.** A new thread's first handshake is two jobs, a self-test and its own. As many clients as threads each did one handshake, all started together:

    KITTLS step=short threads=64 clients=64 first_handshakes=59 within_s=0.029 card_jobs_at_once=31 looks=141 p99_us=26651 max_us=26651 moved="encaps+64"
    KITTLS step=short threads=256 clients=256 first_handshakes=235 within_s=0.083 card_jobs_at_once=217 looks=278 p99_us=72024 max_us=74441 moved="encaps+256"

- `first_handshakes` is how many threads got one. `card_jobs_at_once` is the highest number of jobs that the driver had on the card in any of `looks` looks. It is what shows that the jobs queued.
- **No fault:** no failure, no fallback, no retry, no job without a slot, none too late.
- **The slowest handshake took 74 ms.** One operation may take 150 ms by default.
- **The rule for judging these lines was changed before the run.** The script at 35cfcc5 asks for 63% of the threads, which is only what chance gives on average (review of 8.D). The new rule, in 3ca83f6, is at least half the threads, within 1 s. Both lines pass both rules. The run and the printed line are the same at both commits; the reviewer checked that by reading the difference.

**OpenVPN with the card at both ends.** 20 sessions with one renegotiation each, so 40 handshakes, 0 failed. The card did 40 key generations, 40 encapsulations and 40 decapsulations, and the driver counted 164 jobs: those 120 and 44 self-tests.

**The device's name gone, and back,** which is what a `chroot` without the device does. For both programs: no handshake without it, the log says `card down (No such file or directory)`, and with the name back none fails.

## What session 1 doesn't show

Session 2 has since shown the first, and TLS with a newer driver and library than the second names (interface version 5).

- **A card that is lost and comes back under a running server.** No load ran in 8.C either when the card returned. It is tested on the fake card (`tls-kit`, `tls-kit-apps`), and comes in the next session.
- **TLS with ss 7.C's driver and library** (interface version 4). That driver has run on this image (`hw-649-706.md`), but not under the provider. The next session does it.
- **An OpenVPN handshake that itself meets a card reset.** Nothing in this session resets the card. The rehearsals reset it beside OpenVPN, but no handshake of OpenVPN's own was hit.
- **More than 256 new threads at once.** The provider's README calculates a limit of roughly 400.
- **Any speed or CPU cost** of HAProxy or OpenVPN, or anything about an image with more engines.

# Session 2: eight engines, 2027-01-01

| | |
|---|---|
| Image | build 1086 (ss 7.D): eight engines at 100 MHz, register map v4, `.job` sha256 `e1468ac01d9a44be0ae329e1e8931424c1dee75fb17a1fe89212b13e25fa7ab5`, programmed by hw run 749 (ss 7.E) |
| Commit | ed35e72 (tag `evidence/ss-8d-kit-4`): driver (interface version 5), library, provider and scripts. Only run 826 used ss 7.E's 0a2548d, because its tool prints the engines. An independent Claude session reviewed the commit and the session's script before the run |
| Archive | host run 37255, `STACK_SUMS` `a650c72314cc1cdb6fd2daa0d13dba9f2e5385252ae336ec2e36f4e16329d208`: HAProxy 3.4.11, OpenVPN 2.7.10, OpenSSL 3.5.10 and our provider |
| Host | bc2, as in session 1. Boot id `cea5274f-f905-4372-aa0c-5d1a7df50a55` from start to end. The kernel's taint value was 4096 before and after: no crash and no warning |
| At the bench | nobody. Someone stood by to power-cycle the box |

## The steps (2027-01-01, 09:00:01 to 09:17:01 UTC)

| Run | What | Result | bench.log sha256 |
|---|---|---|---|
| 826 | `chains debug` (ss 7.E's) | pass: exactly eight engines, all on, no faults, about 81,200 jobs each; 100,000 random chains | `4d941d4e1adb393f60244adac70eea5362f654be87f1da764db5bd5183a3987f` |
| 828 | `tls-nist` | pass, 4 checks: as run 708 | `55824b6240d244891e5d3b8040dba998abf6d6e1d1c30db55c33db7e606b3c89` |
| 830 | `tls-short` | pass, 20 checks: session 1's step again | `3dfdc61c3bab1a4ad96143e5fa4c9aabe3f4d30436c7e4df2897d63a6f1d22b9` |
| 832 | `tls-haproxy` | pass, 16 checks | `07aaa03e7c7ba547aba2a03f40b86215540c8508cd6cc22ce303c38b473b9bd9` |
| 834 | `tls-tunnels` | pass, 7 checks | `a2f9e9e1e5c8412753b02517a5a96b536dc56164964c0def07d4725d105bbcd1` |
| 836 | `tls-gone` (nginx) | pass, 69 checks: the card taken away 5 times | `549791e76371fa5f534f2c7334864d7b2f016f7448661adbc295f743563264d3` |
| 838 | `tls-happens debug` (HAProxy) | pass, 89 checks: 200 resets, then the card taken away 5 times | `b85450eca563bb0745b8cebeac3ba0236624a50eb9eacebdada59a8c8bfc0a5a` |
| 840 | `tls-vpnpens debug` (OpenVPN) | pass, 44 checks: 200 resets, the card taken away twice. **The share of resets that found a job is missing** | `364fcf5f0917ff2c926a26c5be18001ef3ea08bde27aa42000168ef6496ff889` |
| 842 | `tls-nist` again | pass: the card is as good as before | `5deeaa1e09543e6c61e37c062c3a95888a0bcdafe7e9a0ead37fb3a53c30d3aa` |

The odd runs from 825 to 843 are the preflights; all passed. In every step: no timeout, no bad kernel line, no DMAR fault, no uncorrectable PCIe error, no lost card, and bus mastering off after the unload. At the end the driver was unloaded and no driver had the card. Run 747, two hours earlier, was a read-only trial of a script that we didn't need.

## Without faults

- **HAProxy, 8 threads (832):** 10,000 handshakes through the gate, then 25,500 during 20 reloads. None failed.
- **New threads at once (832):** 62 of 64 and 233 of 256 threads got a first handshake. At most 8 and 5 jobs were seen on the card at once, against 31 and 217 on one engine in session 1. Faster engines are the likely reason.
- **OpenVPN (834):** 100 sessions with one renegotiation each, first with the card at the servers, then at both ends. 400 handshakes, none failed.

The logs also print rates and times. Don't quote them: server and clients share one box. Rates are ss 9's.

## Taking the card away

"Taken away" means that the kernel removed the PCI device, and a rescan brought it back. Nobody pulled a card.

**Until this session the kit had shown this twice,** once per policy, in [run 645](hw-ss-8c.md), and there the server had stopped before the card returned. New here: the card comes back while servers run. In 8 of the 12 removals a server had the card's file open. In two, the idle nginx and the idle HAProxy, it still had it open when the card came back. Under load a thread closes the old file at its next operation, and for OpenVPN and nginx the counters show that every process had done so before the return (`downs+4`).

| | No server runs | An idle server | A server under load |
|---|---|---|---|
| nginx (836) | 2 | 1 | 2 |
| HAProxy (838) | 2 | 1 | 2 |
| OpenVPN (840) | | | 2 |

- **Order:** from the least risky to the most, with a look at the kernel's log before and after each removal and after each return. All of them were clean.
- **Under load, `software`:** no handshake failed. nginx: 8,000, of which 765 on the card and the rest on the CPU. HAProxy: 7,500, of which 768 on the card. OpenVPN: 80, of which 5 on the card.
- **Under load, `fail`:** handshakes without the card fail, as that policy promises. nginx served 769 and lost 5,231, HAProxy 782 and 5,218, OpenVPN 4 and 76. Each step keeps the card away for a fixed few seconds, so these counts say nothing about a real outage.
- **Idle server:** nginx and HAProxy served the next 200 handshakes with none lost, and logged that the card had been away.
- **A server started without a card** used it as soon as it was there.
- **After each return** the same server processes did a clean run through the gate: 1,000 handshakes for nginx and HAProxy, 20 sessions with a renegotiation each for OpenVPN.
- **OpenVPN's servers got a SIGUSR1 while the card was away,** so that they forgot clients that had left. That is OpenVPN's soft restart: the process stays, and its log says "process restarting". The signal came before the card's return, and each server did a new self-test on the card afterwards, so the signal isn't what found the card. But this doesn't show OpenVPN finding it with no signal at all. nginx and HAProxy got none.

## Resets

We wrote down what to expect before the session: [`../ss-8d-expected.md`](../ss-8d-expected.md), commit 3f43f9b.

| Step | Resets that found a job, of 100 per policy | Expected | Handshakes |
|---|---|---|---|
| HAProxy (838) | **25 (`fail`) and 25 (`software`)** | about 17; 10 to 25 | 8,000 per policy, none failed, 27 jobs sent again |
| OpenVPN (840) | **not shown** | about 85; 70 to 95 | 80 per policy, none failed |

- **So 50 resets under HAProxy's load are shown,** not 200. The others met an empty card. The share is at the upper edge of the estimate.
- **Why OpenVPN's figure is missing:** `kit-tls.sh` wrote the tool's line to a file in that step and never printed it, and no capture has it. All 200 resets happened. The script now prints the figure in every step with resets, and fails when it is missing or under 1 in 20. **The log doesn't show either that the other program (`ss-kemcost`) ran:** its output and counters stayed in files too. Now the step prints its encapsulations on the card, and fails if they are fewer than the resets. We didn't repeat the step: it would have meant two more removals under load, for a figure about another program's jobs.
- **None of OpenVPN's own handshakes met a reset** (`retries=0`), as expected. What is shown is that its sessions work while the card is being reset.

## What session 2 doesn't show

- A removal or a reset with all eight engines busy. Three connections put at most three jobs on the card.
- How many of the 200 resets beside OpenVPN found a job.
- An OpenVPN handshake that itself meets a reset.
- Whether a job was on the card at the moment of any removal. OpenVPN's load was thin: 4 and 5 handshakes before the card went.
- OpenVPN finding a returned card without a signal, or with the removed card's file still open.
- An engine that fails (`ENGINE_FAULT`) under TLS. None did in the gated runs. Elsewhere the library's silent retry wouldn't show.
- Any rate, latency or energy.
