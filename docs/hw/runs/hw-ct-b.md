# Bench runs 570–: does ML-KEM-768's timing depend on secrets? (ss CT.B)

**In progress.** Rules: [`../ct-rules.md`](../ct-rules.md), fixed at b3d3a2e before the first run.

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

### How many jobs, at this noise

The figures assume a shift that is equal for every job. "Resolves" is what is found 9 times in 10.

| Crop | Share kept | Resolves at 1,000,000 per class | Per class for 20 ns |
|---|---|---|---|
| p90, as the rules say (the run's own figure) | 90% | 724 ns | 1.3 billion |
| p40, below the slow group (recalculated) | 40% | 6.4 ns | about 100,000 |

The p40 row was checked on the same samples, at a crop of 194.3 µs, by 200 random relabellings:

| Crop | Highest \|t\| with no shift | 20 ns added to one class: found |
|---|---|---|
| 194.3 µs | 2.63 | 200 of 200 |
| 290.4 µs (p90) | 2.62 | 0 of 200 |

Ten separate stretches of 20,000 jobs, each used as a pilot that picks the crop with the best resolution without
looking at the class, chose p38 to p43. All ten crops resolve 6.4 to 7.1 ns on the whole set.

**This doesn't turn run 571 into a pass.** The crop was found by looking at these samples, so it needs new
rules and new samples.
