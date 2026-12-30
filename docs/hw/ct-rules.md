# ss CT.B: the rules for the timing runs, fixed before the first one

Design 1827, plan CT.B. This file is committed before any timing run on the kit, and the runs use a
commit that contains it. **Nothing here may change once the first result is in.** If a case comes up that
the rules don't cover, the runs stop and the coxswain decides, and the record says so.

Why so strict: a timing test on a noisy host can be made to say almost anything by choosing afterwards
which runs count.

## What runs, in this order

| Step | Mode | Comparisons | Seed of the first run | Seed of its one repeat |
|---|---|---|---|---|
| 1 | `ct-a` | the counter sweep, then the controls AA, KNOWN, INJECT | 1000 | 3000 (only after a void session) |
| 2 | `ct-b` | DEC, then ENC | 1000 | 2000, with `ct-dec` or `ct-enc` |
| 3 | `ct-c` | NEXT, `load=1` | 1000 | 2000 |

- Clock 100 MHz, one engine, build 1050, release driver, interrupt mode.
- The sample size comes from each comparison's own pilot, which doesn't look at the class.
- Every run starts with a fresh preflight that `kit-ready.sh` accepts. A refused preflight isn't a run:
  wait 10 to 15 minutes and look again. After 2 hours without a slot, tell the coxswain.
- Steps 2 and 3 need a valid step 1 on the same boot of bc2 and the same commit, and must start within
  3 hours of its end. Otherwise stop: the coxswain decides on a new session.

## What each outcome means, and the only thing that may follow

Read from the top. The first line that fits is the outcome.

| Outcome | How it shows | What follows |
|---|---|---|
| **Possible leak in the engine** | `SSLIB_FINDING` | Stop all steps. Tell the coxswain at once. Nothing is run again until the coxswain says so. Sentence (a) is dropped |
| **Wrong answer** | `CHECK FAILED` that isn't a setup fault, with `verdict=none`, or a failed sweep without a finding | Stop all steps and tell the coxswain. It is a correctness fault, not a timing result |
| **Invalid run** | `KIT_RESULT` fails for anything but `detail=command`; or `SSDRV_RESULT` fails with a detail that doesn't start with `ct_`; or no verdict line | The run's verdicts don't count, **whatever they say**, clean or not. All its figures are reported. Find the cause and tell the coxswain. Then the same step may run once more, with the same seed. A second invalid run of one step ends the runs |
| **Void session** | in `ct-a`: AA isn't `pass`, or KNOWN or INJECT is `missed` | Steps 2 and 3 don't run. Tell the coxswain. `ct-a` may run once more, with seed 3000. Void again: the runs end |
| **Detection** | `verdict=repeat` | Tell the coxswain before anything else. Then one repeat of that comparison alone, with seed 2000. Never a second |
| **Inconclusive** | `verdict=inconclusive` | Final. Not repeated, and the sample isn't enlarged. Go on with the next comparison |
| **Pass** | `verdict=pass` | Final. Go on |

Two exceptions to "invalid":
- `detail=setup_fault_...` because the samples couldn't be saved: the verdict beside it stands.
- A capture that is missing or differs after `suya hw fetch` (`kit-captures.sh`): the verdict in
  `bench.log` stands, and the record says which file is lost.

**After a repeat,** compare the five `t_` figures of both result lines (`ct-judge`'s rule):
- the same statistic at 4.5 or more in both, with the same sign: `leak`. Stop all steps and tell the
  coxswain. It touches a portal claim, so it goes to David;
- anything else: `inconclusive`, final. A comparison that was ever detected can't become a pass.

A detection in DEC ends `ct-b` before ENC. If the repeat doesn't confirm a leak, ENC then has its first run
with `ct-enc` and seed 1000.

**What happens by chance alone:** KNOWN misses in 1 session of 100, because its true size must lie in a 99%
interval. AA's relabelling check fails in about 1 of 300. That is why one void session may be repeated, and
two in a row (about 1 in 5,000) say that something is wrong. A false detection anywhere in the four
comparisons has a chance of about 1 in 7,000.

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
| "we found no dependence of timing on secret data" | no finding, and no detection in DEC, ENC or NEXT, repeats included. It must name any of the three that is `inconclusive` | replaced by what was detected, in which run, and what the repeat showed |
| (a) exact cycle counts | the sweep passed, and no timed job had another count | dropped |
| (b) the DEC measurement | the session is valid and DEC is `pass` | DEC `inconclusive` for its resolution: "Measured from the host, the test couldn't decide. It would have found a difference of [r] ns, not the 20 ns we wanted." Ends void: "The method didn't pass its own checks on this host, so there is no host measurement." |
| (b) the known difference | KNOWN is `detected` | the session is void |

Every run is listed with all its figures: void, invalid and refused ones too.

**For each `inconclusive` result, the record gives the resolution reached and the noise behind it,** so that ss
9 knows what to improve: `resolve_ns`, the jobs per class and whether they hit the cap of 1,000,000, the
spread below p90, p90 and p99, and the host's load and CPU wait. From these it names what would help, a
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
