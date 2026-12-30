# Bench runs 570–: does ML-KEM-768's timing depend on secrets? (ss CT.B)

**In progress.** Rules for run 571: `../ct-rules.md` version 1, fixed at b3d3a2e before the first run. The file now holds version 2, for the next session.

| | |
|---|---|
| Image | build 1050, already on the kit (`hw-532-563.md`). Nothing is programmed |
| Driver, scripts, tool | K = b3d3a2e3c5d29d48e2f9509aa9d390c291fbd3fc, on branch `cox/ss-ct-b` |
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
