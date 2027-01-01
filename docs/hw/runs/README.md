# Bench run records

One file per Subaya bench run on the Splash Kit (`hw-<run id>.md`), written by whoever runs it. A run record is the §13 evidence for a hardware step, so it carries everything needed to check it later without the person who ran it:

- **The run:** run id, date, runner (`polarfire-bench-1`, on bc2) and board (`splash-a`), plus the command as far as it is known.
- **The image:** the build id, the commit it was built from and the `.job` sha256 (the build's own record is in `ci/README.md`).
- **The verdicts:** each step's verdict as `suya hw show <id>` prints it.
- **The captures:** each capture `suya hw fetch <id>` returns, with its sha256. Captures aren't committed; Subaya keeps them, and the sha256 ties the record to them.
- **The UART transcript and its judgement:** the transcript in full, and `fpga/prog/uart-check`'s line for it.
- **Who was at the bench:** for any step that programs the board or needs eyes on it (CLAUDE.md "Approvals"), and what they saw.

The timing runs of ss CT.B follow rules fixed before the first one: [`../ct-rules.md`](../ct-rules.md).

Programmer logs carry host paths and the device serial number; the records quote only the lines they need.

| Run | Date | What | Result |
|---|---|---|---|
| [189](hw-189.md) | 2026-12-23 | Subaya's #1044 acceptance: PROGRAM build 796 (bring-up, DEADBEEF), expect the banner | PASS |
| [190](hw-190.md) | 2026-12-23 | Subaya's #1044 acceptance: the same, expecting a line that never comes | FAIL, on purpose |
| [294](hw-294.md) | 2026-12-23 | env 2.C Task 6, first attempt: PROGRAM build 863 (861874E5) | FAIL: the plan's `--uart-fail 'build DEADBEEF'` matched the previous image's pre-PROGRAM output |
| [295](hw-295.md) | 2026-12-23 | env 2.C Task 6: PROGRAM build 863, expect 30 status lines with 861874E5 | PASS; `uart-check` PASS (30 lines after the last banner) |
| [296](hw-296.md) | 2026-12-23 | env 2.C Task 7: listen-only, expect the stale `build DEADBEEF` | FAIL, on purpose: timeout; 20 steady lines of 861874E5 |
| [297, 298](hw-297-298.md) | 2026-12-23 | env 2.C Task 8: cancel a listen-only run, then run again | 297 cancelled; 298 admitted at once, PASS |
| [303](hw-303.md) | 2026-12-24 | env 2.C Task 9: listen-only after David's USB replug | PASS: the image ran through the replug; FlashPro node 0666, not 0660 (88-cyusb.rules) |
| [307](hw-307.md) | 2026-12-24 | env 4.B Task 14: `bringup-flow` build 893 (the committed flow, no generator) programmed | PASS: banner and `build 8F5014BB` |
| [308](hw-308.md) | 2026-12-24 | env 4.B Task 14: listen-only, expecting a wrong commit id | FAIL as intended: no `build DEADBEEF` in 20 s |
| [305, 306](hw-305-306.md) | 2026-12-25 | ss 4.C Task 5 (R1a): `run-loopback.sh ready` against build 891 | 305 FAIL: the script's tree is only `fpga/pcie` (306 listed it); blocked on subaya-platform #1177 |
| [309](hw-309.md) | 2026-12-26 | ss 4.C Task 5 (R1a): `run-loopback.sh ready` from the repo at 333715c (`--script-source repo`), before David's window | FAIL, as expected: memlock 8 MiB, helper may not run, no device |
| [310](hw-310.md) | 2026-12-26 | ss 4.C Task 7 (R2): PROGRAM build 891 (`SsPcieTop`, the loopback image), kit still on its standoffs | PASS: PROGRAM and VERIFY; no UART (the image drives none) |
| [311, 312](hw-311-312.md) | 2026-12-26 | ss 4.C Task 9 (R1b, R3) after David's sitting: `ready`, then `enum` | 311 PASS (memlock 256 MiB, helper yes); 312 FAIL: `no_device_after_rescan`, no link on any empty PCH port; under diagnosis |
| [313](hw-313.md) | 2026-12-26 | ss 4.C Task 9a: PROGRAM build 899 (`pcie-diag`), about 60 s of the status line | PASS. perstn=1 txpll=1 pinit=1; the LTSSM only ever visits states 0-3 (`seen=0000000F`), about every 30 ms; no link |
| [314](hw-314.md) | 2026-12-26 | ss 4.C Task 9a: listen-only after David woke 80:1b/1c/1d and rescanned | PASS; `seen` still `0000000F` (Detect/Polling only, DS50003188K Table 1-3): the host sends no training sets |
| [315, 316](hw-315-316.md) | 2026-12-27 | ss 4.C Task 9a: after bc2's reboot with 899 on the kit (BIOS: G4_3 present, x0) | PASS both; `seen` still `0000000F`, no device |
| [317](hw-317.md) | 2026-12-27 | ss 4.C Task 9a: listen-only after the known-good card test (a VIA VL805 trained x1 Gen2 in the same slot) and a kit power cycle | PASS; `seen` still `0000000F`: the slot works, so the fault is on the kit side, and the kit's lane 0 never hears training sets |
| [318–322](hw-318-322.md) | 2026-12-27 | ss 4.C Task 9a: after a power cycle, the link probe on 899, then Microchip's AN4597 demo `.job`, then 899 again | the demo trains **x4 at 2.5 GT/s** in the same slot; 899 never does. The fault is in our image |
| [323, 324](hw-323-324.md) | 2026-12-27 | ss 4.C Task 9a / R3: program build 912 (TX PLL fix) and the link probe, then `run-loopback.sh enum` | **our link trains x4**, device 85:00.0 class 0x108000; R3 fails on speed only (2.5 GT/s, `enum` wants 5 GT/s): the root port's target speed was 2.5 GT/s, a host cap |
| [325–331](hw-325-331.md) | 2026-12-27 | ss 4.C R3–R7 on build 912, after a bc2 reboot with 912 in flash | **all pass at 5 GT/s x4**: sweep 10 GiB errors=0, 404 MB/s, 119,582 pkt/s, p50 9.9 µs, 1 DMAR fault (ours) and recovery, reprogram + rescan without a reboot |
| [334](hw-334.md) | 2026-12-27 | ss 6.A Task 2: read-only host probe for the driver (kernel, lockdown, MOKs, headers, kdump) | PASS: kernel 7.0.0-48-generic, lockdown integrity, sig_enforce Y, headers yes, kdump 1 |
| [335–338](hw-335-338.md) | 2026-12-27 | ss 6.B Task 16: program build 932 (register map v3, `SsPcieIrq`) with a `remove` pre-script, then `enum`, `irq`, `all 2`, `red` | **all pass at 5 GT/s x4**: SsPcieIrq finds the bridge over APB; one MSI per burst (1000/1000) and the halt's MSI, wake-up p50 13.1 µs; `all` and `red` as on 912 (404.3 MB/s, 119,436 pkt/s) |
| [339–356](hw-339-356.md) | 2026-12-27 | ss 6.C Tasks 11, 14–20: the driver built, signed and loaded on bc2 through the root helper, then `info`, `loop`, `procs`, `recover`, `reload`, `modes` and `handback`; 352–353 diagnostics | **all pass at 5 GT/s x4 after one fix**: 197.6 MB/s loop, recovery and reload clean, 106,337 jobs/s at p50 18.0 µs (interrupts); handback failed (351, 354) until probe resets a card whose BAR0 reads all ones after vfio-pci's release (355) |
| [505–528](hw-505-528.md) | 2026-12-29 to 30 | ss 5.D: program build 1050 (the ML-KEM engine), then `enum`, `nist`, `red`, `chains` 1,000 and 100,000, `resets` 1,000 | **all pass at 5 GT/s x4**: 167 NIST cases, 400,000 chain jobs and 8,000 soft resets with a job in the card, errors=0; 6,903 / 9,693 / 14,545 cycles, as simulated |
| [532–563](hw-532-563.md) | 2026-12-30 | ss 6.D: ML-KEM-768 through the Linux driver on build 1050: `build`, `einfo`, `kat`, `chains`, `statuses`, `emodes`, `ereset` | **all pass at 5 GT/s x4** but 543 (the script expected the loopback image): 167 NIST cases, 100,000 chains in 8 processes, 20,000 resets with jobs in flight, errors=0; one engine at 100 MHz: encaps 7,819/s, p50 139.3 µs (interrupts) |
| [570–579](hw-ct-b.md) | 2026-12-30 | ss CT.B: does ML-KEM-768's timing depend on secrets? Two sessions on build 1050, rules fixed before each | **no dependence found.** DEC and ENC `pass`, the job behind a secret one (NEXT) `inconclusive` at 44 ns. The first session (571) was void. Run 572 isn't ours |
| [580–648](hw-ss-8c.md) | 2026-12-30 | ss 8.C: hybrid TLS with an unmodified nginx on build 1050: NIST cases, four clients, CPU cost, rates, the sleep test, faults. Not every run between is ours | **works: 41,000 handshakes, none failed**, one card job each. No CPU saving shown, and level with liboqs at best. 592 and 594 failed (in the record). Faults (635–647) all pass |
| [614–630](hw-614-630.md) | 2026-12-30 | ss 7.C Task 3: program build 932, driver `info`, `cost` twice, `times debug`, VFIO `rate`, then build 1050 back | **all pass at 5 GT/s x4**: 106,451–109,300 jobs/s, 6.2 µs of handler a job, 4.5 µs of it in two register reads; `wd_missed=0` over 300,000 jobs |
| [649–706](hw-649-706.md) | 2026-12-30 | ss 7.C Task 13: the new driver on build 1050 (`einfo`, `kat`) and on build 932, then build 1082 (the new DMA, register map v4): correctness, `cost` and `times` three times each, VFIO `rate`; build 1050 back | **all pass at 5 GT/s x4**: 180,073 loopback jobs/s without ML-KEM work, against a bar of 150,000; 2.5 µs of CPU a job instead of 7.8; `wd_missed=0` over 3,900,000 jobs |
| [707–713](hw-ss-8d.md) | 2026-12-30 | ss 8.D, short session: unmodified HAProxy and OpenVPN on build 1050: NIST cases, 10,000 handshakes on 8 threads, 64 and 256 new threads at once, OpenVPN with the card at both ends | **all pass**, no handshake failed; up to 217 jobs on the card at once. Taking the card away from running servers comes later |
| [722–746](hw-722-746.md) | 2026-12-31 | ss 7.E session 1: program build 1083 (one engine behind ss 7.C's DMA), then `kat`, `chains`, `statuses`, VFIO `nist`, `red`, `chains`, `resets`, and `eload`, `elat`, `ereset` | **all pass at 5 GT/s x4**: 17,020 mixed jobs/s from one engine, median of a lone call 63.7 / 70.4 / 101.7 µs, 32 of 60,000 calls over 150 µs. The second half of `elat` is invalid |
| [748–824](hw-748-824.md) | 2027-01-01 | ss 7.E sessions 2 and 3: program build 1086 (eight engines), then correctness, `eload` and `elat` six times each, `escale` and `ehold` three times, `emodes`, `estrike`, `ereset`, VFIO `resets` | **136,159 mixed jobs/s, against a claim of 100,000**; medians of a lone call 63.8 / 70.8 / 101.9 µs, 1,082 of 360,000 calls over 150 µs, cause unknown. Run 808 failed through a mistake in the test, and its repeat 816 passes |
