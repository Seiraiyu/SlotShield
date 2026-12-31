# sw/lib

libslotshield, the userspace side of the SlotShield card (design 1765; plan 6.A). Apache-2.0.

- **Layer 1** (`ss_lib.c`): `ss_open`, `ss_submit`, `ss_reap`, `ss_info`, `ss_fd` over the driver's
  ioctls. Batches of up to 256 packets per call; completions come back by your tag.
- **Layer 2** (`ss_mlkem768.c`): `ss_mlkem768_keygen`, `_encaps`, `_decaps`, `_check_ek`,
  `_check_dk` and `ss_mlkem768_batch`, in ss 5's job format (`../include/ssmlkem_job.h`). Every
  response field is checked; anything else is `-EPROTO`. Buffers that held secrets are wiped.
- **The caller supplies every seed.** The card has no random source (the 2026-12-17 pivot), and the
  library draws none: ss 8's provider takes them from `getrandom()`.

One context per thread. Build: `sh sw/lib/build.sh` (writes `out/`). On Subaya: `ci/run sw-build`.

| Path | Holds |
|------|-------|
| `slotshield.h` | the public API |
| `test/` | the card fake behind the driver's real ring core (`ss_fake.c`), `ss-ring-test`, `ss-lib-test`, `ss-ct-test` (the timing harness) |
| `tools/` | `slotshield-tool` (info, kat, chains, statuses, loop, rate, latency, stream, calls, alone, scale, engine-resets, holdoff, times, times-low, idle, cycles, procs, recover, reset, nudge, hold, kill, ct-sweep, ct, ct-judge) and the checks it shares with `ss-lib-test` |

`slotshield-tool --fake engine kat` runs every NIST ML-KEM-768 case on ss 5's engine program in C.
Without `--fake` the same command uses the card, as plan 6.D did (`docs/hw/runs/hw-532-563.md`).

The modes that test errors and recovery:

| Mode | Checks | Needs |
|---|---|---|
| `statuses` | each bad job gets its engine status, and the good jobs after it are right | engine image |
| `cycles N` | the answers of N rounds of jobs, and prints the engine's own cycle count per operation | engine image |
| `kill N` | a client killed with jobs on the card harms nobody: the next client's jobs are right, none are left over and the card isn't reset | engine image |
| `reset N` | after each of N resets at a random moment, the jobs in flight end with `EIO` and the next ones are right. Fails if too few resets found a job, or a half-written answer | engine image, debug driver |
| `recover` | with completions held (`SS_IOC_DBG_HOLD`), the jobs in flight time out, the card resets once and the rest complete | loopback image, debug driver |
| `stream N [OP]`, `calls N [OP]` | N jobs in each of `--procs` processes, raw or through `ss_mlkem768_batch`, each answer compared with a golden one. Without OP: keygen, encaps and decaps in equal parts | engine image |
| `alone N [OP]` | N single library calls, each timed: p50, p90, p99, p99.9. With `--awake 1`, no CPU sleeps meanwhile | engine image |
| `scale MS [OP]` | `stream` with 1 engine, 2, up to all | engine image from ss 7.D on, debug driver |
| `engine-resets N`, `-lib N`, `-apart N`, `-idle N` | N resets of single engines under `stream`; under `calls`; under `stream`, but so far apart that each failed job has one reset to blame; and of engines that get no jobs. `found_idle` counts the resets that met an engine without a job | engine image from ss 7.D on, debug driver |
| `engines` | prints each engine's state, faults and jobs. `engines-on MASK` chooses which take jobs, `engine-reset K` resets one | engine image from ss 7.D on, debug driver |

## The timing harness (design 1827)

It asks whether the time a job takes depends on its secrets, in two ways:

| Mode | Does |
|---|---|
| `ct-sweep N` | N rounds of 23 jobs with structured secrets. Every answer and both cycle counters must be the engine model's. Exact, no statistics |
| `ct CMP` | one comparison: two classes of secrets in random order, each job timed around the public library call, judged by a t-test. `CMP` is `aa`, `dec`, `enc`, `next`, `known` or `inject` |
| `ct-judge A [B]` | the verdict again from a run's saved samples, or the final one from a run and its repeat, in either order. `dec`, `enc` and `next` only: the controls are judged in the run itself. Needs no card |

How to read the result:

| Line | Meaning |
|---|---|
| `verdict=pass` | no detection, and a 20 ns difference would have been seen in the fastest jobs, whose share is `kept`. Averaged over all jobs, only `resolve_all_ns` would have been |
| `verdict=inconclusive` | too much noise to say. **Not** a pass |
| `verdict=repeat` | a detection. Run it once more with another seed (`--seed N`; on the bench `seed=N`), then `ct-judge` both, which refuses two runs with one seed, or with different `--load` or `--clk-mhz` |
| `SSLIB_FINDING kind=possible-timing-leak` | a right answer in a cycle count its public inputs don't explain. Report it before running anything again; the same `--seed` repeats the same jobs |
| `CHECK FAILED ...: setup fault` | the run was set up wrongly, or its samples couldn't be saved. The verdict beside it is still the comparison's own |
| any other `CHECK FAILED` | a wrong answer, or a control that failed. It says nothing about leaks |

The pilot picks where the main statistic crops, without looking at the class (`crop_us`; the rule is in
`docs/hw/ct-rules.md`). `diff_ns` and `ci99` describe only the jobs below that crop, and are corrected for it.

`ss-ct-study F.raw shape|crops|size D TRIALS` shows what a run's saved samples say about the noise, which crop
pilots would pick, and whether an added shift of D ns comes back at its size. It never compares the file's
own two classes. `docs/hw/runs/hw-ct-b.md` was made with it.

**Result on the kit** (2026-12-30, one engine): no dependence of timing on secrets found; `dec` and `enc` pass, `next` is
inconclusive. Figures and limits: `docs/hw/runs/hw-ct-b.md`.

With `--fake` the times are made up (cycles at 10 ns plus noise), because the C model isn't
constant-time. That tests the harness, never the card.

On Subaya, `sw-build` (every push) tests the statistics and the tool's modes, and `ct-harness` (nightly)
runs the whole comparisons, clean and spoiled.
