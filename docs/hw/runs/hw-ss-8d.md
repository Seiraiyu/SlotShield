# Bench runs of ss 8.D: HAProxy and OpenVPN on the kit

**Many threads of one process, and several programs at once, work on the real driver.** An unmodified HAProxy with 8 threads served 10,000 X25519MLKEM768 handshakes and none failed. Unmodified OpenVPN used the card at both ends of its tunnels, for 40 handshakes. Each time the driver counted exactly the jobs that the handshakes and the provider's self-tests need.

**256 new threads at the same moment are no problem at the default time limits.** Up to 217 jobs were on the card at once, and no handshake failed.

This was a short session on build 1050, with one engine. A longer one follows on ss 7's image. It will also take the card away from running servers, which **didn't happen here**.

| | |
|---|---|
| Image | build 1050: one engine at 100 MHz, `.job` sha256 `3c59da3d92a12f539de67d4dc860160ce2f94ce442ef8e0cab730f6e107736c6`, programmed by hw run 705 just before |
| Commit | 35cfcc5 (tag `evidence/ss-8d-kit`): driver, library, provider and scripts. **The driver is the one before ss 7.C,** which came into this branch after the run. An independent Claude session reviewed the commit before the run |
| Archive | host run 36034, `STACK_SUMS` `9eb63def887aeac88a31ac197816f22e9d621d9d93890a6b7ea64fe67b524447`: HAProxy 3.4.11, OpenVPN 2.7.10, OpenSSL 3.5.10 and our provider |
| Host | bc2, as in [`hw-ss-8c.md`](hw-ss-8c.md). Boot id `d84e92eb-bb29-4b88-8f8e-93b9e9db1f8b` before, between and after the steps |

## The session (2026-12-30, 21:34:50 to 21:36:31 UTC)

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

## What this doesn't show

- **A card that is lost and comes back under a running server.** No load ran in 8.C either when the card returned. It is tested on the fake card (`tls-kit`, `tls-kit-apps`), and comes in the next session.
- **TLS with ss 7.C's driver and library** (interface version 4). That driver has run on this image (`hw-649-706.md`), but not under the provider. The next session does it.
- **An OpenVPN handshake that itself meets a card reset.** Nothing in this session resets the card. The rehearsals reset it beside OpenVPN, but no handshake of OpenVPN's own was hit.
- **More than 256 new threads at once.** The provider's README calculates a limit of roughly 400.
- **Any speed or CPU cost** of HAProxy or OpenVPN, or anything about an image with more engines.
