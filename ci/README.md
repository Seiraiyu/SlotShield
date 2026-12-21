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
| `ci/jobs.extra.toml` | ci/run only | extra keys Subaya rejects (1.B: `uvm_dpi`, until #1043) |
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
is bundled onto the tag's GitHub Release. Retention: <Task 11's finding>.

## 1.A results

| Check | Result |
|---|---|
| `plain-smoke` | <Task 8> |
| Negative jobs | <Task 9> |
| Refusals | <Tasks 5, 6, 10> |
| PR check green / red | <Tasks 14, 15> |
| `ci/run --set pr` | <Task 16> |

## Subaya and RyuSim issues

| Issue | Effect on us |
|---|---|
| subaya-platform #922 | negative jobs live in `ci/jobs.negative.toml` |
| subaya-platform #1043 | UVM jobs can't be PR checks yet (1.B) |
| subaya-platform #1028 | ci/run checks the reported RyuSim version against the pin |
| subaya-platform #1021 | every sim writes an FST trace |
| <filed in 1.A> | |
