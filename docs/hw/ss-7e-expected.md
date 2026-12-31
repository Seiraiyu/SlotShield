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

## What these sessions can't show

Other temperatures and voltages, another host, an engine that fails by itself, and power. Correctness over many different inputs rests on `kat`, `nist` and `chains`: the load tests repeat 21 jobs.
