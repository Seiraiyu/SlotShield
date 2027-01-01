# Kit sessions 2 and 3 of ss 7.E: what we expect, written before the runs

Written on 2026-12-31, before anything has run on the image with eight engines (build 1086). A `pass` in these runs means that the answers were right and nothing broke. It doesn't mean that a figure is good. So this page says which figure is read from which line, what it should be, and what follows if it isn't.

**Where the numbers come from.** One engine on the kit gave 17,020 mixed jobs a second (run 739, build 1083, the same engine at the same 100 MHz). Eight times that, 136,160/s, is a ceiling, not a forecast. The forecast is the simulated cluster: 133,000/s for the mix (`ci/README.md`, "ss 7.D"). The driver and the DMA carried 180,073 loopback jobs a second (`runs/hw-649-706.md`), so the engines should set the limit.

## What decides

| Figure | Read from | Threshold | What follows |
|---|---|---|---|
| The mix, 4 processes | `mix_jobs_per_s` of `eload`, median of three; no single run is judged | 115,000 or more | the claim of 100,000 holds with the margin the design asks for |
| | | 100,000 to 115,000 | the claim holds, without the margin. The coxswain decides about a 125 MHz build |
| | | **under 100,000** | the claim isn't met. It goes to David |
| Latency of a lone call | `p50_us` of `elat`, each operation, each run | **150 µs or more** | the claim isn't met. It goes to David. The script fails the run too |

Beside the median always stand the p99 and the number of calls over 150 µs. The claim is about the median. In run 741, 32 of 60,000 calls took longer than 150 µs, so nobody writes "every call".

## What we expect to see

**`eload`.** The mix about 133,000/s; keygen alone 169,100, encaps 152,100, decaps 99,400 (all simulated). The ceilings from one engine on the kit are 173,120, 155,664 and 101,704. Decaps alone is likely to stay under 100,000: that isn't the claim, but it is quoted wherever the mix is. A figure *above* its ceiling means that the measurement is wrong.

**Interrupts, `irqs` against `completed` in each `stream` line, `eload_irqs` against `eload_jobs` in the result line.** With a hold-off of H µs there can be at most 1,000,000/H interrupts a second. At 133,000 jobs a second that gives:

| Hold-off | Interrupts a job, at most |
|---|---|
| 0 µs | 1 |
| 10 µs | 0.75 |
| 20 µs, the default | 0.38 |
| 50 µs | 0.15 |

At another rate R the limit is 1,000,000/(H·R). More than that means that the hold-off doesn't work. `completed` must equal `jobs`.

**`escale`, the `SCALE` lines.** `times_one` close to the number of engines, 7.8 for eight (133,000/17,020). `least` within 10% of `most`: the dispatcher hands jobs out in turn. If eight engines give under 7 and `least` is close to `most`, everything waits for the host or the DMA. If `least` is far below `most`, the dispatcher shares badly.

**`ehold`.** A longer hold-off should cost less CPU in the driver and may lengthen a lone decaps by at most a few µs, because even a lone keygen (63.7 µs) comes back later than the longest hold-off is over. The rule for choosing is in plan 1883, Task 7. These CPU times are the debug driver's, `eload`'s the release driver's.

**`elat`.** About run 741's medians: 63.7, 70.4 and 101.7 µs for keygen, encaps and decaps. Seven idle engines shouldn't change a lone call. If p99 is clearly above p50, `elat poll` and the idle states in `idle-0.txt` and `idle-1.txt` are read next.

**`estrike` (session 3).** `wrong=0` everywhere, `failed_jobs=0` for `engine-resets-idle`, `most_on_one` at most 2. `unsure` is quoted with it: the failed jobs that met more than one reset. That test can't see a reset that fails one job of its own engine and one of another engine.

**`ereset` (session 3).** One card reset in five follows a submission of only 1 to 8 jobs, within about 5 µs of the doorbell. `under_5us` should be about 2,000 of 10,000. In run 743 it was 3. This isn't cover for what RyuSimAlt #1014 hides from `ss_dma_tb`: that stays with `dma-plain-reset` on a fixed RyuSim.

### `ereset` again: written on 2027-01-01, after run 808 and before its repeat

Run 808 failed in the first half of `ereset`, before any card reset: only 15 of 100 clients were killed with jobs on the card, and the test wants 90. The test waited 0 to 4 ms before the kill. One engine needs 3.76 ms for a client's 64 jobs, eight need 0.47 ms, so about 12 in 100 had to be expected. The wait now goes up to three quarters of the time that the engines which are on need. The 90 stays. On the fake card, with the real card's speed, the old wait gives 14 of 100 and fails; the new one gives 100.

The other waits of this kind, for eight engines (calculated from the measured 136,159 mixed jobs and 173,113 keygens a second):

| Test | Longest wait | Work on the card at that time | Expected | The tool fails below |
|---|---|---|---|---|
| `kill 100` | 352 µs | 64 mixed jobs: 470 µs | nearly all of 100 | 90 |
| `reset`, 8,000 ordinary rounds | 200 µs after the last submission | about 57 to 59 of 64 jobs still to do, if a submission takes 40 µs (assumed): at least 330 µs | nearly all | 9,000 of all 10,000 |
| `reset`, 2,000 rounds aimed at the first 5 µs | 4 µs | 1 to 8 jobs, the shortest 45 µs | all | the same 9,000, and `under_5us` 1,000 |
| `reset`, cuts in mid-answer | | one engine: 832 of 10,000 (run 743). Eight send up to eight times as many answers, but the aimed rounds come before the first | several thousand, at most about 5,300 | 200 |
| `resets` through VFIO | aimed at one job | the same job on any number of engines | `hits` = `resets` | every one |
| `estrike` | none that matters | the load is refilled all the time | as above | as above |

More than 1,000 misses fail the run: so it can't pass if the aimed rounds all miss, or one ordinary round in eight.

**Added after the run (816):** every reset met jobs in flight, and 5,647 cut an answer short. "At most about 5,300" was too strong: it was scaled from one run with one engine. The reviewer's model of the ordinary rounds has at least 17 jobs still on the card when the reset comes, at a normal wake-up. The 57 to 59 above are at the last submission, up to 200 µs earlier.

## What these sessions can't show

Other temperatures and voltages, another host, an engine that fails by itself, and power. Correctness over many different inputs rests on `kat`, `nist` and `chains`: the load tests repeat 21 jobs.
