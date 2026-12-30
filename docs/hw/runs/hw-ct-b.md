# Bench runs 570–579: does ML-KEM-768's timing depend on secrets? (ss CT.B)

**We found no dependence of timing on secret data, and one of the three questions stayed open.** Decapsulation (valid against
tampered ciphertexts) and encapsulation pass. The test of the job *behind* a secret one (NEXT) found nothing either, but it
couldn't see finely enough to count as a pass. The first session was void and is reported in full below.

## The claim, by the rules

> On the PolarFire Splash Kit, with one ML-KEM-768 engine at 100 MHz, we found no dependence of timing on secret data.
> One of our three comparisons was inconclusive: whether the secrets of one job change the time of the job behind it. There, a
> difference of 44.1 ns would have been found 9 times in 10 in the fastest 26% of jobs, not the 20 ns we wanted, and
> averaged over all jobs only one of 349 ns.
>
> (a) Every job we ran, including keys, seeds and ciphertexts chosen for their special structure, took exactly the
> number of clock cycles that our model predicts from public data alone.
>
> (b) Measured from a program on the host over about 706,000 jobs of each kind, decapsulating a valid and a tampered ciphertext
> differed on average by 1.6 ns in the fastest 40% of jobs, with a 99% confidence interval of [-1.6, 4.8] ns. There, a
> difference of 7.2 ns would have been found 9 times in 10; averaged over all jobs, only one of 464 ns. A delay that only
> affects the other jobs could be several hundred ns and go unseen. The same test detected a known difference of 2 clock cycles
> (20 ns) on the same card.

Encapsulation, not part of sentence (b): with a fixed or a random secret seed m, the difference was -2.5 ns in the fastest 90% of jobs, with a 99%
interval of [-7.2, 2.3] ns. A difference of 10.7 ns would have been found there; averaged over all jobs, only one of 218 ns.

### What we can't say about one job and the next

**The question:** two decapsulations go to the card together. The first uses a valid or a tampered ciphertext, which is the secret. The
second is always the same job. Does the second one's answer come back sooner or later depending on the first one's secret? A server that
handles many users would care, because one user could time their own job and learn about another's.

**We can't answer that to 20 ns.** We saw no sign of it. But a delay of up to about 44 ns in the fastest quarter of the pairs, or of several hundred ns in
the others, could be there and we might not have found it.

**The exact cycle counts don't fill this gap:**
- **The sweep says nothing about it.** It has one job on the card at a time.
- **In NEXT itself, both jobs of all 2,020,000 pairs took their exact number of cycles.** So the first job's secret didn't change how long
  the engine computed on the second.
- **But the counter runs only while the engine computes.** It doesn't see the time a job waits for the one before it, the hand-over between
  them, the DMA, the interrupt or the driver. A dependence there would show only in the host's measurement, the one that was inconclusive.

**It may not be used for the submitted image** until ss 9 has repeated the runs on it.

## All comparisons of the second session

| Comparison | Jobs per class, about | Fastest jobs: share | Difference there, 99% interval | Found 9 times in 10 there | Averaged over all jobs | Largest of the seven \|t\| | Verdict |
|---|---|---|---|---|---|---|---|
| AA: the same kind twice | 491,000 | 38% | -0.33 ± 3.81 ns | 8.7 ns | 570 ns | 1.57 | `pass` |
| KNOWN: 20 ns, exact | 77,000 | 90% | 17.22 ± 4.30 ns | 9.9 ns | 182 ns | 10.31, as it must | `detected` |
| INJECT: 100 ns by the tool | 200,000 | 40% | 120.87 ± 6.58 ns | 14.8 ns | 841 ns | 47.32, as it must | `detected` |
| DEC: valid or tampered ciphertext | 706,000 | 40% | 1.62 ± 3.18 ns | 7.2 ns | 464 ns | 1.31 | `pass` |
| ENC: the secret seed m | 63,000 | 90% | -2.48 ± 4.71 ns | 10.7 ns | 218 ns | 1.35 | `pass` |
| NEXT: the job behind a secret one | 1,000,000, the cap | 26% | 4.48 ± 19.56 ns | 44.1 ns | 349 ns | 1.51 | `inconclusive` |

The threshold is |t| ≥ 4.5. Every figure of every line is in the runs below. The host was quiet throughout: load 0.00 to 0.19, and tasks
waited for a CPU for at most 0.4% of a comparison's time.

**INJECT reads 121 ns, not 100.** The rules ask only that it's detected. The delay really was that long: the independent review of PR #92 found
the two classes' percentiles 117 to 120 ns apart without any correction for the crop. It isn't an error of scale either, because KNOWN reads low (17.2 of
20 ns), not high. The tool's wait ends after *at least* 100 ns, so an overshoot is plausible, but nobody has tested the cause. KNOWN is
the check of size, because the card's own counter confirms its delay.

**Why NEXT is inconclusive, for ss 9.** Measured:
- its timed job waits behind another, so it takes about 456 µs (median) instead of about 196;
- only 26% of the jobs lie in the fast group, at 370 to 380 µs. The crop therefore keeps only 26%, close to its floor of 25%;
- that group is about 10 µs wide. The spread below the crop is about 2.5 µs, against about 0.5 µs for DEC;
- the run hit the cap of 1,000,000 jobs per class.

At this noise, 20 ns needs about **4.9 million jobs per class, about 72 minutes** on the card. That is calculated, and it assumes that the noise stays the same.

**Assumption, not tested:** two jobs give the host two interrupts to wake up for, so a pair is less often fast from start to end. If that is right, a
host that doesn't go to sleep between jobs, or a second machine, would help more than more jobs. This is advice for ss 9. It
doesn't reopen the result.

## The rules, and whether we kept them

- **Fixed before the runs:** version 1 at b3d3a2e before run 570, version 2 at 12c86fb before run 573. Neither `sw/` nor the rules
  changed between 12c86fb and the last run.
- **Reviewed twice before the runs,** by an independent reviewer. The first review (d3b3928) found no error in the statistics or the code and
  asked for ten changes to the text of the rules. The most important: a detection can't get lost in an invalid run, and the claim says that
  the coarse limit is an average. The second (722bc68) asked for five more sentences, for example what "the runs end" means. The
  coxswain checked the last differences and cleared the runs.
- **Followed row by row:** run 571 "void session", 574 a valid `ct-a`, 576 two times "pass", 578 "inconclusive". No repeat, rerun or
  invalid run in the second session. Seeds 5000 and 6000 weren't used.
- **The crop rule was changed after the void session,** when only AA samples existed. That is explained below and in the rules' history.

## The library that was timed

The timed path includes our library, `sw/lib`, **as it was at 12c86fb**. After that, `main` changed it (ac62256, ss 8.A), and this branch has merged that:
the time limits of a call can now be set, an interrupted wait keeps its limit, and a call that finds the rings full no longer breaks its context. So
the call now reads the clock a little more often and keeps count of the jobs on the card. From reading the change, none of that depends
on secret data. **It hasn't been timed.** ss 9's rerun covers it.

## What it doesn't show

- That no leak exists: it covers the inputs tried, down to the stated resolution.
- Power or electromagnetic leakage: not measured, and the engine has no masking.
- Other cards, temperatures, clocks or hosts: this is one card, one host, one sitting, and the temperature wasn't controlled.
- The final image: this is today's single engine. ss 9 repeats the runs on the submitted image.
- OpenSSL, nginx or our provider: the timed path ends at our library.

Subaya deletes logs and captures 180 days after the runs, about 2027-06-28. **"Evidence to copy"** at the end lists every file with its
sha256. The copy is due by 2027-03-01.

## First session

| | |
|---|---|
| Image | build 1050, `.job` sha256 `3c59da3d92a12f539de67d4dc860160ce2f94ce442ef8e0cab730f6e107736c6`, already on the kit since run 518 (`hw-532-563.md`). Nothing is programmed |
| Kernel | bc2: 7.0.0-48-generic. Our captures don't print it. Run 545 did, about four and a half hours before the second session, and bc2 hasn't rebooted since: preflights 544, 570, 573, 575, 577 and 579 all show the same boot message, `Dec 27 11:43:12.740017` (bc2's local time) |
| Driver, scripts, tool | b3d3a2e3c5d29d48e2f9509aa9d390c291fbd3fc, on branch `cox/ss-ct-b` |
| Rules | `../ct-rules.md` version 1 at that commit. The file now holds version 2, for the second session |
| Cleared by | the coxswain, for 2026-12-30 from 07:00 UTC: `ct-a`, `ct-b`, `ct-c` with seed 1000 and a last preflight |
| Command | plan 1831, Task 4, with one correction: `t` is local in its shell functions. As written, `pre` overwrote it, and `kit` would have sent the preflight twice. A dry run found it before anything was submitted |

| Run | What | Outcome by the rules |
|---|---|---|
| 570 | preflight | accepted |
| 571 | `ct-a`, seed 1000 | **void session**: AA is `inconclusive`. `ct-b` and `ct-c` don't run |

## Run 570: preflight

    KIT_PRE result=pass card=0000:85:00.0 load=0.00 speed=5.0 width=4 driver=none aer_uncor=0
    KIT_READY result=pass preflight=1 cpu_some_avg60=0.00 mem_full_avg60=0.00 mem_full_avg300=0.00 io_full_avg60=0.18 mem_avail_kib=29414980

## Run 571: `ct-a`, seed 1000

The host's figures at the start:

    /proc/pressure/cpu:some avg10=0.00 avg60=0.00 avg300=0.00 total=9009510916
    /proc/pressure/cpu:full avg10=0.00 avg60=0.00 avg300=0.00 total=0
    /proc/pressure/io:some avg10=0.36 avg60=0.20 avg300=0.09 total=28934352466
    /proc/pressure/io:full avg10=0.36 avg60=0.20 avg300=0.09 total=26375602112
    /proc/pressure/memory:some avg10=0.00 avg60=0.00 avg300=0.00 total=3835752212
    /proc/pressure/memory:full avg10=0.00 avg60=0.00 avg300=0.00 total=3809250760
    0.08 0.02 0.01 1/831 3156662
    MemAvailable:   29421116 kB

Every result line:

    SSLIB_RESULT mode=info image=2 regs=3 slots=256 drvmode=2 errors=0
    SSLIB_RESULT mode=ct-sweep rounds=16 jobs=368 findings=0 errors=0
    CHECK FAILED aa: two classes of the same kind did not pass
    SSLIB_RESULT mode=ct cmp=aa seed=1000 load=1 clk_mhz=100 jobs=2020000 n=2000000 p90_us=290.43 p99_us=320.50 t_all=0.81 t_p99=0.63 t_p90=0.17 t_var=1.47 t_tail=0.74 diff_ns=20.77 ci99=322.53 resolve_ns=723.69 shrink=0.488 relabel_sd=0.977 verdict=inconclusive errors=1
    SSDRV_CAPTURE name=ct-aa.hist.csv bytes=128366 sha256=7ea743bf438cc64f73f80af542aa7c21e6e7377eadee47a0717d1e56c61a8c89
    SSDRV_CAPTURE name=ct-aa.raw bytes=8000048 sha256=9e84060aa0e49ca7b14a93d3804425873d73c56418680d19def81eb2c63ff119
    SSDRV_CAPTURE name=tool-ct-aa.txt bytes=327 sha256=ab2e6aa2c8748775808004ea150f726fbb4bb7ef7c098d5771a25f925c34667d
    SSDRV_CAPTURE name=tool-ct-sweep.txt bytes=66 sha256=d522852fc75ffcb935362eaed13701ec39256f25831d04a3a34d0af366f16780
    SSDRV_RESULT mode=ct-a result=fail seed=1000 iommu=DMA-FQ speed=5GT/s width=x4 info=0 ct-sweep=0 ct-aa=1 aa_verdict=inconclusive aa_load=0.15:0.21 aa_cpu_wait=1143ms/469s kernel_bad=0 dmar=0 probe=2 id_reset=0 id_reset_fail=0 card_reset_lines=0 card_lost=0 busmaster=off detail=ct_aa
    KIT_RESULT step=ct-a result=fail rc=1 seconds=475 kernel_bad=0 aer_uncor=0:0 detail=command

All four listed captures equal the fetched files (`kit-captures.sh`). The files of KNOWN and INJECT don't
exist, because the run stopped after AA.

### What this run says, and doesn't

**AA found nothing, but it could only have seen 724 ns, so it's no evidence either way.** The counter sweep
in the same run did pass: 368 jobs, 0 findings.

The coxswain decided on 2026-12-30 that the rerun with seed 3000 stays unused, and released the kit. The
closing preflight that was cleared didn't run either.

### Why AA was too noisy

This is analysis after the fact, on `ct-aa.raw` of run 571 only: AA, whose two classes are the same kind of
job. No DEC, ENC or NEXT sample exists.

| Group | Share | Median | 10th to 90th percentile |
|---|---|---|---|
| fast (below 230 µs) | 58.3% | 192.2 µs | 191.7 to 196.5 µs |
| slow | 41.7% | 281.6 µs | 272.1 to 300.2 µs |

- **Two groups, not one wide spread.** The slow one lies about 89 µs higher. The fast one has two narrow
  peaks of its own, near 192 and 196 µs.
- **No drift.** The percentiles are the same in all ten blocks of 200,000 jobs.
- **Neighbours are related.** After a fast job 25% are slow, after a slow one 65%. The correlation is 0.41
  with the previous job and gone by the tenth.
- **The p90 crop kept most of the slow group,** so the spread below it was 41 µs.

**The likely cause is the host's wake-up after the interrupt, not the card.** In run 557, same image, encaps
had p50 139.3 and p99 234.5 µs with interrupts, and 147.7 and 149.9 µs with polling. PCIe link power saving
(ASPM) is off. A CPU in a deep idle state would fit a fixed step that depends on recent history, but that is
**not tested**: nobody has read bc2's idle settings.

### Where to crop, and how many jobs that takes

| Main crop | Share kept | Would find 9 times in 10 | Jobs per class |
|---|---|---|---|
| 90th percentile, as the rules said | 90% | 724 ns (the run's own figure) | 1,000,000; 20 ns would need about 1.3 billion |
| picked by the pilot | 38% to 41% | 7.3 to 11.5 ns; over all jobs 422 to 706 ns | 293,518 to 897,633 |

The second row takes each of the 100 stretches of 20,000 jobs as a pilot (the rule is in
[`../ct-rules.md`](../ct-rules.md), version 2). They put the crop at 192.6 to 194.1 µs, just above the first narrow peak.
Shares and resolutions come from 20 of them.

**Does a known shift come back at its true size?** Fresh coin flips gave the samples random classes, class 1 got the shift
added, and the tool's own code judged them, 1,000 times per shift:

| Shift | Found | Mean size measured | True size inside the 99% interval |
|---|---|---|---|
| 0 ns | 0 | -0.02 ns | 99.2% |
| +10 / -10 ns | 838 / 826 | 9.99 / -10.02 ns | 98.9% / 98.6% |
| +20 / -20 ns | 1,000 / 1,000 | 20.05 / -20.01 ns | 99.2% / 99.3% |
| +50 / -50 ns | 1,000 / 1,000 | 50.07 / -50.03 ns | 99.0% / 98.4% |
| +100 / -100 ns | 1,000 / 1,000 | 100.10 / -99.90 ns | 98.8% / 99.0% |

- **Together 8,904 of 9,000, 98.9%.** That fits 99%: chance alone moves this total by about 0.1 points and a single row by 0.3.
- **The correction is made in two steps** since the revision: first for 20 ns, then again at the size measured. With
  one step it is 8,895 of 9,000, so on these samples it matters little. It matters for a shift that is large against the
  noise: on the fake card, `inject`'s 100 ns used to read as 193 ns and now reads as 95 ± 10 ns.
- **10 ns is found about 83 times in 100, not the 90 the sample size aims at.** The pilot picks its best-looking crop, so it is a
  little optimistic. A pass depends on `resolve_ns`, which comes from the run's own samples, not from the pilot.
- **What this can't show:** a shift was added equally to every job. A real leak needn't look like that, which is why the other
  six statistics stay.

**What each statistic sees when jobs move between the groups.** The crop lies between the fast group's two peaks. The share below
it sees jobs leave the first peak for the slow group. It doesn't see jobs leave the second. The mean of all jobs does, if
about 1 in 100 of all jobs moves, which is about 1 in 19 of the jobs in that peak.

**The figure for all jobs is an average.** A delay that affects only some jobs counts only with their share. The
independent review of d3b3928 added delays to one group of run 571's samples: 700 ns on the fast jobs above the crop
(19% of all) was noticed 25% of the time, 1,000 ns 68%; on the slow group (42%), 300 ns 58% and 500 ns always. A
separate trial of ours with 300 runs per case gave 23%, 73%, 58% and 100%. Neither program is in the repo.

**This doesn't turn run 571 into a pass.** The crop was found by looking at these samples, so it needs new
rules and new samples.

**Which commit the host runs used:** neither the logs nor `suya sim report` name the commit of the jobs at d3b3928 (runs 34436 to
34441) or at 12c86fb (34555 to 34560), so the ledger in `ci/README.md`, filled from `ci/run`'s own `result.json`, is the only record of it.

**To repeat it:** `sh sw/lib/build.sh`, fetch the run (`suya hw fetch 571`), then
`sw/lib/out/ss-ct-study ct-aa.raw shape`, `... crops` and `... size 20 1000`. The coin flips are seeded, so the figures come
out the same. The file must have sha256 `9e84060aa0e49ca7b14a93d3804425873d73c56418680d19def81eb2c63ff119`. **Subaya
deletes it 180 days after the run,** in late June 2027, so it must be bundled with the other evidence before then. Code at dce0cd7.

## Second session

Rules: [`../ct-rules.md`](../ct-rules.md) version 2 at 12c86fbc1233c3fde2f0c0a714f2188680b88c84, pushed before the first run.
Cleared by the coxswain for 2026-12-30, 08:45 to 10:15 UTC: `ct-a`, `ct-b` and `ct-c` with seed 4000, a preflight before
each and a closing one. Image, kernel, driver build and command are those of run 571, except
for the commit.

| Run | Start, UTC | End, UTC | What | Outcome by the rules |
|---|---|---|---|---|
| 573 | 08:45:16 | 08:45:17 | preflight | accepted |
| 574 | 08:45:19 | 08:51:24 | `ct-a`, seed 4000 | **valid session**: AA `pass`, KNOWN and INJECT `detected`, sweep without a finding |
| 575 | 08:51:51 | 08:51:53 | preflight | accepted |
| 576 | 08:51:54 | 08:57:57 | `ct-b`, seed 4000 | DEC `pass`, ENC `pass` |
| 577 | 08:58:19 | 08:58:20 | preflight | accepted |
| 578 | 08:58:22 | 09:13:22 | `ct-c`, seed 4000 | NEXT `inconclusive`, final: no detection, but it could only have seen 44.09 ns, not 20 |
| 579 | 09:13:43 | 09:13:44 | closing preflight | accepted: no driver loaded, link x4 at 5 GT/s |

**Same boot, within 3 hours,** as the rules ask: `ct-c` started 7 minutes after `ct-a` ended, and all four preflights show the same boot
message (the first session's table). The times are Subaya's, cut to whole seconds.

### Run 573: preflight

    /proc/pressure/cpu:some avg10=0.00 avg60=0.00 avg300=0.00 total=9016120043
    /proc/pressure/cpu:full avg10=0.00 avg60=0.00 avg300=0.00 total=0
    /proc/pressure/io:some avg10=0.16 avg60=0.06 avg300=0.01 total=28941626463
    /proc/pressure/io:full avg10=0.16 avg60=0.06 avg300=0.01 total=26382854751
    /proc/pressure/memory:some avg10=0.00 avg60=0.00 avg300=0.00 total=3835752254
    /proc/pressure/memory:full avg10=0.00 avg60=0.00 avg300=0.00 total=3809250803
    0.00 0.00 0.00 1/808 3161167
    MemAvailable:   29500916 kB
    KIT_PRE result=pass card=0000:85:00.0 load=0.00 speed=5.0 width=4 driver=none aer_uncor=0

### Run 574: `ct-a`, seed 4000

    /proc/pressure/cpu:some avg10=0.00 avg60=0.00 avg300=0.00 total=9016123720
    /proc/pressure/cpu:full avg10=0.00 avg60=0.00 avg300=0.00 total=0
    /proc/pressure/io:some avg10=0.25 avg60=0.09 avg300=0.02 total=28941626463
    /proc/pressure/io:full avg10=0.25 avg60=0.09 avg300=0.02 total=26382854751
    /proc/pressure/memory:some avg10=0.00 avg60=0.00 avg300=0.00 total=3835752254
    /proc/pressure/memory:full avg10=0.00 avg60=0.00 avg300=0.00 total=3809250803
    0.00 0.00 0.00 1/806 3161267
    MemAvailable:   29494172 kB
    SSLIB_RESULT mode=info image=2 regs=3 slots=256 drvmode=2 errors=0
    SSLIB_RESULT mode=ct-sweep rounds=16 jobs=368 findings=0 errors=0
    SSLIB_RESULT mode=ct cmp=aa seed=4000 load=1 clk_mhz=100 jobs=1002396 n=982396 crop_us=192.52 p90_us=291.25 p99_us=321.43 t_all=-1.51 t_p99=-1.57 t_p90=-0.85 t_var=-1.32 t_tail=-0.23 t_crop=-0.23 t_share=0.78 diff_ns=-0.33 ci99=3.81 resolve_ns=8.68 shrink=0.836 kept=0.388 resolve_all_ns=569.61 relabel_sd=1.038 verdict=pass errors=0
    SSLIB_RESULT mode=ct cmp=known seed=4000 load=1 clk_mhz=100 jobs=175286 n=155286 crop_us=139.64 p90_us=139.64 p99_us=158.38 t_all=-0.38 t_p99=1.41 t_p90=10.31 t_var=0.28 t_tail=0.24 t_crop=10.31 t_share=-2.48 diff_ns=17.22 ci99=4.30 resolve_ns=9.80 shrink=0.904 kept=0.904 resolve_all_ns=181.70 known_cycles=2 verdict=detected errors=0
    SSLIB_RESULT mode=ct cmp=inject seed=4000 load=1 clk_mhz=100 jobs=420000 n=400000 crop_us=193.44 p90_us=288.97 p99_us=318.52 t_all=0.51 t_p99=0.14 t_p90=-0.06 t_var=-1.28 t_tail=2.38 t_crop=47.32 t_share=-0.21 diff_ns=120.87 ci99=6.58 resolve_ns=14.70 shrink=0.976 kept=0.407 resolve_all_ns=840.33 inject=100 verdict=detected errors=0
    SSLIB_RESULT mode=info image=2 regs=3 slots=256 drvmode=2 errors=0
    SSDRV_CAPTURE name=ct-aa.hist.csv bytes=103457 sha256=f5e490aa5ac01a7fb1283b973eec78c1bd42a39b0c3aae89b01af6f1aecf2804
    SSDRV_CAPTURE name=ct-aa.raw bytes=3929632 sha256=63c472128828597d9ac4c40ee36b6a1d62426e05dfbc8140349d310178c30e1d
    SSDRV_CAPTURE name=ct-inject.hist.csv bytes=95803 sha256=f9121ed8bd199cbd74f0a5ab8fe0d1145ffeb152698ea0f41d51fead2b0ad4ff
    SSDRV_CAPTURE name=ct-inject.raw bytes=1600048 sha256=d3dc188dd33ee592b65e3b8bf1a260663e47b1561b2abc87d6aca875ea6720ee
    SSDRV_CAPTURE name=ct-known.hist.csv bytes=19955 sha256=638f02174603a2b52005b90abf4cacc0e7747b5a3a97277f13f8fcd20cbb19b0
    SSDRV_CAPTURE name=ct-known.raw bytes=621192 sha256=efc823b3d1397815495f379b7442f98cf48ebc5e245284174067b6aace4a79fd
    SSDRV_CAPTURE name=tool-ct-aa.txt bytes=334 sha256=60615a1952a73f37656e769c170426f3d5a35a27a9fc5b7327684d4435300099
    SSDRV_CAPTURE name=tool-ct-inject.txt bytes=335 sha256=e6dc48bcfd57d2f76442cb617c97fdde0e2fdb68a05552ec6366bdaa5c7c3ce0
    SSDRV_CAPTURE name=tool-ct-known.txt bytes=336 sha256=5e53f3796df21962e9983a4ac6a8f9ab635fbc92b965e2f3bf4e6526add586df
    SSDRV_CAPTURE name=tool-ct-sweep.txt bytes=66 sha256=d522852fc75ffcb935362eaed13701ec39256f25831d04a3a34d0af366f16780
    SSDRV_RESULT mode=ct-a result=pass seed=4000 iommu=DMA-FQ speed=5GT/s width=x4 info=0 ct-sweep=0 ct-aa=0 aa_verdict=pass aa_load=0.00:0.00 aa_cpu_wait=576ms/232s ct-known=0 known_verdict=detected known_load=0.00:0.00 known_cpu_wait=45ms/25s ct-inject=0 inject_verdict=detected inject_load=0.00:0.10 inject_cpu_wait=247ms/97s info-after=0 ct_jobs=1598050 ct_irqs=1598050 kernel_bad=0 dmar=0 probe=2 id_reset=0 id_reset_fail=0 card_reset_lines=0 card_lost=0 busmaster=off
    KIT_RESULT step=ct-a result=pass rc=0 seconds=361 kernel_bad=0 aer_uncor=0:0

All listed captures equal the fetched files (`kit-captures.sh`).

### Run 575: preflight

    /proc/pressure/cpu:some avg10=0.00 avg60=0.00 avg300=0.00 total=9017013564
    /proc/pressure/cpu:full avg10=0.00 avg60=0.00 avg300=0.00 total=0
    /proc/pressure/io:some avg10=0.40 avg60=0.13 avg300=0.02 total=28942109103
    /proc/pressure/io:full avg10=0.40 avg60=0.13 avg300=0.02 total=26383334821
    /proc/pressure/memory:some avg10=0.00 avg60=0.00 avg300=0.00 total=3835752254
    /proc/pressure/memory:full avg10=0.00 avg60=0.00 avg300=0.00 total=3809250803
    0.06 0.03 0.01 1/803 3162247
    MemAvailable:   29480336 kB
    KIT_PRE result=pass card=0000:85:00.0 load=0.06 speed=5.0 width=4 driver=none aer_uncor=0

### Run 576: `ct-b`, seed 4000

    /proc/pressure/cpu:some avg10=0.00 avg60=0.00 avg300=0.00 total=9017015942
    /proc/pressure/cpu:full avg10=0.00 avg60=0.00 avg300=0.00 total=0
    /proc/pressure/io:some avg10=0.33 avg60=0.12 avg300=0.02 total=28942109103
    /proc/pressure/io:full avg10=0.33 avg60=0.12 avg300=0.02 total=26383334821
    /proc/pressure/memory:some avg10=0.00 avg60=0.00 avg300=0.00 total=3835752254
    /proc/pressure/memory:full avg10=0.00 avg60=0.00 avg300=0.00 total=3809250803
    0.06 0.03 0.00 1/803 3162347
    MemAvailable:   29484560 kB
    SSLIB_RESULT mode=info image=2 regs=3 slots=256 drvmode=2 errors=0
    SSLIB_RESULT mode=ct cmp=dec seed=4000 load=1 clk_mhz=100 jobs=1433560 n=1413560 crop_us=193.50 p90_us=291.35 p99_us=322.03 t_all=0.58 t_p99=0.91 t_p90=0.96 t_var=0.52 t_tail=-0.83 t_crop=1.31 t_share=-0.42 diff_ns=1.62 ci99=3.18 resolve_ns=7.13 shrink=0.971 kept=0.402 resolve_all_ns=463.10 verdict=pass errors=0
    SSLIB_RESULT mode=ct cmp=enc seed=4000 load=1 clk_mhz=100 jobs=147858 n=127858 crop_us=139.71 p90_us=139.71 p99_us=158.06 t_all=0.48 t_p99=-0.09 t_p90=-1.35 t_var=0.34 t_tail=0.98 t_crop=-1.35 t_share=0.23 diff_ns=-2.48 ci99=4.71 resolve_ns=10.66 shrink=0.923 kept=0.902 resolve_all_ns=217.58 verdict=pass errors=0
    SSLIB_RESULT mode=info image=2 regs=3 slots=256 drvmode=2 errors=0
    SSDRV_CAPTURE name=ct-dec.hist.csv bytes=114157 sha256=b2f6adadf3fd6b7cc0239ef6891f1a71f374ce9b8ab9adcb902c5239ed7ce862
    SSDRV_CAPTURE name=ct-dec.raw bytes=5654288 sha256=2b9023ccee1d4ae8ff385cc0f34229a6e0b4719e393f1b174984ce245ebebca3
    SSDRV_CAPTURE name=ct-enc.hist.csv bytes=19854 sha256=d4aa3368c94d2db3cbbb38d8ad50a19a18dc052fd9cd5d36c767e3bc7a285f08
    SSDRV_CAPTURE name=ct-enc.raw bytes=511480 sha256=359eac9cc450e0252838cf4bcb417410e31e540a675b54412b32379c18d365b5
    SSDRV_CAPTURE name=tool-ct-dec.txt bytes=314 sha256=238446af1460447f9371767c3a1d135d6aaaf2873f6dc8d819799fa3b866ed4b
    SSDRV_CAPTURE name=tool-ct-enc.txt bytes=315 sha256=99ee7ce20230034727628a79afdbfdce22658b09aeac1554e0b3c07fcaae4051
    SSDRV_RESULT mode=ct-b result=pass seed=4000 iommu=DMA-FQ speed=5GT/s width=x4 info=0 ct-dec=0 dec_verdict=pass dec_load=0.05:0.05 dec_cpu_wait=827ms/333s ct-enc=0 enc_verdict=pass enc_load=0.05:0.19 enc_cpu_wait=41ms/21s info-after=0 ct_jobs=1581418 ct_irqs=1581418 kernel_bad=0 dmar=0 probe=2 id_reset=0 id_reset_fail=0 card_reset_lines=0 card_lost=0 busmaster=off
    KIT_RESULT step=ct-b result=pass rc=0 seconds=359 kernel_bad=0 aer_uncor=0:0

All listed captures equal the fetched files (`kit-captures.sh`).

### Run 577: preflight

    /proc/pressure/cpu:some avg10=0.00 avg60=0.00 avg300=0.00 total=9017903741
    /proc/pressure/cpu:full avg10=0.00 avg60=0.00 avg300=0.00 total=0
    /proc/pressure/io:some avg10=0.27 avg60=0.15 avg300=0.03 total=28942529648
    /proc/pressure/io:full avg10=0.27 avg60=0.15 avg300=0.03 total=26383753234
    /proc/pressure/memory:some avg10=0.00 avg60=0.00 avg300=0.00 total=3835752254
    /proc/pressure/memory:full avg10=0.00 avg60=0.00 avg300=0.00 total=3809250803
    0.12 0.05 0.01 1/802 3163269
    MemAvailable:   29479680 kB
    KIT_PRE result=pass card=0000:85:00.0 load=0.12 speed=5.0 width=4 driver=none aer_uncor=0

### Run 578: `ct-c`, seed 4000

    /proc/pressure/cpu:some avg10=0.00 avg60=0.00 avg300=0.00 total=9017907124
    /proc/pressure/cpu:full avg10=0.00 avg60=0.00 avg300=0.00 total=0
    /proc/pressure/io:some avg10=0.22 avg60=0.14 avg300=0.03 total=28942529648
    /proc/pressure/io:full avg10=0.22 avg60=0.14 avg300=0.03 total=26383753234
    /proc/pressure/memory:some avg10=0.00 avg60=0.00 avg300=0.00 total=3835752254
    /proc/pressure/memory:full avg10=0.00 avg60=0.00 avg300=0.00 total=3809250803
    0.11 0.05 0.01 1/803 3163370
    MemAvailable:   29481700 kB
    SSLIB_RESULT mode=info image=2 regs=3 slots=256 drvmode=2 errors=0
    SSLIB_RESULT mode=ct cmp=next seed=4000 load=1 clk_mhz=100 jobs=2020000 n=2000000 crop_us=379.41 p90_us=475.42 p99_us=509.68 t_all=-1.45 t_p99=-0.92 t_p90=-1.39 t_var=1.51 t_tail=-0.97 t_crop=0.59 t_share=1.16 diff_ns=4.48 ci99=19.56 resolve_ns=44.09 shrink=0.901 kept=0.260 resolve_all_ns=348.93 verdict=inconclusive errors=0
    SSLIB_RESULT mode=info image=2 regs=3 slots=256 drvmode=2 errors=0
    SSDRV_CAPTURE name=ct-next.hist.csv bytes=139448 sha256=f6c6bdd017331ff388dd931982f238bc79e16889a8f0a1fdcfbed7efd305c7cb
    SSDRV_CAPTURE name=ct-next.raw bytes=8000048 sha256=754c0fefb91b9c2680a5f8d1f99a61eb175123993daa96c95bd6093bf4ec4075
    SSDRV_CAPTURE name=tool-ct-next.txt bytes=327 sha256=98d15f3b53bc7213ba2d823d0ef3a6a0d676e6f6371dbd0c41f0f04ba0395ecd
    SSDRV_RESULT mode=ct-c result=pass seed=4000 iommu=DMA-FQ speed=5GT/s width=x4 info=0 ct-next=0 next_verdict=inconclusive next_load=0.18:0.02 next_cpu_wait=2799ms/890s info-after=0 ct_jobs=4040000 ct_irqs=4039972 kernel_bad=0 dmar=0 probe=2 id_reset=0 id_reset_fail=0 card_reset_lines=0 card_lost=0 busmaster=off
    KIT_RESULT step=ct-c result=pass rc=0 seconds=896 kernel_bad=0 aer_uncor=0:0

All listed captures equal the fetched files (`kit-captures.sh`).

### Run 579: closing preflight

    /proc/pressure/cpu:some avg10=0.00 avg60=0.00 avg300=0.00 total=9020756871
    /proc/pressure/cpu:full avg10=0.00 avg60=0.00 avg300=0.00 total=0
    /proc/pressure/io:some avg10=0.22 avg60=0.12 avg300=0.02 total=28943234846
    /proc/pressure/io:full avg10=0.22 avg60=0.12 avg300=0.02 total=26384456026
    /proc/pressure/memory:some avg10=0.00 avg60=0.00 avg300=0.00 total=3835752258
    /proc/pressure/memory:full avg10=0.00 avg60=0.00 avg300=0.00 total=3809250806
    0.01 0.05 0.01 1/802 3165851
    MemAvailable:   29483980 kB
    KIT_PRE result=pass card=0000:85:00.0 load=0.01 speed=5.0 width=4 driver=none aer_uncor=0

## Evidence to copy

**Host jobs:** every run in `ci/README.md`, "ss CT.B results", with its log's sha256 there. **Run 557's samples and logs,** cited above for the
polling figures: `hw-532-563.md`. **Kit runs:** `suya hw fetch <run>` gives these files:

| Run | File | sha256 |
|---|---|---|
| 544 | `bench.log` (the boot message) | `d2c3901442cbf8e625edafef78dcd23df986b463eae2719c45501fd69b05f14b` |
| 545 | `bench.log` (the kernel version) | `7aca8854f90a67b1f120e345639475ccbcd2ddcbd3c3e092d9348fad466c1cde` |
| 570 | `bench.log` | `f8353684ded0a4bc1a059de358b9a418885ad5ab604d2c592534f598ed1a2de6` |
| 570 | `script-1.log` | `5f017bf023419af178bf61f5baad8d7802284a3c33d9625dd1edbb6d142bf6fa` |
| 571 | `bench.log` | `7e21b08aa13a607f24d5545023642211bf9a4791abe792d982a111cfb61a1a8f` |
| 571 | `script-1.log` | `c08f378b368899349d8df1da5b198e60b81cfc1d96edf512874c87ee68b4110d` |
| 571 | `script/out/ct-aa.hist.csv` | `7ea743bf438cc64f73f80af542aa7c21e6e7377eadee47a0717d1e56c61a8c89` |
| 571 | `script/out/ct-aa.raw` | `9e84060aa0e49ca7b14a93d3804425873d73c56418680d19def81eb2c63ff119` |
| 571 | `script/out/kernel.txt` | `19e49e4012b191cab0a1de1637880ce9b21372b424c907aa7b16d3e3d9c36625` |
| 571 | `script/out/kit-ct-a-kernel.txt` | `e19d5006f11a41ddbbd71141451fb5d32e9fceaa150af4bde631d1f23c38395d` |
| 571 | `script/out/lib.txt` | `b0908ddf68cc1c7925f23e5dd191b165bd1987e46a6c66698e7428a86c56a4e4` |
| 571 | `script/out/load.txt` | `abb16e75e222ad57571259cb1bfaf81fef5f2cf6befd2bd9e9e98371e2619518` |
| 571 | `script/out/lspci-unloaded.txt` | `f003532c6be9fe2ea16658f400b6043cad66ce07a331421eaaf89309b7c5b939` |
| 571 | `script/out/lspci.txt` | `fed204853733bdc969c499d5e1a284b4a49e75ceac1e774843b2237e31d9e630` |
| 571 | `script/out/tool-ct-aa.txt` | `ab2e6aa2c8748775808004ea150f726fbb4bb7ef7c098d5771a25f925c34667d` |
| 571 | `script/out/tool-ct-sweep.txt` | `d522852fc75ffcb935362eaed13701ec39256f25831d04a3a34d0af366f16780` |
| 571 | `script/out/tool-info.txt` | `c7f3aaab209c9411db176ccdf729d309481c8e67b756bdfaba9fb1927966673f` |
| 573 | `bench.log` | `a6d9cfb15a1ed20c2013d1b4fffa7cace384e60730a4c1938ee2b3a29348e85e` |
| 573 | `script-1.log` | `e24a58250f84fb8e207d1c5668dca85b4ab3fb2c862a2e6f70ffb45fd051702a` |
| 574 | `bench.log` | `7387223ae8ec99967d6b2220099ea3d96f7773f466fc8fb52e5e598657d4ca67` |
| 574 | `script-1.log` | `af929ebf188560c6d1691ee5bace20cab892c5a62a3308958759cf4157bf9398` |
| 574 | `script/out/ct-aa.hist.csv` | `f5e490aa5ac01a7fb1283b973eec78c1bd42a39b0c3aae89b01af6f1aecf2804` |
| 574 | `script/out/ct-aa.raw` | `63c472128828597d9ac4c40ee36b6a1d62426e05dfbc8140349d310178c30e1d` |
| 574 | `script/out/ct-inject.hist.csv` | `f9121ed8bd199cbd74f0a5ab8fe0d1145ffeb152698ea0f41d51fead2b0ad4ff` |
| 574 | `script/out/ct-inject.raw` | `d3dc188dd33ee592b65e3b8bf1a260663e47b1561b2abc87d6aca875ea6720ee` |
| 574 | `script/out/ct-known.hist.csv` | `638f02174603a2b52005b90abf4cacc0e7747b5a3a97277f13f8fcd20cbb19b0` |
| 574 | `script/out/ct-known.raw` | `efc823b3d1397815495f379b7442f98cf48ebc5e245284174067b6aace4a79fd` |
| 574 | `script/out/kernel.txt` | `0461566c0593a7b46c243b381a5de9de80e25f22400c51ff80315e9ff3bcac57` |
| 574 | `script/out/kit-ct-a-kernel.txt` | `e3e6f5d19dffcb5f5d4e8e518ad93b54eba2cac626d98f598b2d43ba63b1f5fe` |
| 574 | `script/out/lib.txt` | `7ebc476965d14aadc58240d1ee7fec4433b18933cd9c736a717bf671b3fd7421` |
| 574 | `script/out/load.txt` | `23d49c85625eaa973480f01452302953c6f199649558e54bbd4502755f628474` |
| 574 | `script/out/lspci-unloaded.txt` | `f003532c6be9fe2ea16658f400b6043cad66ce07a331421eaaf89309b7c5b939` |
| 574 | `script/out/lspci.txt` | `fed204853733bdc969c499d5e1a284b4a49e75ceac1e774843b2237e31d9e630` |
| 574 | `script/out/tool-ct-aa.txt` | `60615a1952a73f37656e769c170426f3d5a35a27a9fc5b7327684d4435300099` |
| 574 | `script/out/tool-ct-inject.txt` | `e6dc48bcfd57d2f76442cb617c97fdde0e2fdb68a05552ec6366bdaa5c7c3ce0` |
| 574 | `script/out/tool-ct-known.txt` | `5e53f3796df21962e9983a4ac6a8f9ab635fbc92b965e2f3bf4e6526add586df` |
| 574 | `script/out/tool-ct-sweep.txt` | `d522852fc75ffcb935362eaed13701ec39256f25831d04a3a34d0af366f16780` |
| 574 | `script/out/tool-info-after.txt` | `4747702ebd501382676da97369ee43451dafa73313e3b95e36a2b420f3e91500` |
| 574 | `script/out/tool-info.txt` | `c7f3aaab209c9411db176ccdf729d309481c8e67b756bdfaba9fb1927966673f` |
| 575 | `bench.log` | `9d0724247ce84430c23d2e691096a7ad3a5f45681dd741825a5cc75d594c8740` |
| 575 | `script-1.log` | `a121501e6fdd1100e2414ac1410e41d38ab44e5b382103f1808221ea707bc1f5` |
| 576 | `bench.log` | `76992aeeab86d9d96047eb2182a7a95f8390da0538644e6375ebb246d281ec34` |
| 576 | `script-1.log` | `9840af0d90455be2f6311f9e3dab524c9db01e7c98c286c4caf2a11fb5094fc1` |
| 576 | `script/out/ct-dec.hist.csv` | `b2f6adadf3fd6b7cc0239ef6891f1a71f374ce9b8ab9adcb902c5239ed7ce862` |
| 576 | `script/out/ct-dec.raw` | `2b9023ccee1d4ae8ff385cc0f34229a6e0b4719e393f1b174984ce245ebebca3` |
| 576 | `script/out/ct-enc.hist.csv` | `d4aa3368c94d2db3cbbb38d8ad50a19a18dc052fd9cd5d36c767e3bc7a285f08` |
| 576 | `script/out/ct-enc.raw` | `359eac9cc450e0252838cf4bcb417410e31e540a675b54412b32379c18d365b5` |
| 576 | `script/out/kernel.txt` | `0c5416bf81b092671d566a8cec465884d19dd56bb6ab554bba14f7b5bee0672b` |
| 576 | `script/out/kit-ct-b-kernel.txt` | `2f7386ab5e6390d1cd2607a0721932996e3aea5c84f274b93b2507c1890cf00b` |
| 576 | `script/out/lib.txt` | `7ebc476965d14aadc58240d1ee7fec4433b18933cd9c736a717bf671b3fd7421` |
| 576 | `script/out/load.txt` | `23d49c85625eaa973480f01452302953c6f199649558e54bbd4502755f628474` |
| 576 | `script/out/lspci-unloaded.txt` | `f003532c6be9fe2ea16658f400b6043cad66ce07a331421eaaf89309b7c5b939` |
| 576 | `script/out/lspci.txt` | `fed204853733bdc969c499d5e1a284b4a49e75ceac1e774843b2237e31d9e630` |
| 576 | `script/out/tool-ct-dec.txt` | `238446af1460447f9371767c3a1d135d6aaaf2873f6dc8d819799fa3b866ed4b` |
| 576 | `script/out/tool-ct-enc.txt` | `99ee7ce20230034727628a79afdbfdce22658b09aeac1554e0b3c07fcaae4051` |
| 576 | `script/out/tool-info-after.txt` | `32c9b2938fc3134cb26e259ffe5e071f84562c68cc081eb94daa0177e9bc3704` |
| 576 | `script/out/tool-info.txt` | `c7f3aaab209c9411db176ccdf729d309481c8e67b756bdfaba9fb1927966673f` |
| 577 | `bench.log` | `f3d196e06232a61630b655b42d5346b339e306d2ccf24ea960c5188b85765a37` |
| 577 | `script-1.log` | `f90ec802eb7dd5977acd4c8c6a00b7506b36eff05737e258413e49c77e60d91f` |
| 578 | `bench.log` | `7304af0f639ccb2194904f554eb39eb2e56ffdd9eacf1db9dbf2a46efc5c1af2` |
| 578 | `script-1.log` | `d5cd04997e8c24a09ea57cc8e4bd3ce13d1be424b986b9f8aec8289c6850756d` |
| 578 | `script/out/ct-next.hist.csv` | `f6c6bdd017331ff388dd931982f238bc79e16889a8f0a1fdcfbed7efd305c7cb` |
| 578 | `script/out/ct-next.raw` | `754c0fefb91b9c2680a5f8d1f99a61eb175123993daa96c95bd6093bf4ec4075` |
| 578 | `script/out/kernel.txt` | `e98c14f33d01008b21ceda6310f6ce9e805c3c89673bf4cc2994c218b33aa7a9` |
| 578 | `script/out/kit-ct-c-kernel.txt` | `b71eb40c3c381e53dcddffcebc97f3aad7d3d37ea0169dbacd9c3a8e1d009b39` |
| 578 | `script/out/lib.txt` | `7ebc476965d14aadc58240d1ee7fec4433b18933cd9c736a717bf671b3fd7421` |
| 578 | `script/out/load.txt` | `23d49c85625eaa973480f01452302953c6f199649558e54bbd4502755f628474` |
| 578 | `script/out/lspci-unloaded.txt` | `f003532c6be9fe2ea16658f400b6043cad66ce07a331421eaaf89309b7c5b939` |
| 578 | `script/out/lspci.txt` | `fed204853733bdc969c499d5e1a284b4a49e75ceac1e774843b2237e31d9e630` |
| 578 | `script/out/tool-ct-next.txt` | `98d15f3b53bc7213ba2d823d0ef3a6a0d676e6f6371dbd0c41f0f04ba0395ecd` |
| 578 | `script/out/tool-info-after.txt` | `361f6e4307bd1f9367920bfac2e39b48067494b4679d9fc1d71ae3be5187f720` |
| 578 | `script/out/tool-info.txt` | `c7f3aaab209c9411db176ccdf729d309481c8e67b756bdfaba9fb1927966673f` |
| 579 | `bench.log` | `d155dbc54ac53ad62eca788f532352817e22ec8b9706367682ceb9f88ce5e5bc` |
| 579 | `script-1.log` | `9c7b2f055cecae555b3b8d0f62a894ac949b7a0856018c49b845a0df0b75d5e3` |
