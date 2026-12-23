# ci: the seam to Subaya

Every SlotShield simulation runs on Subaya. `ci/run` is the only local entry
point. The design is Coxswain doc 1536 (env 1). The shape follows
Seiraiyu/fpga-llm's `ci/README.md`.

## Running jobs

    ci/run --list            # jobs, lanes, which file, sets
    ci/run <job>             # one job; results in ci/out/<job>/ (result.json, log.txt, wave.fst)
    ci/run --set pr          # every job in a set (what the PR checks run)
    CI_SEED=7 ci/run <job>   # replay with a given seed
    ci/run --follow <build>  # a Libero build that outlived ci/run's wait
    CI_WAIT=60m ci/run <job> # wait longer for a saturated runner-home1 (subaya-platform #1080); client side only
    CI_CLAIM_WAIT=3600 CI_WAIT=60m ci/run <job> # also let a sim job wait up to 1 h to be placed, not 300 s (#1080, until sim 13)

`ci/run` uploads from **HEAD** and refuses uncommitted changes to tracked
files: commit first. It resolves Subaya project 360 from `ci/subaya.project`;
`.subaya/config.toml` is machine-local. Exit status: 0 pass, 1 a job failed,
2 refused before anything ran, 3 a Libero build is still running (follow it).

## Files

| File | Read by | Holds |
|------|---------|-------|
| `ci/jobs.toml` | ci/run and Subaya's PR checks | the job catalogue; format notes at its top |
| `ci/jobs.negative.toml` | ci/run only | negative jobs (`expect`, `expect_log`), until subaya-platform #922 |
| `ci/jobs.extra.toml` | ci/run only | extra keys Subaya rejects (1.B: `uvm_dpi`, until #1043) |
| `.suya/toolchain.lock` | Subaya, ci/run | RyuSim pinned exactly; ci/run fails a run that reports another version |
| `ci/lib/toml.sh` | ci/run | the TOML-subset reader (`sh ci/lib/toml_test.sh` tests it) |
| `ci/lib/libero_test.sh` | you | tests ci/run's Libero lanes against a stub suya (`sh ci/lib/libero_test.sh`) |
| `ci/host/reuse.sh`, `reuse.in`, `reuse.lock` | the `reuse-lint` job | `reuse` 6.3.0, hash-locked; `sh ci/host/reuse.sh --lock` on the host lane regenerates the lock |
| `ci/host/secrets.sh`, `gitleaks.toml` | the `secret-scan` job | gitleaks 8.30.1 pinned by sha256; default rules plus Subaya token, FlexLM, licence-server and canary rules; each allowlist entry says why |
| `ci/host/kat-regen.sh` | the `kat-regen` job | fetches every ACVP-Server file pinned in `verif/kat/tools/acvp2hex.py` (ML-KEM and, since ss 2.A, FIPS 202), re-runs the converter and compares its output with `verif/kat/vectors/*.hex` byte for byte (SlotShield #10); needs public HTTPS to raw.githubusercontent.com |
| `ci/protect` | run by hand | generates the `main` ruleset from the `pr` set, with no bypass actors (only PRs reach `main`); `--check` reports drift |

## Subaya commands this seam uses

| Command | Used for |
|---|---|
| `suya sim run --tool ryusim --cluster runner-home1 --source <dir> --tb <tb> --top <top> --no-cache --arg … --json` | submit a RyuSim run; `--no-cache` so every cited run really ran |
| `suya sim report <id> --json` | poll to a terminal state; lint runs too |
| `suya sim fetch <id> --kind log\|wave --out <file>` | `log.txt`, `wave.fst`; lint runs too |
| `suya sim cancel <id>` | job timeout, interrupt, or a cluster that never claims the run |
| `suya host run --job <job> --no-wait --json` | submit a `ci/jobs.toml` host job exactly as its PR check runs it |
| `suya host run --no-wait --json [--cache <c>] -- '<command>'` | submit a `ci/jobs.negative.toml` host job (`--job` reads `ci/jobs.toml` only) |
| `suya host fetch <id> --kind log -o <file>` | a host run's `log.txt`; `sim report` and `sim cancel` take host run ids too |
| `suya lint --job <job> --no-cache --no-wait` | submit a lint job exactly as its PR check runs it; prints `lint run <id> submitted (<n> files)` |
| `suya tools set ryusim <version> --mode exact` | change the RyuSim pin (writes `.suya/toolchain.lock`) |

## Lanes

| Lane | Where | Notes |
|---|---|---|
| `sim` | RyuSim 2.4.0-8545bd4 on `runner-home1` | only the job's listed files are uploaded; the shim compiles every `.sv`/`.v` under `/src` with `--top-only`; include dirs become `/src/...` paths; runs are killed at about 13 min; every run writes an FST trace (#1021) |
| `host` | Subaya's hosted host lane (`subaya/host`: Python 3.11, uv, curl; public HTTPS; at most 2 h) | tracked files are uploaded as on disk, with no `.git`; a `ci/jobs.toml` job runs through `suya host run --job`, exactly as its PR check does; a `ci/jobs.negative.toml` job is sent with flags. Passes only on status `succeeded`, exit 0 and `REPO_CHECK name=<job> result=pass`. Runs queue 1–4 min before starting, so the claim check waits the whole timeout |
| `lint` | svlint 0.9.3-cd4e620 on Subaya's hosted pool, through `suya lint --job` | runs `svlint --oneline -c <config> <files>`; `--oneline` prints hints, not rule names. `ci/run` passes only with exit 0, no `Fail` lines, svlint run with the job's config, the pinned version (`SVLINT_PIN` in `ci/run`), and at least one file linted. A config error is `status: error`, never violations |
| `libero`, `libero-cmd` | Libero SoC 2026.1 on `cox-fpga-1` | see "Libero lanes" below |

To add a lane: one `run_<lane>()` function and one arm in `run_job()`'s
`case "$lane"` in `ci/run`; read its keys with `job_get`. `ci/lib/toml.sh`
needs no change.

## Adding a sim job

Add a `[job."<name>"]` table to `ci/jobs.toml`: `lane = "sim"`, `sets`,
`timeout`, `top`, `tb`, `sources` (every file or directory the compile
needs, include directories too), `include`, `dpi` (DPI-C `.c` files,
uploaded and passed to `ryusim compile`; don't also list them in `sources`),
`plusargs`. One job per `+test=`
scenario. A negative job goes in `ci/jobs.negative.toml` with
`expect = "fail"` and `expect_log`. Never write CI YAML.

## Testbench rules (design 1536, "Result contract")

- Use `verif/common`: `ss_tb_pkg::tb_start(tb, test)`, `` `SS_CHECK``/`` `SS_CHECK_EQ``
  from `ss_tb_defs.svh`, one `ss_tb_watchdog`, and end with `ss_tb_pkg::tb_done()`.
- A run passes only with one `TB_RESULT tb=… test=… seed=… checks=N errors=0` line,
  N > 0, and exit 0. Every failure ends in `$fatal`, because Subaya's PR
  check sees only the exit status.
- Concurrent assertions need `else $error(...)`. RyuSim may exit 0 on a failed
  assertion without one; `ci/run` fails it from the log, the PR check would not.
- Drive and sample at negedges.

## How ci/run judges a sim run

All must hold: Subaya status `succeeded` with a passed testcase and none
failed; the reported RyuSim version matches the pin; no `ERROR: Assertion '`
in the log; no non-zero `UVM_ERROR`/`UVM_FATAL` summary count; a `TB_RESULT`
line ending `errors=0`. A run killed by a signal is reported as "simulator
killed", not as a test failure.

## Libero lanes (env 2, design 1537)

    git push -u origin HEAD          # Subaya builds the commit GitHub has
    ci/run bringup                   # one Libero job
    ci/run --follow <build id>       # a build that outlived ci/run's wait

| Lane | What Subaya runs on `cox-fpga-1` | `ci/run` passes it when |
|---|---|---|
| `libero` | the generated flow, from the App directory: `components/*.tcl` sourced in sorted order, every `.v`/`.sv` outside `components/` and `constraints/`, `constraints/*.sdc` (synthesis, P&R, timing) and `constraints/*.pdc` (P&R) | the build succeeded, produced a `.job`, **and** timing is `met`. `unknown` and `failed` are red even when Libero exited 0 (build 578 is one) |
| `libero-cmd` | the job's `command`, in the App directory | the build succeeded and `artifact_glob` matched |

Keys: `lane`, `sets` (always `manual`: P&R stays off public CI), `timeout` (the
build's deadline on the runner), `app` (its slug in `.subaya/project.toml`),
`path` (the App directory; `--follow` finds a build's job by it), plus
`command` and `artifact_glob` for `libero-cmd`.

What `ci/run` enforces:
- **Push first.** HEAD must be the tip of a branch on `origin`. `ci/run` passes
  HEAD's full SHA as `suya ci run --ref`, so the build is exactly the commit in
  `result.json`.
- **One build at a time.** It refuses (exit 2) while any App a Libero job names
  has a build queued or running. The seat is shared with everyone on
  `cox-fpga-1`; a clash with someone else shows up as a licence denial on
  Subaya's side, but we never cause one. `--set manual` runs Libero jobs one
  after another.
- **The wait is capped.** `suya ci run` gives up at 15 minutes
  (subaya-platform #908), so `ci/run` stops waiting at 840 s
  (`CI_LIBERO_WAIT`). The build carries on: `ci/run` prints its id and exits 3,
  and `ci/run --follow <id>` waits it out (up to the job's `timeout`) and
  judges it the same way. An interrupt never cancels a build.
- **Timing passes only at `met`.** `ci/run` reads `summary.timing` from
  `suya build report` itself, and also fails a build whose Subaya check
  disagrees with the report.

Results in `ci/out/<job>/`: `result.json` (`run_id` is the build id; `detail`
has the timing, worst slack, clock and the `.job`'s sha256), `report.json`,
`log.txt`, `reports.tar.gz`, and `bitstream.job` (`libero`) or `artifact`
(`libero-cmd`). Subaya labels the bitstream `firmware.elf` (subaya-platform
#898): it is the `.job`.

## When Subaya or RyuSim gets in the way

The work blocks. Search the open issues (subaya-platform for Subaya, RyuSimAlt
for RyuSim), file what is new with the exact command, run id and output (and the
IEEE 1800-2017 clause, for RyuSim), link it from the PR, tell the coxswain, and
switch to other work. Never route around it.

## Sim logs: where the evidence lives

Subaya run ids are the record: every cited run is linked from its PR with the
commit, the RyuSim version and the log's sha256, all from `ci/out/<job>/result.json`.
Nothing is committed to git. For the frozen submission (ss 10), every cited log
is bundled onto the tag's GitHub Release. Retention: Subaya keeps sim logs, waves and sources for **180 days**, and run rows (id, status, version) forever (`infra/terraform/sim-artifacts` `current_version_retention_days = 180`; `services/platform-api/src/jobs/log-retention.ts`). A run from 2026-12 lasts past judging (2027-05-15). The policy is in Subaya's code, not its user docs.

## 1.A results

| Check | Result |
|---|---|
| `plain-smoke` | sim 7516 at f840a83: `TB_RESULT tb=ss_smoke_tb test=count seed=1 checks=310 errors=0`, RyuSim 2.4.0-8545bd4, 30 s on the runner (about 64 s end to end) |
| Negative jobs | `neg-sim-fail-check` sim 7517 (`CHECK FAILED`); `neg-sim-hang` sim 7770 (`WATCHDOG`); `neg-sim-no-checks` sim 7777 (`made no checks`; its first attempt, sim 7574, sat unplaceable on a full `runner-home1` reading `running` (subaya-platform #1045) and was cancelled at the 15 min job timeout); `neg-sim-bad-assert` sim 7775: Subaya **succeeded**, `ci/run` failed it from the log (RyuSimAlt #888) |
| Refusals | exit 2, nothing submitted: unknown lane (`ci/run libero-smoke`), missing path (`plain-smoke` before its files, d0eea6f), dirty tree (545073c), bad credential (`SUBAYA_API_KEY=invalid-token`). Wrong pin (local branch, lock 2.3.0-0f8c40b): sim 7781 ran 2.4.0-8545bd4 and `ci/run` failed it with `ryusim version mismatch`, exit 1 |
| PR check green / red | PR #6: `plain-smoke` green (sim 7783, [job 8700](https://subaya-dev.com/fpga-llm/projects/360/jobs/8700)); draft PR #7 (`+test=fail_check`): red (sim 7784, [job 8701](https://subaya-dev.com/fpga-llm/projects/360/jobs/8701), `CHECK FAILED`), closed unmerged. The check summary names the sim run and links its log |
| `ci/run --set pr` | exit 0 at 73d0cf2: sim 7785, `checks=310 errors=0` |

## env 3.A results

| Check | Result |
|---|---|
| REUSE, before | host run 11713 at e493aa4: not compliant (`Files with copyright information: 0 / 29`, `Missing licenses: Apache-2.0`) |
| REUSE, after | host run 11715 at c684e57: compliant with REUSE 3.3, 43 / 43 files (`reuse` 6.3.0, run ad hoc with `uvx --from "reuse[charset-normalizer]==6.3.0" reuse lint`; env 3.B makes it the pinned `reuse-lint` check) |
| `plain-smoke` after the headers | sim 11732 at 44ee6b2 (PR #8's `plain-smoke` check, job 12700): `TB_RESULT tb=ss_smoke_tb test=count seed=1 checks=310 errors=0`, RyuSim 2.4.0-8545bd4. It stands in for `ci/run --set pr` (sim 11717), which was never placed while `runner-home1` was full (subaya-platform #1080) and was cancelled at 900 s |
| Negatives after the headers | `neg-sim-fail-check` sim 11730, uploaded from e6180df (its `result.json` says 44ee6b2: SlotShield #9, fixed in env 3.B), log sha256 `2bd85a504cfecb71c56ff9df2b23229dbff9e91c147677c0456bfe1847b24e82`, `CHECK FAILED ss_smoke_tb.sv:63`. `neg-sim-bad-assert` sim 11740 at 44ee6b2, log sha256 `817a3462450a818fb3ea6637bda1b5e5d98dad7b1b27ba6df83cb7d13e3dfb77`: Subaya `succeeded` (RyuSimAlt #888), `ci/run`'s backstop failed it. Both red as expected, run with `CI_WAIT=60m` |
| svlint | not run then: subaya-platform #930/#879, fixed 2026-12-22 by #1087; see env 5 results |

## ss 1.A results (golden model vs NIST ACVP ML-KEM-768)

Vectors: NIST ACVP-Server 3adf0837, 167 ML-KEM-768 cases (`verif/kat/vectors/VENDOR.md`). Golden model: `verif/golden/` (design 1595), called through DPI-C with packed bit vectors. Every run is on RyuSim 2.4.0-8545bd4. Commits are the uploaded HEAD, taken from `ci/run`'s start line.

**Final evidence, at af21e58** (the PR's head after the rebase onto env 3.A and the licence headers).

PR #11 was squash-merged as 94cc9b5, so the commits below are not on `main`. Two tags keep them reachable: `evidence/ss-1a-final` (11d4785, the PR's last head; af21e58 is its parent) and `evidence/ss-1a-pre-rebase` (9489ee7, the head before the rebase; its history holds every commit in **How we got there**). Fetch them with `git fetch origin 'refs/tags/evidence/*:refs/tags/evidence/*'`.
 `ci/run --set pr` exit 0, then the negatives, one run at a time with `CI_WAIT=60m` (subaya-platform #1080):

| Job | Sim run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `plain-smoke` | sim 11767 | af21e58 | `checks=310 errors=0` | `6e160890c9192f6d097cfc6cf5dcbf0e197410a5ca2fc91b2cc43f404cd48a64` |
| `golden-kat-keygen` | sim 11768 | af21e58 | `checks=53 errors=0`: all 25 keyGen cases | `1a5567487d2aa23b8c0df76bbc43cfc800713d79bbe92ce45acb495f95cc4532` |
| `golden-kat-encaps` | sim 11770 | af21e58 | `checks=103 errors=0`: all 50 encapsulation cases | `286e7fa278a4caaa1aa473ca01b774308fcc67d6812929207b0c62cc4a09d229` |
| `golden-kat-decaps` | sim 11771 | af21e58 | `checks=70 errors=0`: all 52 decapsulation cases, implicit rejection and 15 seed-format keys included | `3ba5b813570cad136914e2dc5a2b2d3e7771b883c8bfbd4318fef8baa3a0026f` |
| `golden-kat-ekcheck` | sim 11774 | af21e58 | `checks=23 errors=0`: all 20 encapsulation-key checks (FIPS 203 §7.2) | `5d9012e1ec6c236f11f74919ceb5c9237399dc08ad98f59bfea9a7a72f8d4748` |
| `golden-kat-dkcheck` | sim 11778 | af21e58 | `checks=23 errors=0`: all 20 decapsulation-key checks (§7.3) | `0fafc7a7707734d603fdf3d396689daf49441a89e7b35252453d0c0fb9a346fd` |
| `neg-golden-kat-corrupt` | sim 11779 | af21e58 | red as expected: one `CHECK FAILED … tcId=26 field=k`, `checks=103 errors=1` | `ef727e04dfe754b6981a3a85ff76604b6479f7ff561d10c4a72ef241673e0939` |
| `neg-golden-kat-novectors` | sim 11782 | af21e58 | red as expected: `vector file not loaded: cannot open /src/verif/kat/vectors/missing.hex` | `abc64e702f64245bf63013df86a7c79ce518ac31a041844d548351aeda78acc2` |
| `reuse lint` (host lane) | host run 11766 | af21e58 | compliant with REUSE 3.3, 58 / 58 files, `NIST-Software` among the licences | — |
| PR checks (PR #11) | [12757](https://subaya-dev.com/fpga-llm/projects/360/jobs/12757) `plain-smoke`, [12758](https://subaya-dev.com/fpga-llm/projects/360/jobs/12758) keygen, [12760](https://subaya-dev.com/fpga-llm/projects/360/jobs/12760) encaps, [12761](https://subaya-dev.com/fpga-llm/projects/360/jobs/12761) decaps, [12762](https://subaya-dev.com/fpga-llm/projects/360/jobs/12762) ekcheck, [12763](https://subaya-dev.com/fpga-llm/projects/360/jobs/12763) dkcheck | 11d4785 | all six `subaya-connector` checks pass | — |

**How we got there** (the test-first order the plan prescribed, and Subaya's capacity on 2026-12-22):

| Step | Sim run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `golden-kat-keygen` before `ci/run` passed DPI files | sim 11601 | 8d3b6de | red as planned: RyuSim stops with `FATAL: DPI import 'ss_golden_selftest' … was called, but no C definition … is linked`, a clear runtime error and not RyuSimAlt #512's silent stub | `f58880d9366134a63a4db3c7b8d675764cd26b14a7a7f0814a6a3d81c10a1fca` |
| `golden-kat-keygen`, placeholder model | sim 11651 | c4458bb | red as planned: `checks=53 errors=50`. The self-test and the 19,200-bit DPI echo pass, so marshalling and byte order are right | `55766d3bf450b8be10f29588625d00e913e79085f88bb3ff33abac7f9361dc9a` |
| `plain-smoke` with the `dpi` key | sim 11650 | c4458bb | `checks=310 errors=0` | `fd7a655ac529e4412dd79dc725eb23bd100c48bac0a759e8b0d71731722b77cb` |
| `golden-kat-keygen`, real model | sim 11652 | ea910f7 | green on the model's first run | `7349131e544ac0325219ea748b633adecc75e98af2cd7d3daf605696a5a0d090` |
| Unplaced, cancelled at the 15 min wait | sims 11653, 11705, 11727 | b7f900a, c8b184e, 2f23bca | never claimed on a saturated `runner-home1` (#1080; #1084 shows them as `running`). Each job was re-run once | — |
| encaps, decaps, ekcheck, dkcheck, both negatives, first pass | sims 11725, 11733, 11734, 11735, 11736, 11737 | 2f23bca (11725), ccbbfaf (11733)\*, 9489ee7 (the rest) | all green or red as expected | see the PR |
| `ci/run --set pr` before the rebase | sims 11744–11761 | 9489ee7 | 6 passed | — |

\* Sim 11733's `result.json` says 9489ee7: it stamps the commit at write time, and a README-only commit landed while the run was in flight (SlotShield #9, fixed in env 3.B, PR #12: `ci/run` now reads the commit once per job). The run uploaded ccbbfaf.

## env 3.B results

| Check | Result |
|---|---|
| `reuse-lint` via `ci/run` | green: host run 11780 at d33307e; red (unlabelled file, never pushed): host run 11781 |
| `secret-scan` via `ci/run` | green: host run 11785 at 0d8c7f4; red (default and our rules, never pushed): host run 11788 |
| Host-lane backstop | `neg-host-no-check` host run 11773 at f8cb83c: exit 0 with no `REPO_CHECK` line, failed by `ci/run` |
| SlotShield #9 | host run 11793: uploaded 0d8c7f4, an empty commit (b60474b, never pushed) was made mid-run, and `result.json` names 0d8c7f4 |
| After rebasing onto ss 1.A (NIST vectors, `LICENSES/NIST-Software.txt`) | `reuse-lint` host run 11807: compliant, 64 / 64 files. `secret-scan` host run 11808: one false positive, `generic-api-key` on a public ACVP sha256 pin in `verif/kat/tools/acvp2hex.py`; a rule-, file- and value-scoped allowlist in `ci/host/gitleaks.toml` fixes it (host run 11811 green at 9c06e9d), and the red probe still fires every rule (host run 11812). The hex vectors trip nothing |
| Review round 1 (PR #12) | `licence-server-var` missed Tcl `set env(LM_LICENSE_FILE) …` and csh `setenv …` (host run 11831); fixed in 75cc64f, the red probe catches all five licence lines (host run 11834), green at 75cc64f (`secret-scan` 11838, `reuse-lint` 11840) |
| `lint-sv` | blocked: `ci/run lint-sv` at 595aef6 exits 1 with #930's "no backend image configured for tool_slug=svlint" |
| PR checks | PR #12: all 8 `pr`-set checks green at 75cc64f (merged as 3016825). Throwaway PR #13 (a file with no licence and a canary): `reuse-lint` red, naming `docs/red-check.txt` (host run 11878); `secret-scan` red, rule `slotshield-canary`, value redacted (host run 11879); closed unmerged |
| Ruleset | ruleset 30237390 created by `ci/protect` from 3016825; `ci/protect --check` exits 0. Drift test (`lint-sv` put in `pr` in a copy of the catalogue): a `+ lint-sv` diff and exit 1. `gh pr merge 13` refused: "the base branch policy prohibits the merge". A direct push of an empty commit to `main` refused: `GH013 … Changes must be made through a pull request`. This PR is the first to merge through it |

## ss 1.B results

`kat-regen` (SlotShield #10, plan ss 1.B Tasks 4–5) on the host lane. It fetches NIST ACVP-Server 3adf0837, re-runs `acvp2hex.py` and compares the output with the committed vectors:

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `kat-regen` before the script existed | host run 11905 | 1581a2d | red as planned: `sh: 0: cannot open ci/host/kat-regen.sh`, no `REPO_CHECK` line | — |
| `kat-regen` | host run 11911 | c211359 | pass: all five files `identical`, sha256s as in `verif/kat/vectors/VENDOR.md` | `d723cd8932741fe4676baee3eee20d2b3af95c4712729a2aa06327fdfe795b85` |
| `kat-regen`, one byte of `mlkem768_encaps.hex` flipped (local throwaway commit 1fc0515, never pushed) | host run 11912 | 1fc0515 | fail as expected: `mlkem768_encaps.hex: DIFFERS at byte 886`, the other four `identical` | `baa5b501ac031870efe7ec0ad02b1f2c251ef5372dbea437a1b50215161b9640` |

## 2.A results (env 2, design 1537)

**Amendment (coxswain, 2026-12-22, design 1537 / plan 1551 Task 3).** After the banner, the image prints `count XXXXXXXX build YYYYYYYY` every second: a 32-bit counter and `BUILD_ID`, 8 uppercase hex digits each. Why: Subaya's bench lane is listen-only (#1044; `--uart-send`, #1082, is not scheduled), so in 2.C the board's own output is the acceptance. A fixed banner can't tell a fresh bitstream from a stale one, or a running fabric from a wedged one. **Until subaya-platform #1097 lets the generated flow pass the commit in (scheduled as Subaya "build 10"), `BUILD_ID` stays at its sentinel `DEADBEEF`, so hardware prints `build DEADBEEF`.** 2.C's programming build will be a fresh build carrying the real id.

| Check | Result |
|---|---|
| Bring-up sims, red against the stub (Task 1) | `bringup-banner` sim 11525 at 948f016: `WATCHDOG` (checks=2 errors=1) |
| Bring-up sims, green | at e6989d7, RyuSim 2.4.0-8545bd4: `bringup-banner` sim 11860 (checks=603 errors=0), `bringup-echo` sim 11880 (checks=407 errors=0), `bringup-echo-during-banner` sim 11942 (checks=355 errors=0); log sha256s in the PR. First green before the merge with main: sims 11529/11530/11531 |
| `ci/run --set pr` after the merge with main | 9 of 9 pass at e6989d7 (sims 11827 to 11880, plus 11942; see the PR for why `bringup-echo-during-banner` was rerun) |
| Libero lane tests | `sh ci/lib/libero_test.sh`: 12 of 12 pass at e6989d7, and 12 of 12 fail against main's `ci/run` (one case more than the plan's 11, added in 3f92ec7) |
| `core-probe` (`libero-cmd`) | build 789 at a69b786: `Actel:SgCore:PF_INIT_MONITOR:2.0.308`, the only version in `/usr/local/microchip/common/vault`; `DEVICE_INIT_DONE` among its default ports; its defaults enable calibration status for banks 0/1/2/4 only. Builds 776-778 had found an empty vault (subaya-platform #1083) |
| `bringup` green, pre-amendment | build 790 at e6989d7: timing met, worst slack 17.789 ns at 20 ns, `.job` sha256 e50ca7023a870e2d9ccacd6ac0ad44bc794d0595536ef1bfeecfbbbd5de763b7; first returned exit 3 (840 s cap, #908), then `ci/run --follow 790` exit 0 |
| `bringup` red | build 791 at b7ea887 on throwaway branch `cox/env-2-red-timing` (1 ns): Subaya `succeeded`, timing failed, worst slack -1.353 ns, `ci/run` exit 1. Branch deleted |
| Pins and banks | build 790's `bringup_top_pinrpt_name.rpt`: all 11 ports on their PDC pins, LVCMOS33; H7 (`GPIO239PB5`) is listed as **Bank5**. `bringup_top_bankrpt.rpt`: Bank4 Vddi 3.30v (10 I/Os), Bank5 Vddi 3.30v (1 I/O, of 12), no conflicts. Libero derives each bank's Vddi from the I/O standards we set, so this agrees with the schematic reading (SCH 15: the B5 pins share 3P3V) but does not prove the board's rail on its own |
| Amendment sims, red | sim 12040 at 185d158 (no `BUILD_ID` parameter yet: elaboration error); sim 12063 at 8759338 (12 errors: the testbench expected lowercase hex, because `%X` prints a-f in lowercase per 1800-2017 Table 21-1; fixed in the testbench) |
| Amendment sims, green | at c168044: `bringup-banner` sim 12100 (checks=1520 errors=0: banner, then `count` 0/1/2 with `build 1A2B3C4D`, each line exactly one period apart, and the default instance's `BUILD_ID` = `DEADBEEF`), `bringup-echo` sim 12123 (checks=407), `bringup-echo-during-banner` sim 12127 (checks=355) |
| `bringup` green, sentinel | **build 793** at c168044: timing met, worst slack 16.201 ns at 20 ns, `.job` sha256 600f8fb1e51baafad93c7ebb88689d960f2716ecfe6b9951e390b7ed4ab7d7cb; Synplify's `bringup_top.srr` records `BUILD_ID=32'b11011110101011011011111011101111` (0xDEADBEEF); pins and banks as build 790. Superseded by 796 after review |
| Review fixes (env-2-review, PR #16) | `ci/run --follow` now records the commit the build was submitted at (from its exit-3 `result.json`) or `null` with a reason, never the follower's HEAD: `libero_test.sh` 16 of 16 pass at 4496b38, and the 2 new cases fail against the old `follow()`. `bringup_top` sets no `BUILD_ID`, so `SsBringupCore`'s default is the only source; the banner test now decodes the default instance's UART and checks it prints `count 00000000 build DEADBEEF` |
| Review sims | at 4496b38: `bringup-banner` sim 12752 (checks=1690 errors=0), `bringup-echo` sim 12767 (checks=492), `bringup-echo-during-banner` sim 12771 (checks=436); RyuSim 2.4.0-8545bd4 |
| `bringup` green, sentinel, at review | **build 796** at 33070ca: timing met, worst slack 16.201 ns at 20 ns (as 793), `.job` sha256 477a349ef59c78546d01cf2bbc682548d34a3009c81f4033aa673391e9ec3278; first exit 3, then `--follow` recorded the submitted commit 33070ca. Pins and banks as 790. **The image for 2.C's first PROGRAM** |
| Programming | none, by decision (question 2172); the first PROGRAM is 2.C's Subaya bench run |

## env 5 results

Every lint run is svlint 0.9.3-cd4e620 on Subaya's hosted pool, through `ci/run lint-sv`. Commits are the uploaded HEAD. Probe commits were never pushed.

The branch was rebased onto `main` c020dcc (ss 1.B) after these runs. The uploaded commits map to the pushed ones; the linted and simulated files and the `lint-sv` and `plain-smoke` jobs are identical, and they differ only by ss 1.B's changes from `main`: ec4c8a9 → d3ba5f2, e5f7a81 → 5e41165, f1bc0dc → 3fd4929. The rebased head was rerun, see "Green, rebased".

| Check | Result |
|---|---|
| Lane, before the fixes | lint run 11937 at ec4c8a9, log sha256 `de67b0cc6debbdf05799aeca90699e9b654109ddd462536544c9e921c69840e7`: 8 violations in `SsSmokeCounter.sv` (7 breaches of the standard, 1 svlint bug), `status: failed` |
| Canary behaviour | `plain-smoke` sim 11938 at e5f7a81 and sim 11983 at f1bc0dc (log sha256 `3b656ec24ca76f40bf4f9f934e861143cfdddd87505a0d75d363f9aa48f1fb95`): `checks=310 errors=0` after `var` ports, the `,` event list and the final `else` |
| Red on a break (never pushed) | lint run 11953 at probe 6e0bab5, log sha256 `0392e9d1d3a728fb4f4490a7974af341f866b4c90c98eac89d827f8f1b988f0b`: one `prefix_input` violation (`i_en` → `en`). The first attempt, lint run 11943 at probe f287b43, also caught `style_keyword_newline` on an aligned `else`, fixed in f1bc0dc |
| Config error (never pushed) | lint run 11979 at probe 99e0dfe, log sha256 `6b9cd5c88e4792d481f7121a1a4391caade8dbc44c85bc840d2a3453393fa191`: `case_defualt` is a TOML parse error (`unknown field`), exit 2, `status: error`, no violations |
| Green | lint run 11982 at f1bc0dc, log sha256 `76aa52a61b90fb324483368cb05b118b14975f2765f040ade838293afc540d41`: 0 violations in 1 file |
| Green, rebased | lint run 11989 at 82f735e, log sha256 `61a20795fc731080a47cf5dcdeb8dfb29c1984da5d347917a0bdd959c73b63ab`: 0 violations in 1 file |
| PR checks | PR #17: all 10 `pr`-set checks green; `lint-sv` posted by `subaya-connector` (app 3943508) as lint run 11998 (job 12972, svlint 0.9.3-cd4e620, exit 0), the first lint-lane check S1 has posted; merged as 0839238. Throwaway PR #18 (`i_en` → `en` in the DUT and the bench's named connection): only `lint-sv` red, lint run 12036 (job 13011), one `prefix_input` violation at `SsSmokeCounter.sv:11`, log sha256 `800c2e1f7375588571ad66061a967a1f7c471f441f2af337582e3c681fc957a6`; `gh pr merge 18` refused: "the base branch policy prohibits the merge"; closed unmerged |
| Ruleset | from `main` 0839238: `ci/protect --check` exit 1 with only `+ lint-sv`; `ci/protect` updated ruleset 30237390; `ci/protect --check` exit 0. Required: the 10 `pr`-set jobs, `lint-sv` included. Bypass actors unchanged (`subaya-connector` only). This PR is the first to merge with `lint-sv` required |

## ss 3.A results

Polynomial units (design 1629, plan 3.A). Every sim run is RyuSim 2.4.0-8545bd4 on runner-home1 through `ci/run`, one at a time (`CI_WAIT=60m`, and `CI_CLAIM_WAIT=3600` once PR #22 merged). Lint runs are svlint 0.9.3-cd4e620, and host runs are the repo's own checks. Commits are the uploaded HEAD.

**Rebases and reachable evidence.** The branch was rebased onto `main` three times: c3c4621 (PR #22), 0ba3303 (env 2.A, PR #16) and be8f94b (subaya-connector's `.subaya/project.toml` commits). Each run's original commit is kept reachable by a tag on the history it was made on: `evidence/ss-3a-pre-rebase-1` (21e8b6b), `-2` (3c9bf36) and `-3` (8361527). The **Commit** column gives `run commit → commit on the PR branch`. Each pair differs only in files `main` changed (the bring-up, Subaya and `ci/run` files, plus main's own rows in `ci/jobs.toml` and this file). The two negatives were re-run at ad5ad9e, a commit on the branch, so the proof that the checks can fail sits on a reachable commit.

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `golden-poly-roundtrip` — red as planned: FATAL DPI import ss_golden_ntt not linked | sim 12765 | 1c7bca2 → 38cde01 | fail | `9866389df80ffe31195d92e504c100911989e6978992c19bc13ca78c1a9caac6` |
| `golden-poly-roundtrip` | sim 12772 | 21e8b6b → 9a2f479 | pass | `c46e87c551de569556287414c756d8b40548f7b41e4bb7f5ffb0bc3646b78822` |
| `golden-poly-schoolbook` | sim 12784 | 21e8b6b → 9a2f479 | pass | `b2f235497b247a129379ab0ba9016652dab63ff182440d42d63c8a031925b865` |
| `golden-poly-compress` | sim 12799 | 21e8b6b → 9a2f479 | pass | `00c1f7b18da23c2a73f770933c3d3e9f0955f3fdafafb5ee5947cd7ae797ea84` |
| `golden-poly-cbd` | sim 12801 | 21e8b6b → 9a2f479 | pass | `024d6f385dff1ebd725d53fc5182dc96a34932516042112f3871012233c0e7da` |
| `golden-poly-sample` | sim 12805 | 21e8b6b → 9a2f479 | pass | `1d9236c67ad39091a4be735bc858385652d9291223099ffc43034c1ed3d4ab3b` |
| `golden-kat-keygen` — re-proven on split SampleNTT | sim 12807 | 635512b → 9a2f479 | pass | `5b5ce870415c7750fcfe614cb61a13b663284931c32cdc3be6189e4c57fedf0e` |
| `golden-kat-encaps` — re-proven on split SampleNTT | sim 12808 | 635512b → 9a2f479 | pass | `6326390aab8ce4b05a29a15f37e1f561e18ff7771118284749696ff02bdb884d` |
| `golden-kat-decaps` — re-proven on split SampleNTT | sim 12809 | 635512b → 9a2f479 | pass | `5d8c5fbba6bb535a45d27990d96840292a9f0ce63d4535e65da3aa729ec95cc6` |
| `golden-kat-ekcheck` — re-proven on split SampleNTT | sim 12810 | 635512b → 9a2f479 | pass | `4ea206bfbddca123658b3aa108daa20e5adb1f22bdbfb5a9ddedb48b39eb8c38` |
| `golden-kat-dkcheck` — re-proven on split SampleNTT | sim 12811 | 635512b → 9a2f479 | pass | `e7b70f8485e52074e90cb505419979a02c40b1d94a8b954d9b5584576e0fbb5b` |
| `poly-modaddsub` — red as planned: no ssPolyPkg | sim 12812 | 136ee18 → 326e1a5 | fail | `bfa89d42245e083b170873894034b88b1cc09a33b72542021075ec1574f1f509` |
| `poly-modaddsub` | sim 12813 | 74ae136 → 93fc324 | pass | `125359e58e883f71c2ccf1ee7ca2b6682ca0768e90402045c5451f79ce67c215` |
| `lint-sv` | lint 12814 | 74ae136 → 93fc324 | pass | `4ad289f1a717a361bbbb0dfcca10d60203243be2165770cbfb744652e5e98cb6` |
| `poly-modmul-0` — red as planned: no SsModMul | sim 12815 | e0aa80a → b00fadc | fail | `a83d7af0a6e21b76558c78db43978b9b68d1f531ce6c7bb0e53b57da0b4d12e0` |
| `poly-modmul-0` | sim 12816 | fb0a92f → 178475a | pass | `ce88289ff1b7f6d3f64e18dc02d18b290084216c24f23a599415df0cb433c88a` |
| `poly-modmul-1` | sim 12817 | fb0a92f → 178475a | pass | `915b395498ecd3258a74854564904715b0b228dc38ad3389f4c69c125d08c93b` |
| `poly-modmul-2` | sim 12818 | fb0a92f → 178475a | pass | `a16048965b82486b2fe2107a990c546889910982e2f293a7fc31d7c516508491` |
| `poly-modmul-3` | sim 12834 | fb0a92f → 178475a | pass | `fee01f9bec1424fff6ad4b2c19857b028826376d96c98f62614ad4845efcb526` |
| `lint-sv` — red: svlint package_identifier_matches_filename on `import ssPolyPkg::*;` (SsModMul.sv:18) | lint 12849 | fb0a92f → 178475a | fail | `04b14e49e42a65762133201d7c7e223764e102494001c0ba403d8087a3cadc90` |
| `lint-sv` — red: package rule, plus two `begin : l_lat*` labels in SsPolyRam (style_keyword_maybelabel) | lint 12851 | 76a1324 → 8a90e4e | fail | `d20dcb1e7335f40b8a10fea6b2e129cc7c4b3b21445d39c2a3836274045b71ca` |
| `lint-sv` — package rule off, labels fixed: green | lint 12853 | a823950 → e1eb22f | pass | `d6b6dc13682bbe1ec9af4e289efc9ec0d093544295656b8f646b96d85d801c7c` |
| `poly-elem-add` — red as planned: no SsPolyElem | sim 12855 | 0341d08 → e625af4 | fail | `4b44a37a5545118787ea2d7398c6d5997eee1479523bb0732ebfe04e9f56fe88` |
| `poly-elem-add` | sim 12857 | 365fca8 → 3452b3c | pass | `bae07836a0a8a8fed88679526cdca51656a43cf388a9f1b60707c284de1ac9e5` |
| `poly-elem-sub` | sim 12860 | 365fca8 → 3452b3c | pass | `cf051c728d3530204e090449affddaad194a1248816b33370bcbc375d6a3ec8c` |
| `poly-compress` | sim 12862 | 365fca8 → 3452b3c | pass | `12af9344368e2fc5d59f88e2ba8f45f7eaf9faa9c160eb52ade9e83a28db2aa5` |
| `poly-decompress` | sim 12865 | 365fca8 → 3452b3c | pass | `5a90152669d42ce398c45d95d79686569119263e830702faa913285001a7c437` |
| `lint-sv` | lint 12867 | 365fca8 → 3452b3c | pass | `38fa47d15660c7810263aac765467575c5133b8ed87bec56ad3b4dce6c9c889d` |
| `poly-cbd-bytes` — red as planned: no SsPolyCbd | sim 12870 | 1443869 → 04659ca | fail | `bcf4d410416a69a0ccd334d0fff9b62d639118c4d5dbac9e93a0552708b8c43c` |
| `poly-cbd-bytes` | sim 12872 | 7f0863b → d9e56a1 | pass | `a11030f515fecdb0a0880e53ba17821a1d07408df08e2609b925355f6c59cee9` |
| `poly-cbd-rand` | sim 12873 | 7f0863b → d9e56a1 | pass | `ccf6abf2641741a6d42262fc1e9e6105567ac3cf2ff15298204b6bd6290568d7` |
| `lint-sv` | lint 12875 | 7f0863b → d9e56a1 | pass | `a1f35cda591233a3701f43f95052d2602d9fcec99649e93587abbf9a3b7d822c` |
| `poly-sample-ntt-seed` — red as planned: no SsPolySampleNtt | sim 12877 | 76516ea → 959ce44 | fail | `9255791796b44a9e1be6c18d65b3ea7a8ac905f292c2103a9487660b74ce800f` |
| `poly-sample-ntt-seed` — results matched (errors=0) but the bench hold assertion fired on the abandoned end-of-job beat; fixed in b09d7bc | sim 12879 | 41c6e29 → 2fb5c7a | fail | `b1b5c4f3e0236806344f52027cca6a85c72f6666ee185b0a4e11a6ce521cea47` |
| `poly-sample-ntt-stall` — results matched (errors=0) but the bench hold assertion fired on the abandoned end-of-job beat; fixed in b09d7bc | sim 12881 | 41c6e29 → 2fb5c7a | fail | `e1ca6d15742e42ac94ffbe42f2849a823879ab982b8d2879a7dee681f80df1a3` |
| `poly-sample-ntt-reject` — results matched (errors=0) but the bench hold assertion fired on the abandoned end-of-job beat; fixed in b09d7bc | sim 12883 | 41c6e29 → 2fb5c7a | fail | `d9381b08e7e39af98ee7ecb26383be4843e41bf43adccc448a5caa1e0fba2191` |
| `poly-sample-ntt-seed` — green after the bench hold-assertion fix | sim 12884 | b09d7bc → 17cce26 | pass | `d3e4ddec3dfde7767aac0b20c45f214e13f4df7a3b61370f3fa7fae92823c20a` |
| `poly-sample-ntt-stall` — green after the bench hold-assertion fix | sim 12885 | b09d7bc → 17cce26 | pass | `b3df4b520b35e12b5cf86062ebc65999db464e34124f85610adba48be1c51079` |
| `poly-sample-ntt-reject` — green after the bench hold-assertion fix | sim 12886 | b09d7bc → 17cce26 | pass | `78bce0edd2920cd7ec097ea1d9ed01fee6c971c39b87387ecab83294a20fe22f` |
| `lint-sv` — 9 files | lint 12887 | b09d7bc → 17cce26 | pass | `6c720e013f1beb064bbf4e7b0e94a970950153fae566d773ead675ce0bef1c13` |
| `neg-poly-corrupt` — red as designed: errors=1, add, case 2, coefficient 0 | sim 12888 | bdd9080 → f26e5cf | fail | `205ba0adcecb7a0a6c8fe2299df22fe59a56065e36895c0207d9a327589c5b72` |
| `neg-poly-latency` — red as designed: errors=105, one per operation | sim 12889 | bdd9080 → f26e5cf | fail | `fd571fee414ddf194ce2d0e4eafa34742b372b70b9dffe0598d1da1f8dc98076` |
| `plain-smoke` — full pr set | sim 12890 | b765d07 → 4a78fa8 | pass | `f61b9f1e5ab96a2c3531e9086573cfcc6336f70bcff035ddf265e4c18f6e6311` |
| `golden-kat-keygen` — full pr set | sim 12891 | b765d07 → 4a78fa8 | pass | `3c10dd714a1928503ae57df36ca16c9dddaf2b1cccfc2a8e78672ae5a37cc282` |
| `golden-kat-encaps` — full pr set | sim 12892 | b765d07 → 4a78fa8 | pass | `99535d65d1d6eca018183cc2824805074ae84202763f64d957349df6bc53a836` |
| `golden-kat-decaps` — full pr set | sim 12893 | b765d07 → 4a78fa8 | pass | `fb2f51aa5e9448cc02667e1c929f459fb21d0bfe1eba81de0282e34fcc8a7e4c` |
| `golden-kat-ekcheck` — full pr set | sim 12894 | b765d07 → 4a78fa8 | pass | `f95640958dec58fb49d4976c45b1af25cf3e3415cac3d839841630640c6735c3` |
| `golden-kat-dkcheck` — full pr set | sim 12895 | b765d07 → 4a78fa8 | pass | `e32a0bddffa52915a918047a04e112e09565d2df33e02c3a22f4603d40a177dd` |
| `golden-poly-roundtrip` — full pr set | sim 12896 | b765d07 → 4a78fa8 | pass | `67d41b175c4eea76ec4fc2ceed3efc1a87c4fdc3b89cf45ac798d677f91e9a0a` |
| `golden-poly-schoolbook` — full pr set | sim 12897 | b765d07 → 4a78fa8 | pass | `a45b09029a08663f743baa6332242c3f50bb44dea916cc0068892cd439a29145` |
| `golden-poly-compress` — full pr set | sim 12898 | b765d07 → 4a78fa8 | pass | `aab6b63f8b0f44c6ff493cd16e51b3c620c5c0fa3c579c131d6754d686ef7464` |
| `golden-poly-cbd` — full pr set | sim 12899 | b765d07 → 4a78fa8 | pass | `01910660581492779d2c633f423fb540e37c5cd8aea2d330f0b9af8dc231d42c` |
| `golden-poly-sample` — full pr set | sim 12900 | b765d07 → 4a78fa8 | pass | `1c22e9b999921dc096536c6d8bb76b806177b348009c0bc90399c28833bd15b7` |
| `poly-modaddsub` — full pr set | sim 12901 | b765d07 → 4a78fa8 | pass | `560b5b3901502f755c9ffb7f0f74356b7efabd3ff20401fab874b28fdb31dd53` |
| `poly-modmul-0` — full pr set | sim 12902 | b765d07 → 4a78fa8 | pass | `7e2857a2eae6b234982e6d04a60d742ef07bfd9c89fc86df722ab3c07c04cbdf` |
| `poly-modmul-1` — full pr set | sim 12903 | b765d07 → 4a78fa8 | pass | `ec8ef5a7995dae4ddb2f7b4f06aa4257f6d48cf72e7e879570533cf81f4edf60` |
| `poly-modmul-2` — full pr set | sim 12904 | b765d07 → 4a78fa8 | pass | `7a4fb46b973a7398ee4116dce5cb93de6d5a865c9b390eafdfa2a5dd9643afc2` |
| `poly-modmul-3` — full pr set | sim 12905 | b765d07 → 4a78fa8 | pass | `9a39a43cd4821f5b1896bec006538685a480059b14bee7debb00c96f93338ae2` |
| `poly-elem-add` — full pr set | sim 12906 | b765d07 → 4a78fa8 | pass | `87fa4954e7255d62421c8192031d146f20458ed3140b51cb53b8f4ff06429f73` |
| `poly-elem-sub` — full pr set | sim 12907 | b765d07 → 4a78fa8 | pass | `39ecac885d5010763a5682bce7a06c1a756ab4a18f2b179c19f568f404f62932` |
| `poly-compress` — full pr set | sim 12908 | b765d07 → 4a78fa8 | pass | `789847900ba5bf184de24a87cf5c4b76fd0c1ca3afc0fcd143a288b48a9e50e6` |
| `poly-decompress` — full pr set | sim 12910 | b765d07 → 4a78fa8 | pass | `f725a1a33c8066ea57f3a2b2d79ba8b234feec42fb4e2e1deaf82a750aee70e7` |
| `poly-cbd-bytes` — full pr set | sim 12911 | b765d07 → 4a78fa8 | pass | `77dd07ff2d9c08fa65a85a5b328e03b2306f220f534d232c1568715ae8051120` |
| `poly-cbd-rand` — full pr set | sim 12913 | b765d07 → 4a78fa8 | pass | `a7cc7f551119b6517aea503973ed2fb7c48297fdd6c6f55540eeaf098e3bd3d6` |
| `poly-sample-ntt-seed` — full pr set | sim 12914 | b765d07 → 4a78fa8 | pass | `a1dfc39dc49642b86aed4862e3f4525213bb9f14d457f111cb680eec04c5ed47` |
| `poly-sample-ntt-stall` — full pr set | sim 12916 | b765d07 → 4a78fa8 | pass | `e5701273784f834b3b5ffaf644ba0248e44b7bd2bca9736a825364fee71a0d2e` |
| `poly-sample-ntt-reject` — full pr set | sim 12917 | b765d07 → 4a78fa8 | pass | `eea38b5ee83716aaf140a33dd414f34f2ab15d2a2c070cf3c88f4054e899590d` |
| `bringup-banner` — full pr set | sim 12918 | b765d07 → 4a78fa8 | pass | `27c6ae023b24f9cf28979740f3e3d32c3b1bcb4e9cfc9d76fd8f22233a3213fa` |
| `bringup-echo` — full pr set | sim 12946 | b765d07 → 4a78fa8 | pass | `54807460d273fa9c07c7083e7359d48893839e76ae3b4773ea2769488b6ae2bf` |
| `bringup-echo-during-banner` — full pr set | sim 12964 | b765d07 → 4a78fa8 | pass | `afc0e453c5dc59bc488e7fa725f386ed88146fe4b24b9c406877e0edc20948a1` |
| `lint-sv` — full pr set | lint 12967 | b765d07 → 4a78fa8 | pass | `1a9d800932ab8eb121894c61adc716878b434327949609e6be6b77b82c1cbe6e` |
| `reuse-lint` — full pr set | host 12969 | b765d07 → 4a78fa8 | pass | `63e74ab3ef9560398bc316dcc3d4d28c44c4a43dc14941a0497327df4332b1f8` |
| `secret-scan` — full pr set | host 12970 | b765d07 → 4a78fa8 | pass | `682e2d3b4b872f4d246271001256d4daca61a47d5133aaf986a768b19437b08d` |
| `kat-regen` — full pr set | host 12971 | b765d07 → 4a78fa8 | pass | `93b4db788631aa70854929b6fdadbc233d2878df18f49aca42a2f196278876b0` |
| `neg-poly-corrupt` — re-run at the reachable head: red as designed, errors=1, add, case 2 | sim 13023 | ad5ad9e | fail | `c11abab013b495a1278c5cdd2ee1fc507286e82b9f345276ba1c39df44337c74` |
| `neg-poly-latency` — re-run at the reachable head: red as designed, errors=105 | sim 13042 | ad5ad9e | fail | `31a41032377791be9c69aa7648773268b03b1faa77315af87b0d179be083e5d8` |

**Required checks (after PR #24 merged as 15db340, 2026-12-22, on the coxswain's go).** From `main` 15db340:
- `ci/protect --check` exited 1. The drift was exactly the 18 new `pr` jobs, all additions: `golden-poly-{cbd,compress,roundtrip,sample,schoolbook}`, `poly-cbd-{bytes,rand}`, `poly-compress`, `poly-decompress`, `poly-elem-{add,sub}`, `poly-modaddsub`, `poly-modmul-{0..3}` and `poly-sample-ntt-{reject,seed,stall}`.
- `ci/protect` printed "updated ruleset 30237390" and exited 0.
- `ci/protect --check` printed "ruleset 30237390 matches the pr set" and exited 0.

PR #24 was squash-merged, so the branch's own commits (ad5ad9e, the `→` commits above) are kept reachable by the tag `evidence/ss-3a-final` (5930878, the merged head).

The ruleset now requires 32 checks. Its bypass actors are unchanged, before and after: subaya-connector only (`actor_id` 3943508, Integration, `always`).

## ss 2.A results (golden FIPS 202 vs NIST ACVP SHA-3/SHAKE)

Vectors: NIST ACVP-Server 3adf0837, the byte-aligned AFT/VOT cases of six SHA-3/SHAKE directories: 151 SHA3-256, 86 SHA3-512, 505 SHAKE128, 251 SHAKE256 (`verif/kat/vectors/VENDOR.md`, "FIPS 202"). Design 1630, plan ss 2.A (doc 1632). Every sim is on RyuSim 2.4.0-8545bd4. Commits are the uploaded HEAD.

The branch was rebased onto `main` c3c4621 (PR #22, `CI_CLAIM_WAIT`) partway through. Runs before the rebase name their pre-rebase commit; the files they ran are identical after it (the rebase added only #22's `ci/run` change): b8a73a0 → 9017359, 972563b → d9fbadf, ca9a1c4 → e36d6d5, edf8535 → 6449fce. The tag `evidence/ss-2a-pre-rebase` (edf8535) keeps the pre-rebase commits reachable.

It was rebased a second time onto `main` 53f21b8 (env 2.A, subaya-connector's `.subaya/project.toml` and ss 3.A, PR #24). The tag `evidence/ss-2a-pre-rebase-2` (dfd35c2) keeps that history reachable. Its commits map 6449fce → 58bb587, 536aac1 → 0e1ec2c and dfd35c2 → a7d1d6c, and each pair differs only in what `main` added alongside: ss 3's golden NTT/poly blocks in `ss_golden_pkg.sv`, `ss_golden_dpi.c` and `ci/jobs.toml`, and main's sections of this file and `verif/README.md`. **Everything was then re-run at the final head 8bb5d95**: the full `pr` set and both negatives (the rows marked *final* below). The earlier rows stay as the record of how the stage got there.

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `kat-regen` before the script change | host run 12749 | b8a73a0 | red as planned: `acvp2hex.py refused the pinned inputs` (only the three ML-KEM sources fetched) | `ce52eea5d8a21c2fffe0fea28a9ca43721b24941f95a4fc05efa360282979c37` |
| `kat-regen` | host run 12750 | 972563b | pass: nine sources fetched, all nine files `identical` | `29011b957a46609c0e4e32b4b9553bbda42fe4794cc8fe0a79c161e3c6c8bd7a` |
| `kat-regen`, one word of `fips202_sha3_512.hex` changed (local probe 447cc01, never pushed) | host run 12751 | 447cc01 | fail as expected: `fips202_sha3_512.hex: DIFFERS at byte 307`, the other eight `identical` | `de14385c3b6e956ef1a4d15ceac7fe5cdd48e69917ecbc3285ac5971b06b6f9a` |
| `golden-kat-sha3-256` with no C behind the new imports | sim 12753 | ca9a1c4 | red as planned: `FATAL: DPI import 'ss_golden_sponge_new' … no C definition … is linked` | `6210158de05f0080d035b19e1dd7609f0dc74bb38cd7e9bfcbd75a899ca198ca` |
| `golden-kat-sha3-256` | sim 12769 | edf8535 | `checks=153 errors=0`: all 151 cases | `bdde67519fa3549a501c383074a4d3c972590283b865d261d1a12797e0a0fb3f` |
| `golden-kat-sha3-512` | sim 12770 | edf8535 | `checks=88 errors=0`: all 86 cases | `341a723bd183a2cf1205d904869d9356c87aa69e685ea4978c805b748ad56237` |
| `golden-kat-shake128` | sim 12773 | edf8535 | `checks=507 errors=0`: all 505 cases | `eca7b8ca71ee722bcc754e30697b3137f3bc3e9e8f2fdbfac39d6a5a973914e0` |
| `golden-kat-shake256` | sim 12785 | edf8535 | `checks=253 errors=0`: all 251 cases | `347620676a7e105cbefd10b90044d4e18ba931f322f2b9e2c08f002dc00ddbc7` |
| `golden-kat-f1600` | sim 12800 | 6449fce | `checks=44 errors=0`: lanes 0–1 against NIST SHAKE128("") (tcId 1392), 42 sponge words against one and two permutations | `80e2033b5211a2a5bfdc9a29ad1f6600faa5935ecafc89751758272f38f5b64e` |
| `golden-kat-trace` | sim 12802 | 6449fce | **red, RyuSimAlt #898**: `checks=616 errors=4`. All 568 replayed Keccak calls and all 32 call counts pass; 4 of 8 "tampered decaps K differs" checks fail because RyuSim evaluates the bit index of `ct_bad[$urandom_range(…)] ^= 1'b1` twice, so half the ciphertexts are not tampered | `e420d1b5b3e156dca3629dd1808296b0be7feec83d067521d13c340d463d3209` |
| #898 reproducer | sim 12806 | — (`suya sim run` of a 20-line module) | `v[f()] ^= 1'b1` and `v[f()] += 1'b1` call `f()` twice; IEEE 1800-2017 11.4.1 says once | `c0ba08de739b316fbc17aae014b4a74fb902d28dc66041571f8c1dc67e739767` |
| `neg-golden-kat-sha3-corrupt` | sim 12819 | 536aac1 | red as expected: one `CHECK FAILED … record 26 tcId=211 …: first differing output word 0 of 4`, `checks=153 errors=1` | `d4ab90cec3b322f2ec763a09b64c5a76354f694da813d63da87719763a7085a9` |
| `neg-golden-kat-sha3-novectors` | sim 12833 | 536aac1 | red as expected: `vector file not loaded: cannot open /src/verif/kat/vectors/missing.hex` | `7d9e726fdd6a1c74422ed59f67f3462b6295a911d0a8189fbb6f220889610741` |
| `golden-kat-trace` after the second rebase | sim 13502 | 450ef9c (local, never pushed) | **build error, my rebase mistake**: resolving the `ss_golden_dpi.c` conflict dropped ss 3's closing `}` of `ss_golden_sample_ntt_seed`. Fixed by folding the brace into 58bb587, the commit whose conflict it was | — |
| `golden-kat-trace` with the #898 workaround (David approved; revert in ss 2W) | sim 13504 | 8bb5d95 | `checks=616 errors=0`: 568 replayed calls, 32 call counts and all 8 "tampered decaps K differs" checks pass | `136f5d56b645c8e0624a19d752b8b7a784ee0cf25366d7a31412d8ce80ab9a24` |
| *final* full `pr` set: `CI_CLAIM_WAIT=3600 CI_WAIT=60m ci/run --set pr` | sim runs 13505–13548 (34), lint-sv lint run 13549, host runs 13550–13552 (kat-regen 13552) | 8bb5d95 | `set 'pr': 38 job(s) passed`: the 32 jobs on `main` and the six new ones below | per job in `ci/out/<job>/result.json` |
| *final* `golden-kat-sha3-256` | sim 13540 | 8bb5d95 | `checks=153 errors=0` | `46ea2b4865cc0990cd959a5fba619dcdfc6204f6ffd664a1cc5073f48b0dea87` |
| *final* `golden-kat-sha3-512` | sim 13541 | 8bb5d95 | `checks=88 errors=0` | `be149863ac5f7d2e212ae5d0437b2b6cf5d4b25a94731bc31e1bd08bdfd6069a` |
| *final* `golden-kat-shake128` | sim 13542 | 8bb5d95 | `checks=507 errors=0` | `86d76e686c33c1af1d95442ed7fba92db946c931bae9489b528d5251c79fb54b` |
| *final* `golden-kat-shake256` | sim 13543 | 8bb5d95 | `checks=253 errors=0` | `6255c3cf39a7d0fe5586a1ff7e4ee5673a05c7b4d4e04a9199283a88cb8f66f9` |
| *final* `golden-kat-f1600` | sim 13544 | 8bb5d95 | `checks=44 errors=0` | `8ab89ca78513f289458e2c10b2acf52f7890c1e7cc07f47245f326e375922332` |
| *final* `golden-kat-trace` | sim 13545 | 8bb5d95 | `checks=616 errors=0` | `3b72650eb6307d878655ef822bbfde92f72c81bdd97dcb6b202f4691e9edc6b4` |
| *final* `neg-golden-kat-sha3-corrupt` | sim 13553 | 8bb5d95 | red as expected: `CHECK FAILED … record 26 tcId=211 …: first differing output word 0 of 4 (got 'h6677ce93df9dabbc, expected 'h6677ce93df9dabbd)` | `2587a475126c4bafccb02228a2702299ebf389d9f78b3d29731f05303f560397` |
| *final* `neg-golden-kat-sha3-novectors` | sim 13554 | 8bb5d95 | red as expected: `vector file not loaded: cannot open /src/verif/kat/vectors/missing.hex` | `de345585cadbb57b9c6c81d758d784210370503da43e59ff5d6ee4f524e95e12` |

**The #898 workaround.** RyuSim evaluates the left-hand index of a compound assignment twice (Seiraiyu/RyuSimAlt#898). IEEE 1800-2017 11.4.1 says it is evaluated once. So in `ct_bad[$urandom_range(…)] ^= 1'b1` the bit read and the bit written were two different random draws, and half the "tampered" ciphertexts were not tampered. David approved a workaround on that one bench line (`verif/kat/tb/ss_golden_fips202_tb.sv`, commit 8bb5d95): the index is drawn into a local `flip` first, and a comment cites #898 and 11.4.1. No RTL and no other line changed. Stage ss 2W reverts it once RyuSim 2.4.2 is pinned.

**Keccak work per ML-KEM-768 operation**, measured by the final `golden-kat-trace`: sim 13545 at 8bb5d95 (the `pr` set; its 32 `TRACE` lines, 8 random jobs of each operation). The design estimated about 44–45 permutations:

| Operation | Keccak calls | Permutations | Input words | Output words |
|---|---|---|---|---|
| keyGen | 17 | 43 | 228 | 675 |
| Encaps | 18 | 44 | 236 | 691 |
| Decaps | 18 | 44 | 228 | 691 |
| Decaps, tampered | 18 | 44 | 228 | 691 |

In this run all 8 jobs of each operation gave the same counts. Since ss 3.A (15db340), the golden SampleNTT squeezes SHAKE128 in whole 168-byte blocks (21 words). So its output words change only when rejection sampling needs one more block, which costs one more permutation, and that is rare. The earlier red run, sim 12802 at 6449fce, used the pre-ss-3.A golden model, which squeezed only the bytes it used. It gave 43–44 / 44–45 permutations and 639–654 / 655–670 output words, with the same call and input-word counts. Neither run is affected by #898: the bug only changed which ciphertext bit was flipped.

**PR checks and required checks.** PR #27 at 275fa04: all 38 `pr`-set checks green. The six new ones are subaya-connector jobs [14706](https://subaya-dev.com/fpga-llm/projects/360/jobs/14706) (`golden-kat-sha3-256`), [14707](https://subaya-dev.com/fpga-llm/projects/360/jobs/14707) (`-sha3-512`), [14708](https://subaya-dev.com/fpga-llm/projects/360/jobs/14708) (`-shake128`), [14709](https://subaya-dev.com/fpga-llm/projects/360/jobs/14709) (`-shake256`), [14710](https://subaya-dev.com/fpga-llm/projects/360/jobs/14710) (`-f1600`) and [14712](https://subaya-dev.com/fpga-llm/projects/360/jobs/14712) (`-trace`). The PR merged as c8e3cec. On the coxswain's go, from `main` c8e3cec:

- `ci/protect --check` exited 1. The drift was exactly the six new `golden-kat-*` FIPS 202 jobs, all additions.
- `ci/protect` printed "updated ruleset 30237390".
- `ci/protect --check` printed "ruleset 30237390 matches the pr set" and exited 0.

PR #27 was squash-merged, so the branch's own commits (8bb5d95, 275fa04 and the `→` commits above) are kept reachable by the tag `evidence/ss-2a-final` (275fa04, the merged head).

The ruleset now requires 38 checks. Its bypass actors are unchanged, before and after: subaya-connector only (`actor_id` 3943508, Integration, `always`).

## 2.B results (env 2, design 1537, plan 1636)

PF_PCIE and its clocking cores are regenerated at build time from committed generator Tcl (`fpga/pcie/components/`) by the `pcie-regen` App (lane `libero`, set `manual`). `lint-sv` now covers the FPGA RTL. The full record of the core facts and the clock/pin investigation is [`fpga/pcie/CORES.md`](../fpga/pcie/CORES.md).

| Check | Result |
|---|---|
| `lint-sv` widened, red (Task 1) | **lint 12856 at c7d0ba1**, against the untouched bring-up RTL: svlint 0.9.3-cd4e620, 79 violations in 6 files, including "Begin module name with UpperCamelCase" on `bringup_top`. Log sha256 44e73784483add52cd8b287619f17540a8372f5cd3d864e075eb469f75318e39 (Subaya records no commit for lint runs; c7d0ba1 is from the work item note written when it ran). Then lint 12861 at 5695ae0, after Task 2's fixes: 1 violation left (`bringup_top`, renamed in Task 10). Log 77937783a131066ce0c92308ba77964face997c0ca1f66c257328bb706b9bbb0 |
| `lint-sv` green (Tasks 2/7/10) | lint 12945 at 4b6d065: svlint 0.9.3-cd4e620, 0 violations in 8 files (log e878e4cf2863a62eb023ecfa9f1f124485bb125e0563362c992b0b5b905df609). Later 13313 and 14033 (16 files), both 0 violations |
| Bring-up sims after the coding-standard fixes (Task 2) | at 4b6d065, RyuSim 2.4.0-8545bd4. `bringup-banner` sim 12963, checks=1690 errors=0 (13b5dccbb7dcab8182d41d681779de0fcf4c524d52edfae5322bd8d75ac4f6a0). `bringup-echo` sim 12968, checks=492 (b955eb6a2bba95e28a70efc4cf83587bd3f40beff4d083794e7ba1ba9c6aeb41). `bringup-echo-during-banner` sim 12972, checks=436 (5d4bc5bac819d507e04338f5312e82bf6fb8dc7f724dc39bbd8aaa161b4de93f). The check counts are unchanged from 2.A's review sims, so there is no behaviour change |
| `bringup` rebuilt (Task 3) | build 818 at 2f1c827 (top `SsBringupTop`): timing met, worst slack 16.569 ns at 20 ns, `.job` b18a2c303b3420dba563bef38a0f290612b0339723aac1f4c2c966c35bda72f6. Pins as build 796. 796 stays 2.C's first PROGRAM image |
| `pcie-resp-*`, red | sim 12868 at dbc4097 against the stub (exit 1; log 492500a748cc86cc180a936f5cd64e5dc8a5ff0b82a075c9c98cd8d52fb38dfe). Sim 12872: the plan's byte-strobe expectation was wrong, and the testbench was corrected to `64'h0123_4567_89CC_DDEF` |
| `pcie-resp-*`, green | at 4b6d065, RyuSim 2.4.0-8545bd4. `pcie-resp-regs` sim 12973, checks=36 errors=0 (c3c5c08782301af2121ae0c280a97c80dc219945dc7f46edf968dcc0e6c2f487). `pcie-resp-bursts` sim 13006, checks=150 errors=0 (9bc3409ef118e803394f1cdabd43f833da2971c0b994bd3751eca69ad6ad372a) |
| `core-probe` (Tasks 4/5/8, then Task 11) | Builds 797-801: the export and the core definitions. Builds 802-806: bisecting why PF_PCIE x4 doesn't generate on PCIE_0 (it does on PCIE_1). Build 807 at cfc9235: every component Tcl value took. Builds 809-815: CCC and install facts. Build 840: H7's pad. Build 841: the south-west PLL reference sources. Build 849: R19/R20. Every finding is in CORES.md |
| `pcie-regen`, red on the way | 808 PDCPF-13 (H7 can't reach the placed PLL). 817 PDCPF-302 (I/O PDC refuses `set_location`, so subaya-platform #1105 added `*.fp.pdc`). 828 PDCPF-16 (site 15,13). 830 licence checkout (#1119). 837 PDCPF-13 again (site 0,5 accepted). 843 PRPF_009 (REFCLK unplaced). 847 PDCPF-141 (REFCLK P is R19, not R20) |
| `pcie-regen` green, before the false path | **build 850** at 5bc8556: timing met, worst slack 6.426 ns (clk_axi_100m, multi-corner), max-violations empty, SDC clean. `.job` 4485aba513587cbc8c488ad43d6b8eea4f780c94dd900389bfba545b07093ebe. All 6 clocks constrained. Coverage: setup and hold 296/296; recovery and removal 111 constrained and 2 unconstrained, both at `PCIE_1:MPERST_N` (async PERST#) |
| `pcie-regen` green, final | **build 853** at 012f7a1, with the false path to `PCIE_1/MPERST_N` (PF_PCIE's own generated SDC declares it). Timing met, worst slack 6.426 ns, max-violations empty, SDC clean. Coverage: setup 296/296, recovery 113/113, hold 296/296, removal 113/113, **0 unconstrained**. Placement identical to 850 (pin report diff empty). `.job` 5fd7cf7e31c4aac77ced3ba6fee219fb2bcbfe8baef68d776bb6e92e0dd483ca, log f68a07c562d58ad338dae56720431608c8edeeef39766122d340aa092ff5bb2d. Subaya's build record has a null commit (#1133); `ci/run` recorded 012f7a1 |
| Placement (850 and the final build) | PF_PCIE controller PCIE_1. XCVR_0 lanes 0-3: RX0-3 P/N M22/M21, T22/T21, W20/W19, AA20/AA19; TX0-3 P22/P21, V22/V21, Y22/Y21, AB22/AB21. REFCLK P/N R19/R20. PERST# T3 (Bank4). 50 MHz on H7 (Bank5, 3.30 V). All Fixed (`SsPcieTop_pinrpt_name.rpt`) |
| Libero lane tests | `sh ci/lib/libero_test.sh` 16 of 16 on this branch. The fix for a build that finishes inside the cap is housekeeping PR #32 |
| Programming | none. env 2.C programs only the bring-up image; enumeration is ss 4 |

## Subaya and RyuSim issues

| Issue | Effect on us |
|---|---|
| subaya-platform #1105 | the generated Libero flow imported every `constraints/*.pdc` as I/O, which refuses `set_location` (PDCPF-302, build 817). Fixed: `*.fp.pdc` is imported with `-fp_pdc` (accepted on builds 828/837) |
| subaya-platform #1119 | a transient Synplify licence-checkout failure on `cox-fpga-1` (build 830, also ss 2's 829); cleared by David |
| subaya-platform #1127 | a Libero CI check stays `queued` after its build finishes, so `suya ci run` never returns (builds 837, 840, 843). `ci/run` recovers the result with `--follow`; PR #32 makes it find the build itself |
| subaya-platform #1133 | Libero builds submitted through `suya ci run --ref` carry a null commit (builds 837 to 853); `ci/run` records the commit |
| subaya-platform #1083 | the Libero vault on `cox-fpga-1` was empty (core-probe builds 776-778); fixed as box state, vault at `/usr/local/microchip/common/vault` |
| subaya-platform #1091 | Apps don't sync from `.subaya/project.toml`: `core-probe` and `bringup` were registered with `suya app add` (+ `app set --top`), and each call rewrote `main`'s copy (comments, `[apps.build]` dropped; a `Default` app added). Closed 2026-12-23 by Subaya platform 2.B (suya v0.40.0) |
| subaya-platform #1097 | the generated Libero flow can't take a build-time value (commit or build id) into the design, so `BUILD_ID` stays at the `DEADBEEF` sentinel until Subaya "build 10" |
| subaya-platform #908 | `--wait` gives up at 15 min; Libero builds exit 3 and are finished with `ci/run --follow <id>` |
| subaya-platform #922 | negative jobs live in `ci/jobs.negative.toml` |
| subaya-platform #1043 | UVM jobs can't be PR checks yet (1.B) |
| subaya-platform #1028 | ci/run checks the reported RyuSim version against the pin |
| subaya-platform #1028 (lock walk-up) | `suya sim run` reads `.suya/toolchain.lock` by walking up from the cwd, so a run submitted from outside the checkout takes the project mirror's pin (Subaya's repro: sim 12803 from inside was pinned, sim 12804 from outside got the default). `ci/run` submits every sim and Libero run from the checkout root, as the host and lint lanes already did |
| subaya-platform #1021 | every sim writes an FST trace |
| subaya-platform #1080 | `runner-home1` has 7 sim slots. With about 30 runs pending, a run can wait past `ci/run`'s 15 min job timeout and be cancelled unplaced (sims 11653, 11705). Subaya's agreed workaround until the extra slots are live: `CI_WAIT=60m` raises only `ci/run`'s client wait (a waiting run isn't charged sim time, and Subaya's own capacity wait is 3 h). Job timeouts in `ci/jobs.toml` are unchanged. Runs go serially, one job at a time |
| subaya-platform #1080 (claim wait) | `ci/run`'s claim check gave a sim job 300 s to be placed, and the limit was hard-coded per job, so a run waiting in a full `runner-home1` queue was cancelled at 5 min (sim 12748). Subaya's agreed workaround until its sim 13 fair queue lands: `CI_CLAIM_WAIT=<dur>` raises the sim claim limit (default 300 s, unchanged); use it with `CI_WAIT`, which still caps the whole wait. Host and lint jobs keep using their job timeout as the claim limit |
| subaya-platform #1084 | an unplaced run reads `running` with no `started_at` (filed from sim 11586) |
| subaya-platform #1045 | an unplaceable run reads `running` and re-stamps `started_at`; `ci/run`'s claim check can't fire, so the job waits for its own timeout |
| RyuSimAlt #888 | a failed assertion with no action block exits 0 (explicit `$error` exits 1; IEEE 1800-2017 16.14.1); the PR check calls it green, only `ci/run`'s log backstop catches it |
| subaya-platform #983 | no ninja in the RyuSim image; every compile warns and falls back to cmake's default driver |
| subaya-platform #930, #879 | fixed 2026-12-22 by #1087: svlint runs on the hosted pool; `lint-sv` is a PR check since env 5 |
| dalance/svlint #293, #322 | `module_identifier_matches_filename` fails on whitespace after the module name; the rule is off in `.svlint.toml` and review checks file names (design 1622, Q2324) |
| dalance/svlint [#324](https://github.com/dalance/svlint/issues/324) | `package_identifier_matches_filename` (0.9.3 through master) fires on `import pkg::*;` in any file not named after `pkg`, because it checks every PackageIdentifier, not only the package declaration's. Only the import fires; scoped names (`pkg::name`) don't (generic reproducer: lint runs 13659, 13663). Found as lint run 12849 at fb0a92f. The rule is off in `.svlint.toml` and review checks package file names (ss 3.A, approved by the coxswain on Q2324's footing: message 01MAFJQZXYVFX8ZS1TCSPENFMR answering 01MAFJQNEJ0ZS02ZZ6Y79N1R0C) |
| subaya-platform #1093 | lint runs stamp RyuSim as their toolchain (lint runs 11907, 11937, 11982); `ci/run` reads `tool`/`tool_version` instead |
| subaya-platform #1094 | `ran_digest` is `null` on lint runs, so a cited lint run doesn't pin the image digest |
| subaya-platform #1095 | the waiting `suya lint` prints no run id; `ci/run` submits with `--no-wait` and waits with `suya sim report --wait` |
| subaya-platform #1096 | `--oneline` lint output gives svlint's hint, not the rule name |
| subaya-platform #1091 | Until Subaya platform 2.B, Subaya's manifest write-back pushed `.subaya/project.toml` to `main` as `subaya-connector`, so the `main` ruleset let that app bypass (plan 3.B, Decision 5). Since 2.B (suya v0.40.0, #1091 closed 2026-12-23), `suya app add\|set\|rm` and `suya device …` open or extend one PR from the branch `subaya/project-toml`. That PR goes through the required checks like any other. So `ci/protect` gives ruleset 30237390 no bypass actors: Subaya enables SlotShield but doesn't write to our `main` (David's lanes rule) |
| subaya-platform #1092 | a host-lane PR check's summary says "sim run <id>"; the ids are shared, so `suya sim report <id>` works (cosmetic) |
| RyuSimAlt #898 | a compound assignment (`v[f()] ^= …`, `+=`) evaluates its left-hand index twice (IEEE 1800-2017 11.4.1: once); filed from ss 2.A (repro sim 12806). `golden-kat-trace`'s random ciphertext bit flip lands half the time on no change, so its tampered-K check was red (sim 12802). David approved a one-line bench workaround (a local index, commit 8bb5d95; green as sim 13504 and 13545). **Revert in ss 2W** once RyuSim 2.4.2 is pinned |
| RyuSimAlt #849 | unpacked DPI array/struct arguments are refused (v3); the golden model uses packed bit vectors (Annex H.7.6), the design choice (design 1595, Q2286) |
