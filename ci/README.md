# ci: the seam to Subaya

Every SlotShield simulation runs on Subaya. `ci/run` is the only local entry
point. The design is Coxswain doc 1536 (env 1). The shape follows
Seiraiyu/fpga-llm's `ci/README.md`.

## Running jobs

    ci/run --list            # jobs, lanes, which file, sets
    ci/run <job>             # one job; results in ci/out/<job>/ (result.json, log.txt, wave.fst)
    ci/run --set pr          # every job in a set (what the PR checks run)
    CI_SEED=7 ci/run <job>   # replay with a given seed

`ci/run` uploads from **HEAD** and refuses uncommitted changes to tracked
files: commit first. It resolves Subaya project 360 from `ci/subaya.project`;
`.subaya/config.toml` is machine-local. Exit status: 0 pass, 1 a job failed,
2 refused before anything ran.

## Files

| File | Read by | Holds |
|------|---------|-------|
| `ci/jobs.toml` | ci/run and Subaya's PR checks | the job catalogue; format notes at its top |
| `ci/jobs.negative.toml` | ci/run only | negative jobs (`expect`, `expect_log`), until subaya-platform #922 |
| `ci/jobs.extra.toml` | ci/run only | extra keys Subaya rejects: `uvm_dpi`, until #1043 |
| `verif/third_party/uvm-core/` | the UVM jobs | uvm-core 2020.3.1, unmodified; provenance in `VENDOR.md` |
| `.suya/toolchain.lock` | Subaya, ci/run | RyuSim pinned exactly; ci/run fails a run that reports another version |
| `ci/lib/toml.sh` | ci/run | the TOML-subset reader (`sh ci/lib/toml_test.sh` tests it) |

## Subaya commands this seam uses

| Command | Used for |
|---|---|
| `suya sim run --tool ryusim --cluster runner-home1 --source <dir> --tb <tb> --top <top> --no-cache --arg … --json` | submit a RyuSim run; `--no-cache` so every cited run really ran |
| `suya sim report <id> --json` | poll to a terminal state |
| `suya sim fetch <id> --kind log\|wave --out <file>` | `log.txt`, `wave.fst` |
| `suya sim cancel <id>` | job timeout, interrupt, or a cluster that never claims the run |
| `suya tools set ryusim <version> --mode exact` | change the RyuSim pin (writes `.suya/toolchain.lock`) |

## Lanes

| Lane | Where | Notes |
|---|---|---|
| `sim` | RyuSim 2.4.0-8545bd4 on `runner-home1` | only the job's listed files are uploaded; the shim compiles every `.sv`/`.v` under `/src` with `--top-only`; include dirs become `/src/...` paths; runs are killed at about 13 min; every run writes an FST trace (#1021) |
| `libero`, `libero-cmd` | Libero SoC 2026.1 on `cox-fpga-1` | not in `ci/run` (env 2 owns them): run with `suya ci run --job <name> --ref <pushed branch>`; `ci/run <job>` refuses with exit 2 |

To add a lane: one `run_<lane>()` function and one arm in `run_job()`'s
`case "$lane"` in `ci/run`; read its keys with `job_get`. `ci/lib/toml.sh`
needs no change.

## Adding a sim job

Add a `[job."<name>"]` table to `ci/jobs.toml`: `lane = "sim"`, `sets`,
`timeout`, `top`, `tb`, `sources` (every file or directory the compile
needs, include directories too), `include`, `plusargs`. One job per `+test=`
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

## UVM testbenches (env 1.B)

- Extend `ss_uvm_pkg::ss_base_test` (`verif/uvm_common/`). It turns every
  `UVM_FATAL` into `TB_RESULT` + `$fatal` (a report catcher), sets the phase
  timeout (`SS_PHASE_TIMEOUT`, default time units), and hands checks and the
  `UVM_ERROR` count to `ss_tb_pkg` in `report_phase`.
- The bench top calls `ss_tb_pkg::tb_start`, then
  `uvm_root::get().set_finish_on_completion(0); run_test(); ss_tb_pkg::tb_done();`.
- Count every check: `ss_check(ok, what)` in a test, a scoreboard's own counter
  returned from `extra_checks()`. A run with zero checks fails.
- Declare no time units anywhere: uvm-core has none, so every delay and the
  timeout share the default unit.
- Drive and sample at negedges; a stream interface records the posedge
  handshake (`fire`, `fire_data`), as `verif/smoke/uvm/ss_stream_if.sv` does.
- A UVM job lists `verif/third_party/uvm-core/src`, `verif/common`,
  `verif/uvm_common` and its own files in `sources` and `include`, and gets
  `uvm_dpi = "verif/third_party/uvm-core/src/dpi"` (in `ci/jobs.extra.toml`, or
  inline for a negative job). It stays in `pending` (or `manual`) until
  subaya-platform #1043 lets Subaya's PR check pass `--uvm-dpi`.
- Pick the test with `+UVM_TESTNAME=`: one job per test.

## How ci/run judges a sim run

All must hold: Subaya status `succeeded` with a passed testcase and none
failed; the reported RyuSim version matches the pin; no `ERROR: Assertion '`
in the log; no non-zero `UVM_ERROR`/`UVM_FATAL` summary count; a `TB_RESULT`
line ending `errors=0`. A run killed by a signal is reported as "simulator
killed", not as a test failure.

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

## 1.B results (so far: blocked)

| Check | Result |
|---|---|
| uvm-core vendored | 2020.3.1, commit 78c06547, 181 files; tarball sha256 `f55bdbc0…62b8`, tree sha256 `bb6645be…49b6`; `diff -r` identical to upstream |
| `ss_tb_pkg::tb_add` regression | `plain-smoke` sim 7790 (`checks=310 errors=0`); `neg-sim-fail-check` red as expected |
| `uvm-smoke` without `--uvm-dpi` | sim 7792: red, but in RyuSim codegen, not on DPI (RyuSimAlt #889) |
| `uvm-smoke` with `--uvm-dpi` | sim 7793: `--uvm-dpi` accepted (`uvm-dpi: building the UVM DPI library … with RyuSim's uvm_hdl backend`); the compile then fails in codegen in 2 s: **blocked on RyuSimAlt #889** |
| #889 reduction | hello `uvm_test` variants on Subaya: module-scope sequencer/component (sims 7796–7798) and package-scope components (7812, 7813, 7833) get past codegen; a package class extending `uvm_report_catcher` (7834, 7839, 7840) or holding a `uvm_tlm_analysis_fifo` (7835, 7837) fails; the same FIFO at module scope passes (7838) |
| UVM compile time | hello-world uvm-core test: 775–778 s total, under 0.1 s of simulation (sims 7796–7798, 8-way parallel clang); at `runner-home1`'s ~13 min kill limit: **subaya-platform #1046** |
| UVM negatives, seeds, memory, `uvm-backdoor-probe` | not run: blocked behind #889 and #1046 |
| UVM PR check | waits on subaya-platform #1043 |

## Subaya and RyuSim issues

| Issue | Effect on us |
|---|---|
| subaya-platform #922 | negative jobs live in `ci/jobs.negative.toml` |
| subaya-platform #1043 | UVM jobs can't be PR checks yet: ci/run passes `--uvm-dpi` from `ci/jobs.extra.toml`; `uvm-smoke` stays `pending` |
| subaya-platform #1028 | ci/run checks the reported RyuSim version against the pin |
| subaya-platform #1021 | every sim writes an FST trace |
| subaya-platform #1045 | an unplaceable run reads `running` and re-stamps `started_at`; `ci/run`'s claim check can't fire, so the job waits for its own timeout |
| RyuSimAlt #888 | a failed assertion with no action block exits 0 (explicit `$error` exits 1; IEEE 1800-2017 16.14.1); the PR check calls it green, only `ci/run`'s log backstop catches it |
| subaya-platform #983 | no ninja in the RyuSim image; every compile warns and falls back to cmake's default driver |
| RyuSimAlt #889 | UVM classes in a package that extend `uvm_report_catcher` or hold a `uvm_tlm_analysis_fifo` fail codegen (`create_component` has no bound target); blocks `uvm-smoke` and every UVM job |
| subaya-platform #1046 | a minimal UVM test compiles for ~13 min (shim forces `--obj-cache off` on one-shot pods), at the runner's kill limit |
| RyuSimAlt #549 | every UVM case recompiles `uvm_pkg`; on Subaya that's #1046's 775 s |
| RyuSimAlt #785 | clang warnings from uvm-core's DPI sources are shown in every UVM log (`-Wvla-cxx-extension`, `-Wunused-parameter`) |
