# ss CT.B: the rules for the timing runs, fixed before the session they judge

Design 1827, plan 1831. **Version 2, 2026-12-30, for the second session.** This file is committed before that
session's first run, and the runs use a commit that contains it. **Nothing here may change once the
session's first result is in.** If a case comes up that
the rules don't cover, the runs stop and the coxswain decides, and the record says so.

Why so strict: a timing test on a noisy host can be made to say almost anything by choosing afterwards
which runs count.

## History: why there is a version 2

| Version | Session | What happened |
|---|---|---|
| [1, at b3d3a2e](https://github.com/Seiraiyu/SlotShield/blob/b3d3a2e3c5d29d48e2f9509aa9d390c291fbd3fc/docs/hw/ct-rules.md) | run 571, `ct-a`, seed 1000 | **Void.** AA found nothing but could only have seen 724 ns, so it's no evidence either way. The one rerun (seed 3000) wasn't used, by the coxswain's decision. DEC, ENC and NEXT never ran |
| 2 | the second session | see below |

**What changed:** the pilot now picks the main statistic's crop, two statistics were added (the mean below that
crop and the share of jobs below it), and a pass states two resolutions. The five statistics of version 1 all
stay.

**Why:** bc2's job times form a fast and a slow group about 89 µs apart, and the old crop at the 90th percentile kept
most of the slow one. The analysis is in [`runs/hw-ct-b.md`](runs/hw-ct-b.md).

**What we had seen when we changed it:** only AA's samples, whose two classes are the same kind of job. **No
DEC, ENC or NEXT sample existed,** so the change can't have been chosen to suit an answer about secrets. No run on
the kit was used to tune it.

## What runs, in this order

| Step | Mode | Comparisons | Seed of the first run | Seed of its one repeat |
|---|---|---|---|---|
| 1 | `ct-a` | the counter sweep, then the controls AA, KNOWN, INJECT | 4000 | 6000 (once: after a void session as the table below allows, or for a new session) |
| 2 | `ct-b` | DEC, then ENC | 4000 | 5000, with `ct-dec` or `ct-enc` |
| 3 | `ct-c` | NEXT, `load=1` | 4000 | 5000 |

- Clock 100 MHz, one engine, build 1050, release driver, interrupt mode.
- Seeds 1000, 2000 and 3000 belong to version 1 and aren't used again.
- The main crop and the sample size come from each comparison's own pilot, next section.
- Every run starts with a fresh preflight that `kit-ready.sh` accepts. A refused preflight isn't a run:
  wait 10 to 15 minutes and look again. After 2 hours without a slot, tell the coxswain.
- Steps 2 and 3 need a valid step 1 on the same boot of bc2 and the same commit, and must start within
  3 hours of its end. Otherwise stop: the coxswain decides on a new session.
- **A new session of version 2** starts with its own `ct-a`, seed 6000, at the same commit. If 6000 is already used,
  there is no new session under these rules. It carries over what is known:
  - a comparison with a final verdict (from a valid run after a valid `ct-a`) keeps it and is never measured again, even if the new `ct-a` is void;
  - a comparison that was ever detected gets its one repeat, seed 5000, if it hasn't had it;
  - a comparison with neither has its first run, seed 4000.
- **"The runs end"** means no further run and no new session under these rules, even if seed 6000 is unused. A new
  session is only for a reboot of bc2 or for the 3 hours running out. What the coxswain then decides is what
  happens outside these rules.
- A rerun after an invalid run or lost samples keeps its seed and belongs to the same session. It doesn't count as a
  second use of seed 6000.

## What is tested, and where the crop goes

Each comparison's first 20,000 jobs are its pilot. They fix the limits below once, without looking at the class,
and are then thrown away.

**The main crop** is one of the pilot's 25th to 90th percentiles, in steps of 1: the one that would resolve the
smallest shift with the same number of jobs. That weighs three things: the spread below the crop, the share of
jobs it keeps, and how much of a 20 ns shift survives it. A candidate that lets less than 5% of a shift through
is out. If none is left, the crop is the 90th percentile and the result is `inconclusive`. The floor of 25 means that
the crop keeps at least a quarter of the pilot's jobs. The main run isn't checked against it: its own share is
`kept`, and the record states that, whatever it is.

**The sample size** aims at one engine cycle (10 ns) below that crop: 60,000 to 1,000,000 jobs per class. In
practice 10 ns is then found about 83 times in 100, not 90, because the pilot is a little optimistic (`runs/hw-ct-b.md`).
What counts is `resolve_ns`, from the run's own samples.

| Statistic | Field | Catches |
|---|---|---|
| mean of all jobs | `t_all` | rare long delays, and jobs that move to the slow group |
| mean below the 99th percentile | `t_p99` | the same, with the worst noise cut |
| mean below the 90th percentile | `t_p90` | the same, with more cut |
| spread below the 99th percentile | `t_var` | a change in spread without a change in mean |
| share above the 99th percentile | `t_tail` | a leak in the tail |
| **mean below the main crop** | `t_crop` | a small shift of the fastest jobs |
| share below the main crop | `t_share` | jobs that leave the fastest part |

**A detection is |t| ≥ 4.5 in any of the seven.** `verdict=pass` needs no detection and `resolve_ns` of at most 20.

**Which statistic sees jobs that change groups:** the share sees them only if they start below the crop. The crop may
lie between two peaks of the fast group, as it does on run 571's samples. Jobs that move from above it to the
slow group show in the means of all jobs instead, about as clearly, but only when they are many: at run 571's noise,
from about 1 in 100 of **all** jobs, which is about 1 in 19 of the jobs in that second peak.

**The coarse limit is an average over all jobs.** `resolve_all_ns` is the difference in the mean of all jobs that would be
found. A delay that affects only some of them counts only with their share. On run 571's samples, a delay added to
one group only was noticed by any of the seven statistics this often (independent review of K = d3b3928, 2026-12-30):

| Delayed jobs | Share of all jobs | Noticed |
|---|---|---|
| the fast jobs above the crop | about 19% | 500 ns: 5.5%. 700 ns: 25%. 1,000 ns: 68% |
| the slow group | 42% | 200 ns: 8%. 300 ns: 58%. 500 ns: always |

So a delay that spares the jobs below the crop could be several hundred ns and go unseen.

## What each outcome means, and the only thing that may follow

Read from the top. The first line that fits is the outcome. The last three rows are for a comparison's first run. A
repeat's verdict line isn't used: "After a repeat" decides.

| Outcome | How it shows | What follows |
|---|---|---|
| **Possible leak in the engine** | `SSLIB_FINDING` | Stop all steps. Tell the coxswain at once. Nothing is run again until the coxswain says so. Sentence (a) is dropped |
| **Wrong answer** | `CHECK FAILED` that isn't a setup fault, with `verdict=none`, or a failed sweep without a finding | Stop all steps and tell the coxswain. It is a correctness fault, not a timing result |
| **Invalid run** | `KIT_RESULT` fails for anything but `detail=command`; or `SSDRV_RESULT` fails with a detail that doesn't start with `ct_`; or the `SSDRV_RESULT` line has `kernel_bad`, `dmar`, `card_lost` or `card_reset_lines` above 0, whatever its detail; or no verdict line | Its clean and inconclusive verdicts don't count. **A detection in it does:** see "Once detected" below. All its figures are reported. Find the cause and tell the coxswain. Then the step may run once more, with the same seed, for the comparisons that weren't detected (`ct-dec` or `ct-enc` if only one is left). A second invalid run of one step ends the runs |
| **Void session** | in `ct-a`: AA's line isn't `verdict=pass errors=0`, or KNOWN or INJECT is `missed` | Steps 2 and 3 don't run. Tell the coxswain. **If AA is `inconclusive` or `repeat`, the runs end and the coxswain decides.** For `repeat` that holds in an invalid run too. More of the same noise won't help, and a false detection is too rare (1 in 20,000) to be put down to chance. Otherwise (KNOWN or INJECT `missed`, or AA's relabelling check failed) `ct-a` may run once more, with seed 6000, if that is unused. Void again: the runs end |
| **Detection** | `verdict=repeat` | Tell the coxswain before anything else. Then one repeat of that comparison alone, with seed 5000. Never a second |
| **Inconclusive** | `verdict=inconclusive` | Final. Not repeated, and the sample isn't enlarged. Go on with the next comparison |
| **Pass** | `verdict=pass` | Final. Go on |

**The interrupt check is skipped whenever a comparison stops the script early:** a detection, a failed control or lost
samples. The record says so for such a run. If interrupts had died, jobs would wait for the driver's 10 ms backstop, so
`p90_us` and `crop_us` would show it. Those two come from the pilot. If interrupts died after it, `kept` would drop and
`resolve_all_ns` would rise instead.

**`pass` with errors.** AA's relabelling check can fail while its line says `verdict=pass errors=1`. That is a void
session, not a pass. In every other comparison, a `pass` or `detected` with errors above 0 has one possible cause: the
samples couldn't be saved. The next paragraph covers it, for AA too, if the setup fault is its only `CHECK FAILED` line.

**Two exceptions to "invalid":**
- `detail=setup_fault_...` because the samples couldn't be saved (`could not write the samples`): the verdict beside it stands.
  This exception holds only if nothing else is wrong: `KIT_RESULT` has `detail=command`, and the `SSDRV_RESULT` line has
  `kernel_bad=0 dmar=0 card_lost=0 card_reset_lines=0`. Otherwise the run is invalid. The script's interrupt check is
  skipped in this case, and the record says so.
  The script also stops there, so later comparisons are missing. Find the cause and tell the coxswain first. Then:

  | Samples lost in | What follows |
  |---|---|
  | AA or KNOWN | The controls aren't complete, so the session isn't valid yet. `ct-a` runs once more, whole, with the same seed, as after an invalid run. An AA that was `inconclusive` or `repeat` still ends the runs, and a `missed` KNOWN is still a void session |
  | INJECT | Nothing is missing |
  | DEC | ENC has its first run with `ct-enc`, seed 4000. If DEC was detected, DEC's repeat comes first |
  | ENC or NEXT | Nothing is missing |

- A capture that is missing or differs after `suya hw fetch` (`kit-captures.sh`): the verdict in
  `bench.log` stands, and the record says which file is lost.

**After a repeat,** `ct-judge` decides from both runs' saved samples:
- the same statistic at |t| ≥ 4.5 in both, with the same sign: `leak`. Stop all steps and tell the
  coxswain. It touches a portal claim, so it goes to David;
- anything else: `inconclusive`, final. A comparison that was ever detected can't become a pass.

The printed `t_` figures are used only if a sample file is lost. They are rounded to 2 decimals, so 4.496 prints as 4.50.
In this comparison of two runs, a printed 4.50 then counts as a detection. A first run's own `verdict=` is never
changed by the rounding. A file that differs from its hash counts as lost.

**Once detected.** This holds for every detection in DEC, ENC or NEXT, also one in an invalid run or an earlier session of version 2:
that comparison can't become a pass, the claim names it, and its next run is its one repeat, with seed 5000. A
new session keeps every final verdict and never measures those comparisons again. If the repeat itself is
invalid, there is no other: the two runs are compared as above, and anything but a `leak` is `inconclusive`, final.

A detection in DEC ends `ct-b` before ENC. If the repeat doesn't confirm a leak, ENC then has its first run
with `ct-enc` and seed 4000.

**What happens by chance alone:** at the noise we expect, KNOWN misses in 1 session of 100, because its true size must lie in a 99%
interval. With `resolve_ns` near 20 ns it could be up to 1 in 10, because it may then not be detected at all. AA's
relabelling check fails in about 1 of 300. That is why one such void session may be repeated. Two in a row (about
1 in 5,000 at the expected noise, up to 1 in 100 near 20 ns) end the runs. With seven statistics, a false detection has a chance
of about 1 in 20,000 in one comparison, and of 1 in 5,000 anywhere in the four (AA, DEC, ENC, NEXT). Both are
upper bounds, because the statistics overlap.

## bc2's load

- **To start:** `kit-ready.sh`'s limits: CPU pressure `some avg60` at most 20, memory `full avg60` at most
  1 and `avg300` at most 5, I/O `full avg60` at most 20, 4 GiB free.
- **During a run:** we ask the others on bc2 to start no build or simulation. We can't enforce it, so it is
  measured: each verdict has `_load=<before>:<after>` and `_cpu_wait=<a>ms/<b>s` beside it.
- **Load never changes a verdict.** The coin flips spread it over both classes. Too much of it makes the
  result `inconclusive`, which the resolution rule already covers. If tasks waited for a CPU for more than
  20% of a comparison's time, the record calls the host busy. Nothing else follows from it.

## What the record says

| Sentence of the claim (design 1827) | Stands if | Otherwise |
|---|---|---|
| "we found no dependence of timing on secret data" | no finding, and no detection in AA, DEC, ENC or NEXT, with repeats, invalid runs and earlier sessions of version 2 included. It must name any of DEC, ENC and NEXT that is `inconclusive` or has no verdict | replaced by what was detected, in which run, and what the repeat showed |
| (a) exact cycle counts | the sweep passed, and no timed job had another count | dropped |
| (b) the DEC measurement | DEC is `pass` in a session with a valid `ct-a`. **It names both resolutions** (below) | DEC `inconclusive` for its resolution: "Measured from the host, the test couldn't decide. In the fastest [s]% of jobs it would have found a difference of [r] ns, not the 20 ns we wanted." Ends void: "The method didn't pass its own checks on this host, so there is no host measurement." |
| (b) the known difference | KNOWN is `detected` | the session is void |

**What a pass means, in the claim's words:** "In the fastest [s]% of jobs, a difference of [r] ns would have been
found 9 times in 10; averaged over all jobs, only one of [R] ns. A delay that only affects the other jobs could be
several hundred ns and go unseen." [s] is `kept`, [r] is `resolve_ns` and [R] is
`resolve_all_ns`. They are rounded against us: [s] down, [r] and [R] up, and the interval outwards. ENC and
NEXT get the same two figures in the record. `diff_ns` and its interval describe only the jobs below the crop.

Every run is listed with all its figures: void, invalid and refused ones too.

**For each `inconclusive` result, the record gives the resolution reached and the noise behind it,** so that ss
9 knows what to improve: `resolve_ns` and `resolve_all_ns`, the crop and
the share it keeps, the jobs per class and whether they hit the cap of 1,000,000, p90 and p99, and the host's load and CPU wait. From these it names what would help, a
quieter host, a second machine or more jobs, and how many jobs would have reached 20 ns at that noise. That
is advice for ss 9. It doesn't reopen the result.

**The record also says what the result doesn't show:**
- that no leak exists: it covers the inputs tried, down to the stated resolution;
- power or electromagnetic leakage: not measured, and the engine has no masking;
- other cards, temperatures, clocks or hosts: this is one card, one host, one sitting, and the temperature
  wasn't controlled;
- the final image: this is today's single engine. ss 9 repeats the runs on the submitted image, and until
  that passes, the claim may not be used for it;
- OpenSSL, nginx or our provider: the timed path ends at our library.
