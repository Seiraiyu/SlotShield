# ci: the seam to Subaya

Every SlotShield simulation runs on Subaya. `ci/run` is the only local entry
point. The design is Coxswain doc 1536 (env 1). The shape follows
Seiraiyu/fpga-llm's `ci/README.md`.

## Running jobs

    ci/run --list            # jobs, lanes, which file, sets
    ci/run <job>             # one job; results in ci/out/<job>/ (result.json, log.txt, wave.fst)
    ci/run --set pr          # every job in a set (what the PR checks run; see "Sets")
    CI_SEED=7 ci/run <job>   # replay with a given seed
    ci/run --follow <build>  # a Libero build that outlived ci/run's wait
    CI_WAIT=60m ci/run <job> # wait longer for a saturated runner-home1 (subaya-platform #1080); client side only
    CI_CLAIM_WAIT=3600 CI_WAIT=60m ci/run <job> # also let a sim job wait up to 1 h to be placed, not 300 s (#1080, until sim 13)

`ci/run` uploads from **HEAD** and refuses uncommitted changes to tracked
files: commit first. It resolves Subaya project 360 from `ci/subaya.project`;
`.subaya/config.toml` is machine-local. Exit status: 0 pass, 1 a job failed,
2 refused before anything ran, 3 a Libero build is still running (follow it),
4 the run ended but its log couldn't be downloaded (see "When a log doesn't download").

## Files

| File | Read by | Holds |
|------|---------|-------|
| `ci/jobs.toml` | ci/run and Subaya's PR checks | the job catalogue; format notes at its top |
| `ci/jobs.negative.toml` | ci/run only | negative jobs (`expect`, `expect_log`), until subaya-platform #922 |
| `ci/jobs.extra.toml` | ci/run only | extra keys Subaya rejects (none today; `uvm_dpi` moved into `ci/jobs.toml` when #1043 shipped) |
| `verif/third_party/uvm-core/` | the UVM jobs | uvm-core 2020.3.1, unmodified; provenance in `VENDOR.md` |
| `.suya/toolchain.lock` | Subaya, ci/run | RyuSim pinned exactly; ci/run fails a run that reports another version |
| `ci/lib/toml.sh` | ci/run | the TOML-subset reader (`sh ci/lib/toml_test.sh` tests it) |
| `ci/lib/libero_test.sh` | you | tests ci/run's Libero lanes against a stub suya (`sh ci/lib/libero_test.sh`) |
| `ci/lib/sim_test.sh` | you | tests ci/run's sim-lane `trace` key and what it does with suya's submit exit codes and with a log that doesn't download, against a stub suya (`sh ci/lib/sim_test.sh`) |
| `ci/host/reuse.sh`, `reuse.in`, `reuse.lock` | the `reuse-lint` job | `reuse` 6.3.0, hash-locked; `sh ci/host/reuse.sh --lock` on the host lane regenerates the lock |
| `ci/host/secrets.sh`, `gitleaks-fetch.sh`, `gitleaks.toml` | the `secret-scan` job | gitleaks 8.30.1 pinned by sha256 in `gitleaks-fetch.sh` (shared with `public-audit`); default rules plus Subaya token, FlexLM, licence-server and canary rules; each allowlist entry says why |
| `ci/host/kat-regen.sh` | the `kat-regen` job | fetches every ACVP-Server file pinned in `verif/kat/tools/acvp2hex.py` (ML-KEM and, since ss 2.A, FIPS 202), re-runs the converter and compares its output with `verif/kat/vectors/*.hex` byte for byte (SlotShield #10); needs public HTTPS to raw.githubusercontent.com |
| `ci/host/bench-build.sh` | the `bench-build` job (ss 4.B) | `sw/bench`'s generated header against `rtl/dma/ssDmaPkg.sv`, a `-Wall -Wextra -Werror` build with the image's `cc` (Debian gcc 12.2.0), `ssdma-test`, `ssdma-loop --fake` in `all` and `red` modes, and `sw/bench/root/ss-pcie-helper_test.sh`. No hardware |
| `ci/host/mlkem-prog.sh` | the `mlkem-prog` job and, with `--corrupt`, `neg-mlkem-prog` (ss 5.A) | `rtl/mlkem/tools/mlkem_prog.py --check` (the program's static checks and, since plan 7.B, the proof of its wait masks; the four generated files fresh), then the C interpreter over every NIST ML-KEM-768 case (and the golden model against NIST), 1,000 random chains, the framing errors, the cycle model and the cycle gate. No simulator, no hardware |
| `ci/host/mlkem-ct-greps.sh` | the `mlkem-ct-greps` job (ss 5.B) | `docs/coding-standard.md`'s four constant-time greps over `rtl/mlkem/`: the first three must print nothing, the fourth only the engine's declassification points D1 and D2. No simulator |
| `ci/host/sw-build.sh` | the `sw-build` job (ss 6.A) | `sw/lib`'s `-Wall -Wextra -Werror` build, `ss-ring-test` (the driver's ring core on the card fake), `ss-lib-test` (every NIST ML-KEM-768 case, 300 chains and a batch through libslotshield on the fake engine), `ss-ct-test stats` (the timing test's statistics, design 1827) and `slotshield-tool --fake` in every mode, plus one red. No kernel, no hardware |
| `ci/host/ct-harness.sh` | the `ct-harness` job (ss CT.A) | the timing harness's whole comparisons on the fake card: clean ones pass and the controls find their delays; leaks, noise, wrong keys and wrong answers are each named for what they are. No kernel, no hardware |
| `ci/host/drv-build.sh` | the `drv-build` job (ss 6.A) | fetches the kernel pinned in `sw/driver/KERNEL` (sha256-checked), `x86_64_defconfig` + `modules_prepare`, builds `slotshield.ko` with `W=1` and `-Werror` (any compiler warning fails, and any modpost line but "undefined!": ss 6.B), then the debug build (`SS_DEBUG=y`, plan 6.C) the same way, then `checkpatch.pl --strict` over `sw/driver`. Installs missing build tools only when the lane runs as root. No hardware; modpost's symbol check is plan 6.C's, on bc2 |
| `ci/host/prov.sh`, `prov-deps.sh`, `cmake.lock` | the `prov-kat` and `prov-secrets` jobs (ss 8.A) | builds OpenSSL 3.5.10 and, for `prov-kat`, liboqs 0.17.0, both checked by sha256; then `sw/provider` with `-Werror` and `ss-prov-test` on the fake card |
| `ci/host/prov-mutants.sh` | the `prov-mutants` job (manual; ss 8.A) | breaks ten rules of the provider's design one at a time; `ss-prov-test` must catch each |
| `ci/host/tls-lib.sh`, `tls-smoke.sh`, `tls-stack.sh`, `tls-interop.sh`, `tls-negative.sh`, `tls-kit.sh`, `tls-apps.sh` | the `tls-*` jobs (ss 8.B, 8.C, 8.D) | unmodified nginx 1.30.9 serves X25519MLKEM768 through the provider on the card fake, and `sw/provider/tools/tls-gate.sh` compares the client's, the provider's and the card's counts. `tls-lib.sh` builds it for the others. `tls-kit.sh` rehearses every step of the bench script, `sw/provider/tools/kit-tls.sh`, on the card fake (`tls-kit.sh apps`: those for HAProxy and OpenVPN). `tls-apps.sh` runs unmodified HAProxy 3.4.11 and OpenVPN 2.7.10 the same way, and what goes wrong with them |
| `ci/host/public-audit.sh`, `public_audit.py`, `gitleaks-audit.toml`, `audit.gitleaksignore`, `audit-accept.txt` | the `public-audit` job (manual; env 4, design 1711) | scans the tree, a mirror of every GitHub ref (`refs/pull/*` included), issue/PR/review/check-run text and every cited Subaya log, plus a path pass over history. Needs org secrets `SS_AUDIT_GH` and `SS_AUDIT_SUYA` (read-only, minted for the audit, revoked after env 4.C); every exit first checks that `/out` holds neither value. Returns `audit-report.json` as its artifact (`ci/out/public-audit/artifacts/`). Findings are closed in `docs/public/audit.md`. **No full run yet on the suya 0.48.0 pin**: the org secrets were revoked on 2026-12-26 (`docs/public/audit.md`), so only the pin's checksum and each `suya` call were checked (PR #76). ss 10 runs it when they are next minted |
| `ci/host/public_audit_test.py` | the `public-audit-test` job (manual) | unit tests for `public_audit.py`: id parsing, path rules, verdict; proven by host run 23448 (pass, 10 tests) and its red run 23447 |
| `ci/host/disclosure-check.sh` | the `disclosure-check` job (manual) | `THIRD_PARTY.md` names every vendored tree, Microchip core, downloaded tool and pinned image |
| `ci/protect` | run by hand | generates the `main` ruleset from the `pr` set, and the `tags` ruleset (`v*`, `evidence/*`: no deletion, no update), both with no bypass actors; `--check` reports drift |
| `ci/public-check` | run by hand (needs repo admin) | the live repo against `docs/public/settings.toml`: settings, write access, rulesets (`ci/protect --check`), fork PRs with a `subaya-connector` suite; `--public` after the flip (env 4, design 1711) |
| `ci/host/public_check_test.py` | the `public-check-test` job (manual) | unit tests for `ci/public-check`, every GitHub answer from a fixture |
| `ci/host/public-checks.sh`, `public_checks.py` | the `public-checks` job (manual; env 4.C) | reads with **no token** what anyone sees of our CI: every check run on `main`'s last 20 commits and the 20 newest PRs' heads (42 requests, under GitHub's 60 an hour for anonymous reads). Fails if a `subaya-connector` check shows log text (`TB_RESULT`, `UVM_ERROR`, `[libero]`, …) or gitleaks finds anything blocking (audit rules, redacted). While the repo was private the read was refused (HTTP 404), which failed it. Writes `public-checks.json` and `gitleaks-public-checks.json` as its artifact. If it fails on a marker in harmless verdict text, take the text to the coxswain; don't loosen the markers |
| `ci/host/public_checks_test.py` | the `public-checks-test` job (manual) | unit tests for `public_checks.py`'s verdict, no network |
| `ci/flow` | you, and `ci/run` | the Libero flow Subaya generated for a `libero`-lane App, taken from its build log into `fpga/<app>/flow/build.tcl`; `ci/run` fails a build whose committed flow drifts (`sh ci/lib/flow_test.sh` tests it) |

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
| `sim` | RyuSim 2.4.3-88c1df4 on `runner-home1` | only the job's listed files are uploaded; the shim compiles every `.sv`/`.v` under `/src` with `--top-only`; include dirs become `/src/...` paths; RyuSim runs on `runner-home1` are capped at 8 h (since 2026-12-15; ss-4's `dma-plain-rollover` sim 19262 ran 1,811 s). A job's `ci/jobs.toml` `timeout` applies only to runs Subaya CI submits (PR and nightly checks), not to `ci/run` submissions; every run writes an FST trace (#1021) unless the job sets `trace = false` (see "Adding a sim job") |
| `host` | Subaya's hosted host lane (`subaya/host`: Python 3.11, uv, curl; public HTTPS; at most 2 h) | tracked files are uploaded as on disk, with no `.git`; a `ci/jobs.toml` job runs through `suya host run --job`, exactly as its PR check does; a `ci/jobs.negative.toml` job is sent with flags; a job with `artifact_glob` has its artifacts unpacked into `ci/out/<job>/artifacts/`. Passes only on status `succeeded`, exit 0 and `REPO_CHECK name=<job> result=pass`. Runs queue 1–4 min before starting, so the claim check waits the whole timeout |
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
scenario. A job whose run takes more than about 10 minutes sets
`trace = false` (a bare boolean, never quoted): a traced run's memory grows
with its length (RyuSim #916). Subaya's checks then run it without an FST, and `ci/run`
passes `--no-trace`. `CI_TRACE=on ci/run <job>` traces it once, to debug a
red. `ci/run` refuses `trace` quoted, on a non-sim job, or with
`trace_depth`, because Subaya refuses the whole file for them. A negative job goes in `ci/jobs.negative.toml` with
`expect = "fail"` and `expect_log`. Never write CI YAML.

## Sets

Lean CI (David, 2026-12-23; CLAUDE.md, "Toolchain and CI"): until stage ss VR,
the `pr` set is lint, the host checks, the seam self-tests (`plain-smoke`,
`uvm-smoke`) and one fast smoke sim per block, and every other sim job is in `nightly`. Subaya runs `pr` on PRs and on pushes to
`main`, and its nightly schedule runs `nightly`. A new job goes to `nightly`
unless it is its block's smoke. KAT-green is still the gate: a PR that changes
RTL cites green `ci/run` runs of the `nightly` jobs it relies on.

| Set | What runs it | Jobs |
|-----|--------------|------|
| `pr` | every PR and push to `main` (required by the `main` ruleset, not strict) | `lint-sv`, `reuse-lint`, `secret-scan`, `kat-regen`, `bench-build` (ss 4's bench tool: header, `-Werror` build, unit tests, `--fake` runs, helper test; and ss 5's: `ssmlkem-kat`, its tests and bench script on fakes, and the check that `fpga/mlkem-image`'s shell copies equal `fpga/pcie`'s; 27 s on the lane), `sw-build` (ss 6's library: build, ring and library tests, tool modes on the fake; 13 s on the lane), `tls-smoke` (ss 8's smoke: one NIST case per operation through OpenSSL, then 50 handshakes with nginx through the gate; about 4 min, 5 on a busy lane, nearly all of it building OpenSSL and nginx), `drv-build` (ss 6's kernel module: `W=1 -Werror` against linux-7.0 and `checkpatch.pl --strict`; about 60 s), `plain-smoke` (the seam's self-test, 31 s), `uvm-smoke` (the UVM seam's self-test, about 30 s warm) and the block smokes below |
| `nightly` | Subaya's nightly schedule; `ci/run --set nightly` or `ci/run <job>` by hand | every other sim job (160 on 2026-12-31, two of them the cluster's negatives, which only `ci/run` runs): the golden KATs, the UVM KAT env on its stand-in DUT (`kat-uvm-*`, ss 1.B), the Keccak UVM KAT env (`keccak-uvm-*`, ss 2.C) and the poly, Keccak, DMA, bring-up and pcie-diag unit tests, and the eight-engine cluster's (`cluster-*`, `neg-cluster-*`, ss 7.D); and the host jobs `uart-check-test` (env 2.C's bench transcript checker) `mlkem-prog` (ss 5.A's program check; 13 s on the host lane), and `prov-kat` and `prov-secrets` (ss 8.A's OpenSSL provider on the fake card; about 5 min each, most of it building OpenSSL), and `tls-stack`, `tls-interop` and `tls-negative` (ss 8.B; 5 to 10 min each) |
| `manual` | `ci/run <job>` / `suya ci run` on demand | the Libero jobs (P&R stays off public CI), `public-audit`, `public-audit-test`, `public-check-test`, `bringup-flow`, `disclosure-check`, `prov-mutants` (ss 8.A), and `ci/jobs.negative.toml` |
| `pending` | by name only | jobs waiting on a fix: none today |

Each block's smoke is its fastest job, by the median run time of its last
four green `pr` checks on `main` (two for Keccak), 2026-12-23:

| Block | Smoke | Median | Alternatives (median) |
|-------|-------|--------|-----------------------|
| bring-up | `bringup-echo` | 51 s | `bringup-banner` 51 s, `bringup-echo-during-banner` 51 s (a tie, broken by the lowest minimum: `bringup-echo` 49 s, level with `-during-banner`; the simpler test wins) |
| Keccak | `keccak-perm` | 46 s | `keccak-sha3-256` 76 s, the rest 83–149 s |
| poly | `poly-rom` | 33 s | `poly-bank2` 37 s, the rest 43–315 s (`poly-intt-1` 315 s) |
| golden model | `golden-kat-dkcheck` | 34 s | the other ML-KEM KATs 35–36 s, golden-poly 37–39 s, FIPS 202 KATs 41–42 s |
| ML-KEM engine (ss 5.B) | `mlkem-smoke` (UVM) | 52 s warm (sim 29521 at 7a1661f) | the coxswain's bar for a UVM smoke is a warm run of about 5 min or less end to end. Untraced for speed and memory. `mlkem-top`, the engine without UVM, stays `nightly` with its waveform |
| DMA (ss 4.A) | `dma-smoke` (UVM) | 43 s warm | chosen by the coxswain's bar for a UVM smoke, a warm run of about 5 min or less end to end: sim 23627 at 1c27f25 took 43 s wall (27 s on the runner, 5.7 s simulating, object cache 88 hits / 0 misses). A cold compile of a new source set takes about 13 min (sim 23549 at 9777db4, 805 s). The plain `dma-plain-smoke` stays `nightly`: the UVM env is the stage's gate |
| cluster (ss 7.D) | `cluster-mix`, eight engines, plain bench | 104 s and 106 s on the runner, warm (sims 36342 and 36368) | slower than the other smokes because eight engines are simulated, but well under the coxswain's 5 min. `cluster-errors` tests refusals only. The UVM bench with two engines, `mlkem-sys-smoke`, stays `nightly` |

The PCIe responder block (`pcie-resp-*`) was retired in plan 4.B with `SsPcieAxiResp`: `SsDmaRegs` replaced it, `dma-regs` and `dma-plain-regs` carry its checks (the mapping is in "ss 4.B results"), and `dma-smoke` exercises BAR0 in `pr`.

## Testbench rules (design 1536, "Result contract")

- Use `verif/common`: `ss_tb_pkg::tb_start(tb, test)`, `` `SS_CHECK``/`` `SS_CHECK_EQ``
  from `ss_tb_defs.svh`, one `ss_tb_watchdog`, and end with `ss_tb_pkg::tb_done()`.
- A run passes only with one `TB_RESULT tb=… test=… seed=… checks=N errors=0` line,
  N > 0, and exit 0. Every failure ends in `$fatal`, so the exit status says it too.
  Subaya's PR check (`judgeSim`) passes a run only when it succeeded, has a passed
  testcase and no failed-assertion line, and prints `TB_RESULT` ending `errors=0`.
  It doesn't read the UVM report summary ([subaya-platform #1172](https://github.com/Seiraiyu/subaya-platform/issues/1172) asks it to),
  so the `TB_RESULT` line must count every error: a bench that prints `errors=0`
  despite errors is a false pass.
- Concurrent assertions need `else $error(...)`. RyuSim may exit 0 on a failed
  assertion without one; `ci/run` fails it from the log, the PR check would not.
- Drive and sample at negedges.

## UVM testbenches (env 1.B)

- Extend `ss_uvm_pkg::ss_base_test` (`verif/uvm_common/`). It sets the phase
  timeout (`SS_PHASE_TIMEOUT`, default time units) and hands checks and the
  `UVM_ERROR` + `UVM_FATAL` counts to `ss_tb_pkg` in `report_phase`.
- The bench top calls `ss_tb_pkg::tb_start`, sets its `uvm_config_db` entries,
  then ends with `ss_uvm_pkg::ss_run();`. Never call `run_test()` yourself.
  `ss_run` installs the fatal catcher (every `UVM_FATAL` becomes `TB_RESULT` +
  `$fatal`) *before* `run_test()`, so a fatal raised before any test exists
  (an unknown `+UVM_TESTNAME`, `INVTST`) still fails the run; stock uvm-core
  would `$finish` with exit 0 and no `TB_RESULT`. After `run_test()` it folds
  any `UVM_ERROR`/`UVM_FATAL` reported after `report_phase` (a `final_phase`
  error) into `errors=`, then calls `ss_tb_pkg::tb_done()`. Red proofs:
  `neg-uvm-bogus-test` and `neg-uvm-late-error` (manual set).
- Never end a run inside UVM. Don't use `+UVM_MAX_QUIT_COUNT`/`set_max_quit_count`,
  a `UVM_EXIT` action (`+uvm_set_action`), `die()` or `$finish` in a test.
  `uvm_root::die()` ends in `$finish`, so `ss_run` never gets back from
  `run_test()`: the run exits 0 with no `TB_RESULT` line. Both judges fail it,
  because they need `TB_RESULT ... errors=0`, but the log won't say why.
- Count every check: `ss_check(ok, what)` in a test, a scoreboard's own counter
  returned from `extra_checks()`. A run with zero checks fails.
- Declare no time units anywhere: uvm-core has none, so every delay and the
  timeout share the default unit.
- Drive and sample at negedges; a stream interface records the posedge
  handshake (`fire`, `fire_data`), as `verif/uvm_common/ss_stream_if.sv` does (it also registers `stall`, a byte offered but not taken, since ss 1.B).
- A UVM job lists `verif/third_party/uvm-core/src`, `verif/common`,
  `verif/uvm_common` and its own files in `sources` and `include`, and gets
  `uvm_dpi = "verif/third_party/uvm-core/src/dpi"`. Subaya's PR checks pass it
  as `--uvm-dpi` (subaya-platform #1043, suya v0.36.0), and so does `ci/run`.
  Under lean CI only `uvm-smoke` is in `pr`; a new UVM job goes to `nightly`.
- The first UVM compile on a cold object cache takes about 11 min (sim 22939);
  after that `uvm_pkg` comes from Subaya's per-project cache and a run takes
  about 30 s end to end (sim 22962). Changing uvm-core's files recompiles it.
- Pick the test with `+UVM_TESTNAME=`: one job per test.
- **Use `$rose`, `$fell`, `$stable`, `$changed`, `$past` and `$sampled` only inside a concurrent
  assertion, after `|=>`.** Don't use them in an `always` block or a task, and not in an assertion that
  is checked at the first clock tick. RyuSim 2.4.3 and 2.4.4 get the other uses wrong **without an
  error**, so a check built on them can pass and mean nothing:
  - in procedural code, on a value wider than one bit, they give the wrong answer (RyuSimAlt #1081);
  - in procedural code, `$sampled` and the others return a value written in the same time step (#1082);
  - at the first tick they compare with X, not with the variable's default value (#1080).

  In procedural code, keep the last value in a variable of your own and compare with that.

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
- **The committed flow matches.** For a `libero` job whose App has `flow/build.tcl`
  at the built commit, `ci/run` re-extracts the flow from the build log (`ci/flow
  check`) and fails the build if they differ. Fix it with `ci/flow write <job>`
  and commit. `bringup-flow` (lane `libero-cmd`) runs the committed bring-up flow
  with no generator, the README's "Without Subaya" path.
  Known limit: `bringup` and `bringup-flow` share one Subaya App, `bringup`.
  Only builds started by `ci/run` are checked: a build started any other way
  (a bare `suya ci run`, `suya build`, the Subaya UI) isn't drift-checked, so run
  `ci/flow check <job> --build <id>` on it before citing it.

Results in `ci/out/<job>/`: `result.json` (`run_id` is the build id; `detail`
has the timing, worst slack, clock and the `.job`'s sha256), `report.json`,
`log.txt`, `reports.tar.gz`, and `bitstream.job` (`libero`) or `artifact`
(`libero-cmd`). Subaya labels the bitstream `firmware.elf` (subaya-platform
#898): it is the `.job`.

**Cite only builds whose commit Subaya records** (`suya build report <id> --json`,
`.item.recipe.commit`), above all in the final submission (ss 10). Before
subaya-platform #1133, CI builds recorded none: no build up to 853 has one, and
every cited build from 858 on does. For 11 passing builds cited below, the only record of the
commit is therefore ours: 789, 790, 793, 796, 807, 818, 823, 827, 838, 850 and
853. The same goes for the builds the `core-probe` row cites one by one (797,
801, 809, 815, 840, 841 and 849). The other 13 cited passing builds record the commit we cite (checked in
PR #76's review, 2026-12-28).

## When Subaya or RyuSim gets in the way

The work blocks. Search the open issues (subaya-platform for Subaya, RyuSimAlt
for RyuSim), file what is new with the exact command, run id and output (and the
IEEE 1800-2017 clause, for RyuSim), link it from the PR, tell the coxswain, and
switch to other work. Never route around it.

### When a submit gets no answer

`ci/run` makes an idempotency key for every submit (suya 0.48.0 on;
subaya-platform #1157). Subaya answers a repeated key with the run it already
made, so asking again with the same key can't start a second one. `suya`'s exit
code says what became of the submit:

| `suya` ends with | sim, host, lint | `libero`, `libero-cmd` |
|---|---|---|
| 16: sent, no answer | asked again with the same key | the same |
| 7: the server's own error, or 6: never sent | refused, exit 1, no retry | asked again with the same key |
| killed by a signal (above 128); on the Libero lanes that includes our own stop at the wait cap | unknown, no retry | unknown, unless our build shows in Subaya's list |
| another error | refused, exit 1 | unknown, unless our build shows in Subaya's list |

The Libero lanes differ because `suya ci run` submits **and** then polls: an
error there can come after Subaya took the submit. Only a finished suite is a
definite answer. Without one, `ci/run` takes a build from Subaya's list as its own
only if it is newer than the submit **and** Subaya records our commit for it
(`recipe.commit`).

`ci/run` submits at most 3 times. If the outcome is still unknown, it exits 1,
`result.json` has `status: "unknown"`, and it prints `suya`'s reason and the
command that asks again: `SUBAYA_IDEMPOTENCY_KEY=<key> ci/run <job>`, with
`CI_SEED` and `CI_TRACE` if they were set. Run it at the same commit, on the
same branch and within 24 hours. If it refuses because a Libero build is in
flight, check the App it names: if it's this job's, the build was made, so
follow it with `ci/run --follow <id>`; if not, ask again when that one has ended.

`ci/run --follow <id>` passes only a build it can tie to a commit: the one Subaya
records for it (`recipe.commit`), which must match the commit `ci/run` submitted
when its own record names one. A build with no recorded commit, another commit,
or a commit this checkout doesn't have ends in "commit unverified" or "isn't in
this checkout" and exits 1, whatever its timing says. The submitted commit is in
`ci/out/.builds/<id>.json`, which is written once: no refusal, verdict or rerun of
the job changes it, so asking again gives the same answer. If that file is damaged,
`--follow` refuses (exit 2). If there is none (another worktree, or `ci/run` was
killed before it wrote one), only Subaya's commit is checked, and the output line and
`result.json`'s detail say so: "at <commit>, from Subaya alone: no submit record
here". If Subaya can't be read,
`--follow` says the outcome is unknown and exits 1; ask again.

**Never re-run it without the key**: that can start a second run, and a second
Libero build on the one seat. The same goes for a `suya` command you typed
yourself, such as `suya hw run`: if it exits 16, add `--idempotency-key <key>`.

### When a log doesn't download

We cite a run by its log's sha256, so `ci/run` never passes over a missing log
in silence (`neg-poly-uvm-flip`, sim 30122, once ended that way). It asks for the
log up to 4 times, 5 seconds apart. If there is still none, it prints one `NO LOG`
line with the run id, the reason and the `suya` command that fetches the log by hand, and
`result.json` has the reason in `log_error` and a null `log_sha256`.

An empty log counts as missing, and so does one that is **cut off**: Subaya's run
report holds the end of the log, and its last line must be in the file. What did arrive
stays as `log.partial`, without a hash. If a report holds no log text, `ci/run` can't
tell and takes the file as whole.

| What is known without the log | `verdict` | Exit |
|---|---|---|
| The report says the run failed or timed out | `fail` stands | 1, and the last line says `FAIL, NO LOG` |
| A Libero build passes on its report, and has no committed flow to compare | `pass` stands | 4 |
| The report looks good, but the check needs the log: `TB_RESULT`, assertions and the UVM summary, `REPO_CHECK`, svlint's output, a committed Libero flow | `unknown` | 4 |
| A job with `expect = "fail"` failed | `fail` stands | 4, whether or not the report shows the expected text |

Why it isn't simply a pass or a fail: Subaya's report doesn't cover our own checks (a
UVM test can report errors and still succeed there), so calling it a pass would claim more
than we know, and calling it a fail would blame the design for a lost download. Exit 4 stops
a script, or a person reading only the last line, from taking the run as evidence. `--set`
counts these jobs and exits 4 if nothing failed. Fetch the log by hand before citing the
run; if the verdict was `unknown`, run the job again.

## Sim logs: where the evidence lives

Subaya run ids are the record: every cited run is linked from its PR with the
commit, the RyuSim version and the log's sha256, all from `ci/out/<job>/result.json`.
Nothing is committed to git. For the frozen submission (ss 10), every cited log
is bundled onto the tag's GitHub Release. Retention: Subaya keeps sim logs, waves and sources for **180 days**, and run rows (id, status, version) forever (`infra/terraform/sim-artifacts` `current_version_retention_days = 180`; `services/platform-api/src/jobs/log-retention.ts`). A run from 2026-12 lasts past judging (2027-05-15). The policy is in Subaya's code, not its user docs.

**Evidence tags never move.** Each commit a PR cites is kept reachable by an
`evidence/<stage>-<what>` tag. The `tags` ruleset (`ci/protect`) refuses moving
or deleting any `evidence/*` or `v*` tag, so when the cited head moves, the new
head gets a new suffixed tag (`-2`, `-3`, …) and the old one stays as the record
of the earlier citation (CONTRIBUTING.md, "Evidence tags").

## 1.A results

| Check | Result |
|---|---|
| `plain-smoke` | sim 7516 at f840a83: `TB_RESULT tb=ss_smoke_tb test=count seed=1 checks=310 errors=0`, RyuSim 2.4.0-8545bd4, 30 s on the runner (about 64 s end to end) |
| Negative jobs | `neg-sim-fail-check` sim 7517 (`CHECK FAILED`); `neg-sim-hang` sim 7770 (`WATCHDOG`); `neg-sim-no-checks` sim 7777 (`made no checks`; its first attempt, sim 7574, sat unplaceable on a full `runner-home1` reading `running` (subaya-platform #1045) and was cancelled at the 15 min job timeout); `neg-sim-bad-assert` sim 7775: Subaya **succeeded**, `ci/run` failed it from the log (RyuSimAlt #888) |
| Refusals | exit 2, nothing submitted: unknown lane (`ci/run libero-smoke`), missing path (`plain-smoke` before its files, d0eea6f), dirty tree (545073c), bad credential (`SUBAYA_API_KEY=invalid-token`). Wrong pin (local branch, lock 2.3.0-0f8c40b): sim 7781 ran 2.4.0-8545bd4 and `ci/run` failed it with `ryusim version mismatch`, exit 1 |
| PR check green / red | PR #6: `plain-smoke` green (sim 7783, [job 8700](https://subaya-dev.com/fpga-llm/projects/360/jobs/8700)); draft PR #7 (`+test=fail_check`): red (sim 7784, [job 8701](https://subaya-dev.com/fpga-llm/projects/360/jobs/8701), `CHECK FAILED`), closed unmerged. The check summary names the sim run and links its log |
| `ci/run --set pr` | exit 0 at 73d0cf2: sim 7785, `checks=310 errors=0` |

## 1.B results

RyuSim 2.4.1-44e4a2d (`ran_digest` `sha256:99969d0a…db288`, the lock's), suya 0.43.0.
PR #46 was squash-merged as a81925f, so the commits named below (29d643d to 9c72805)
aren't on `main`: tag `evidence/env-1b` (9c72805) keeps them reachable.
Rows above the line are from before the rebase onto 2.4.1 (tag
`evidence/env-1b-pre-rebase`), kept as the record of what blocked 1.B.

| Check | Result |
|---|---|
| uvm-core vendored | 2020.3.1, commit 78c06547, 181 files; tarball sha256 `f55bdbc0…62b8`, tree sha256 `bb6645be…49b6`; `diff -r` identical to upstream |
| `ss_tb_pkg::tb_add` regression | `plain-smoke` sim 7790 (`checks=310 errors=0`); `neg-sim-fail-check` red as expected |
| `uvm-smoke` on 2.4.0 | sim 7792 (no `--uvm-dpi`) and 7793 (`--uvm-dpi` accepted): both failed in RyuSim codegen (RyuSimAlt #889) |
| #889 reduction (2.4.0) | hello `uvm_test` variants (sims 7796–7840) pointed at package-scope classes. RyuSim's fix found the real cause: re-entrancy in the ir2 converter's memo caches, which depends on file order, not on packages. So the package conclusion we drew was wrong |
| UVM compile time on 2.4.0 | 775–778 s for a hello-world test (sims 7796–7798), at `runner-home1`'s ~13 min kill limit (subaya-platform #1046) |
| *2.4.1 and Subaya's object cache* | |
| `uvm-smoke`, cold | sim 22939 at 29d643d: `TB_RESULT tb=ss_smoke_uvm_tb test=ss_smoke_test seed=1 checks=64 errors=0`, `UVM_ERROR 0`, `UVM_FATAL 0`. 656 s total (9 s queued), simulation 90 ms; object cache 0 hits / 71 misses; peak 2.7 GiB. Log sha256 `ec573220342690d4d510453d9a0508cc640b1633e11ca4f9963629be4ab0ec43` |
| `uvm-smoke`, warm | sim 22962 at c4c46de: same result, `SEQ_SIG 'h7849e793`. 18 s on the runner, 28 s submit to finish; object cache 71 hits / 0 misses; peak 204 MiB. Log sha256 `04717a083fd4c9eea5c9e3aae38931e844802ff9f7b53e13a27b2c7cbf055b75` |
| UVM negatives | at b962523, each red with its expected text, about 16 s each: `neg-uvm-error` sim 22965 (64 × `SB_MISMATCH`, `UVM_ERROR : 64`, `checks=64 errors=64`, `64 of 64 checks failed`; log sha256 `dae04703a1474a2aa05dd9b3e47d5d8b0e1a1d27196a5937500a85fc6a45d4c9`); `neg-uvm-fatal` sim 22966 (the catcher: `FATAL … UVM_FATAL [SS_FATAL] deliberate UVM_FATAL`, `errors=1`; `1a7ec5f745dd467cdaa38d68e07162344954263b304d1e09fa59764cb4dfae02`); `neg-uvm-hang` sim 22968 (`UVM_FATAL [PH_TIMEOUT] Explicit timeout of 200000 hit` through the catcher, before the watchdog; `ff21c193c26d54353ddfef2c160711c5571dd86e9cdce4f1083bbcd3d7de4bda`); `neg-uvm-no-checks` sim 22969 (`checks=0`, `made no checks`; `0a4e98589ebfeea08ba1c57c91fda36b523fe12e7b635b1334226ef3afe8b7fb`) |
| Seeds | seed 1 twice (sims 22939, 22962): `SEQ_SIG 'h7849e793` both times; seed 2 (sim 22972 at b962523, log sha256 `0639b207db659592318cf62d07de5fe73549857ecfee511ef557f6229ca2b1aa`): `'h4f40be34`, green. Reproducible, and the seed reaches UVM's randomisation |
| Memory | Subaya reports `peak_memory_bytes`: 2.7 GiB for the cold compile, about 204 MiB for every warm run (sims 22962–22972) |
| `uvm-backdoor-probe` | sim 22970 at b962523: `checks=6 errors=0` (log sha256 `95df2254bc4e130e1d722154a537d1de32738ab302881a36455bc0e55bca33e4`). `uvm_hdl_check_path`, `uvm_hdl_read` and `uvm_hdl_deposit` work through RyuSim's VPI backend (RyuSimAlt#750 fixed); CLAUDE.md corrected from this run |
| RyuSimAlt #888 on 2.4.1 | `neg-sim-bad-assert` sim 22976 at 7fd476c: Subaya now says **failed** (`exited rc=1`, three `ERROR: Assertion 'a_bad_assert_probe' FAILED`), where 2.4.0 said succeeded (sim 7775). `ci/run`'s log backstop stays as a second line. Log sha256 `0ee7369f916e940e6cb7524c002afd9ad844f5abbed05a45cc0370ea5db482fa` |
| UVM PR check | `uvm-smoke` is in `pr` (subaya-platform #1043 shipped). Red: throwaway draft PR #45 ran it as `ss_smoke_err_test`; Subaya's `uvm-smoke` check failed (job 24215, sim 22981 at dcd046e, kept reachable by tag `evidence/env-1b-red-proof`; `SB_MISMATCH` in the check text; log sha256 `e9aa767ab7b800d8552b8a5187d33cf05652e3c023baa328d05914df2b740211`) while the other 10 passed; closed unmerged. Green: the 1.B PR's own `uvm-smoke` check |
| `ci/run --set pr` | at 02f8ec2: `set 'pr': 11 job(s) passed` (table below) |

**`ci/run --set pr` at 02f8ec2** (RyuSim 2.4.1-44e4a2d):

| Job | Run | Commit | Verdict | Log sha256 |
|---|---|---|---|---|
| `plain-smoke` | 22979 | 02f8ec2 | pass | `03c7e6bb70cdd587b426702da4392d75ce1c868c868713760295a1489cb62f53` |
| `uvm-smoke` | 22992 | 02f8ec2 | pass | `26949f7807ad8c63321c9e9c00b536b80055ff2e0d13c155aa3cc22d13842057` |
| `golden-kat-dkcheck` | 22993 | 02f8ec2 | pass | `a4a806cecc344b86ecf563d928ba3b2672cba24129f869db79049d911d39ab85` |
| `keccak-perm` | 22995 | 02f8ec2 | pass | `c3b2c02e230d0b0050f9ca9bf5884232eedefcedf0dce6f9b655182f63d92285` |
| `poly-rom` | 22996 | 02f8ec2 | pass | `bed8c758e21442eef173abd4b56b032780642c8478202e068db6f08c59d37657` |
| `bringup-echo` | 22998 | 02f8ec2 | pass | `895f43ff56e0aa802b290dadd041b30f2943d1fd57c5563f769c4c34ad9e6ad4` |
| `pcie-resp-bursts` | 23000 | 02f8ec2 | pass | `c44687a88b4acc9930ad4f2ba3b9e8b5a9a8205a723408e41ff15827a9c6fa64` |
| `lint-sv` | 23002 | 02f8ec2 | pass | `0066a1129143378d25831c0b07ca8550536035c8ed198387d136ecf3a65ce3d7` |
| `reuse-lint` | 23004 | 02f8ec2 | pass | `f877af7af57baaf727e5de2afaa5f12e85a16b4b61b02d31a9f60640d4eb1053` |
| `secret-scan` | 23008 | 02f8ec2 | pass | `8a07ff9e2533f9d1991d1de4a069565b651f5d886b6d2114a7c3a3c6ee956e18` |
| `kat-regen` | 23009 | 02f8ec2 | pass | `e8e624da0e79a6a4d2f634e8f3dfc4bdb803c616d3f27a33df188f0ec788c46d` |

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

### The UVM KAT environment (Tasks 6–18)

The UVM KAT environment (plan 1621, Tasks 6–18), proven on `SsKatStub`, a stand-in DUT that computes with the golden model. Every run is on RyuSim 2.4.1-44e4a2d (image `sha256:99969d0a…db288`). `verif/kat/README.md` describes the env.

**Commit map.** Task 9 ran before the rebase onto env 1.B (a81925f). Its commits map 23ccd38 → 6508c9f and 4269e6c → 4f01c90, and each pair differs only in what `main` added (env 1.B's uvm-core, `ss_uvm_pkg`, `ss_stream_if` and `uvm-smoke`). The tag `evidence/ss-1b-pre-rebase` (4269e6c) keeps them reachable, and Task 6 re-proved `golden-kat-keygen` on the rebased branch.

History, in plan order:

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| Task 9 red: `golden-kat-keygen` before its job listed `verif/kat/common` | sim 22931 | 23ccd38 | red as planned: `unknown package 'ss_kat_vec_pkg'` | — |
| Task 9: `golden-kat-keygen` on `ss_kat_vec_pkg` | sim 22944 | 4269e6c | pass, checks=53 errors=0 (as ss 1.A) | `622e40336f32cfa5ff2e96cd357dc7f83afe61195f0e330dc20a5b63f5298585` |
| Task 9: `golden-kat-encaps` | sim 22947 | 4269e6c | pass, 103/0 | `51a62e87d419035afb5b6850ba012aa99ebf7bf1a4122f0e1bf5894b351085c1` |
| Task 9: `golden-kat-decaps` | sim 22949 | 4269e6c | pass, 70/0 | `09c574851846619c03968d6b920e297c964c7617225df8c05e61ceaf1b4216f0` |
| Task 9: `golden-kat-ekcheck` | sim 22950 | 4269e6c | pass, 23/0 | `dec517b1e27086d4835652de52e81e7e5309362eee38497c03b3b9801768bdad` |
| Task 9: `golden-kat-dkcheck` | sim 22951 | 4269e6c | pass, 23/0 | `77dbc6aed9e8102bda1649758022b71352d145148b565f492f6ada9ff3a45e6c` |
| Task 9: `neg-golden-kat-corrupt` | sim 22952 | 4269e6c | red as expected: `tcId=26` field `k`, 103/1 | `b532aa2ffa2d24f3511d27d9757b41a5b383f9f541fd8affcf9bd254752032ac` |
| Task 9: `neg-golden-kat-novectors` | sim 22953 | 4269e6c | red as expected | `f36f8571398e49e2fc10f3b72014a7c56033af46c859f644c81fff2bbb3f3dc7` |
| Task 6 baseline after the rebase onto env 1.B: `uvm-smoke` | sim 23074 | 4f01c90 | pass, 64/0 | `bc76bdb85dcd25fa6867f6a4cdf2da74acf4dd7353dc53af0e961358ffc756dd` |
| Task 6 baseline: `golden-kat-keygen` | sim 23086 | 4f01c90 | pass, 53/0 | `288bb48abb4e1c5468ed733d3df566c559b52a2df3bd5c04e5ba751908ad0e9f` |
| Task 7: `uvm-smoke` after `ss_stream_if` moved to `verif/uvm_common/` and gained `stall` | sim 23092 | 27bf524 | pass, 64/0 | `56f79d8a94d200c2bb2c1ff2dd4c737f6a5253c93fa82e14a22cf5a9da1cbe1c` |
| Task 15: `kat-uvm-stub-nist`, list plusargs split by commas (our bug: `ci/lib/toml.sh` splits arrays on every comma) | sim 23106 | 1d8da96 | compile failed: `sources: File does not exist: 50`; fixed with `:` separators in 6b1e8f1 | — |
| Task 15 red: `kat-uvm-stub-nist` on the zero-answer placeholder stub | sim 23107 | 6b1e8f1 | red as planned: checks=898 errors=444, every one a DUT-vs-expected mismatch, 0 golden-vs-NIST mismatches | `72e64b2d34a936c5e5ee72d737cf8436233eeeb8584fe8664057233464f53237` |
| Task 16: `kat-uvm-lat-unit` | sim 23120 | 460f1dc | pass, 4/0 | `e208f9dfeda69bee51f5741c17fd29c2e620bdeeafb6f4c6be7308d57626edd8` |
| Task 16: `kat-uvm-stub-nist` | sim 23121 | 460f1dc | pass, 898/0; keygen 3687, encaps 1243, decaps 175, ekcheck 24, dkcheck 34 cycles, each one latency | `12569041476897afa96586da904dde536c1f5c4bc5d97de2572d2a5dc250fa7c` |
| Task 16: `kat-uvm-stub-rand` | sim 23123 | 460f1dc | pass, 655/0; `SEQ_SIG jobs=200 seed=1 sig='hbb94b629`; decaps = tampered decaps = 175 cycles | `06bd49bdef49780621230905ccf548a4c8205bd961c978dce4e2251ca1ac5987` |
| Task 17: `neg-kat-uvm-flip` | sim 23146 | 9531c60 | red as expected: 2 `KAT_MISMATCH` on `tcId=29` `ek` byte 0 (vs golden model and vs NIST), 176/2 | `50f643eefadf904b41575f956317df62aa44a6c9dabfca45f51ac2952b1b2bd9` |
| Task 17: `neg-kat-uvm-leak` | sim 23147 | 9531c60 | red as expected: keygen 3687 vs 3688 cycles, no `KAT_MISMATCH`, 176/1 | `bfc0bb9a213644fe713d47e2f5ebcc202c1ab4a569fbb250b3d0667ba7e1b230` |
| Task 17: `neg-kat-uvm-nocheck` | sim 23148 | 9531c60 | red as expected: `made no checks` | `a3938df29233e1a2103153b1f3141e5134eda14fb9b9b738367651427f68d96d` |
| Task 17: `neg-kat-uvm-proto` | sim 23149 | 9531c60 | red as expected: `SsKatStub.sv:154` `response withdrawn or changed while stalled`, 18/1 | `8d5f3656e29a17a328232be060618355fa6d73f448c01a013611c715fcac26b6` |
| Task 17: `neg-kat-uvm-lat-unit` | sim 23151 | 9531c60 | red as expected: NTT 100 vs 101 cycles, 4/1 | `2644c3a09b050f3c95d84d4480f429481321d4fd1a930d265be1105a2443f79d` |
| Task 18 determinism: `kat-uvm-stub-rand` again | sim 23153 | 9531c60 | pass, 655/0, `sig='hbb94b629` (same as sim 23123) | `66537dcdf516da3bdc3553f504f06ea4fda34b5cc1b23b4c2041ca2648d67df6` |

Determinism: `kat-uvm-stub-rand` `+seed=1`, sims 23123 and 23153: identical `SEQ_SIG` (`'hbb94b629`), identical latencies and simulated end time (7,565,660).

**Final runs at 045cfdd** (the branch's last code commit; later commits change only this file). They ran one at a time, with `CI_CLAIM_WAIT=3600 CI_WAIT=60m`:

| Job | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| *final* `plain-smoke` | sim 23156 | 045cfdd | pass, 310/0 | `5a0bfb3dbdd898f6fde207f801a5bc5a5417fafabaaa8de86ab73f5448698ea6` |
| *final* `uvm-smoke` | sim 23157 | 045cfdd | pass, 64/0 | `3fc44f0840e14797ddd0d586226f7dd1feb1e4cfde0b527fba8ef59c7fb39f91` |
| *final* `golden-kat-dkcheck` | sim 23158 | 045cfdd | pass, 23/0 | `c8b4174bcf230361eac34bac8c2f3002fc6213de987806e2217c4c8079bbabf4` |
| *final* `keccak-perm` | sim 23159 | 045cfdd | pass, 810/0 | `d2228e17f7df6f52c42e1690e4bcc1fb52b95afed4f5161b35c788638c1632fe` |
| *final* `poly-rom` | sim 23160 | 045cfdd | pass, 511/0 | `3c3452a8a7351097b6cd0b2d91f4b358e91ada0908d8151782bece2e5b7ce937` |
| *final* `bringup-echo` | sim 23162 | 045cfdd | pass, 492/0 | `abdfa6c51cb5decc80b73dd801c2a09473344053f987ddfaefd3286ea6c8e595` |
| *final* `pcie-resp-bursts` | sim 23164 | 045cfdd | pass, 150/0 | `f88f3ca92bdbd3fe76b7f6bc4d4eddbc4ab13081aa4c2d7c4421ab17d06bbf12` |
| *final* `lint-sv` | lint 23165 | 045cfdd | pass | `86e7e3b29ed9ad1244d2d94490271750e264e9c8b79cf4fab9be6851b5d22148` |
| *final* `reuse-lint` | host 23181 | 045cfdd | pass | `6b2ee2939094d29da8ae1f0f5f2eb682f7676ab9035d04c7c6444b7508202ee9` |
| *final* `secret-scan` | host 23183 | 045cfdd | pass | `76debf48baca206ec50881b4242f6f9150682b32e2344c3d3eac151252307655` |
| *final* `kat-regen` | host 23184 | 045cfdd | pass | `bcbb8266e2bfbba33153579872f7fe4cd68a4ac8cf853aa0a53b3413d3bf0130` |
| *final* `kat-uvm-stub-nist` | sim 23197 | 045cfdd | pass, 898/0; keygen 3687, encaps 1243, decaps 175, ekcheck 24, dkcheck 34 cycles | `b658472762c6dcc710eb3f928350b56d294c17e3b2ced83492315d17e56f14e5` |
| *final* `kat-uvm-stub-rand` | sim 23198 | 045cfdd | pass, 655/0, `sig='hbb94b629`; decaps = tampered decaps = 175 cycles | `04e9520ff05fa4334b53c952342a4a1c0da9f2b0b87f0e705d35c15d6d48274c` |
| *final* `kat-uvm-lat-unit` | sim 23201 | 045cfdd | pass, 4/0 | `4a54fd2884637d8a67ab6548ff2c06af83f67504b2af127838e497e4351a77c7` |
| *final* `golden-kat-keygen` | sim 23202 | 045cfdd | pass, 53/0 | `c2c1b890e958c6a3500839a9c501110a4bd0e45eb6d6b59c73a85c10d388264c` |
| *final* `golden-kat-encaps` | sim 23203 | 045cfdd | pass, 103/0 | `678592f219f7f5cce589cbdd80eb6525798aec33cf1335e82d828e7152b62f8b` |
| *final* `golden-kat-decaps` | sim 23204 | 045cfdd | pass, 70/0 | `2ab4f82ba366d0988de0d4c8cb637f19a72c67e74aa2d3a39c011c8f7563d59c` |
| *final* `golden-kat-ekcheck` | sim 23207 | 045cfdd | pass, 23/0 | `6b4e910d976f68a36dd6b44a9dadcfcd5242ec53cc5c0ef2a8c77d2b9b28cf5a` |
| *final* `neg-golden-kat-corrupt` | sim 23209 | 045cfdd | red as expected (`CHECK FAILED`), 103/1 | `f03458ca8e93265898a4b687d6a87d705fc27a102c45394faeaf2a44515baced` |
| *final* `neg-golden-kat-novectors` | sim 23210 | 045cfdd | red as expected (`vector file not loaded`) | `da0a834a038212ac34f48855c8fb7fe4f71a977b120542194157cab817102bcb` |
| *final* `neg-kat-uvm-flip` | sim 23211 | 045cfdd | red as expected, 176/2 | `3f1404b77b0bbe5ed5d2f3a806dd1f9c20787185bcbd9268ad25a2f09118399d` |
| *final* `neg-kat-uvm-leak` | sim 23212 | 045cfdd | red as expected, 176/1 | `3fefa9b00a86324c1d909822a395795947260a5f0fb83f514ee6b13e52d5455e` |
| *final* `neg-kat-uvm-nocheck` | sim 23213 | 045cfdd | red as expected, checks=0 | `1388b3ad4ff4738ab2479856d200793f1ea0c921f865670d78910c643833bfea` |
| *final* `neg-kat-uvm-proto` | sim 23214 | 045cfdd | red as expected, 18/1 | `572dde09b5c3403fc639e220de986836ba6d2ca5a159a3ad5cadbea769fa16f7` |
| *final* `neg-kat-uvm-lat-unit` | sim 23216 | 045cfdd | red as expected, 4/1 | `6c8aa4d9b33795adf5146d2974a4dfddbab2da5c8362f49013b8e4e7ae979a22` |

`kat-uvm-stub-rand` printed the same `SEQ_SIG` (`'hbb94b629`) on all three of its runs (23123, 23153, 23198).

**Measurements** (Subaya's run and test durations; the clock is 10 time units per cycle):

| Job | Compile (cold / cached) | Wall time (run / sim) | Simulated cycles |
|-----|-------------------------|-----------------------|------------------|
| `kat-uvm-stub-nist` | about 683 s cold (sim 23107: 723 s run, 40 s sim, object cache 1 hit / 69 misses) / about 18 s cached (sim 23197: 70 hits) | 59 s / 41 s (sim 23197) | 529,050 (planned estimate 0.53M) |
| `kat-uvm-stub-rand` | shares `kat-uvm-stub-nist`'s objects: about 17 s cached | 76 s / 58 s (sim 23198); peak memory 0.74 GB | 756,566 (estimate 0.76M) |
| `kat-uvm-lat-unit` | about 20 s cached | 20 s / 0.06 s (sim 23201) | 1 |

The cold compile is almost all `uvm_pkg` (RyuSimAlt #549). Subaya's object cache (#1046) hides it after the first run of the commit's sources. Both fit the 30 min job budget with a wide margin.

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

**The #898 workaround.** RyuSim evaluates the left-hand index of a compound assignment twice (Seiraiyu/RyuSimAlt#898). IEEE 1800-2017 11.4.1 says it is evaluated once. So in `ct_bad[$urandom_range(…)] ^= 1'b1` the bit read and the bit written were two different random draws, and half the "tampered" ciphertexts were not tampered. David approved a workaround on that one bench line (`verif/kat/tb/ss_golden_fips202_tb.sv`, commit 8bb5d95): the index is drawn into a local `flip` first, and a comment cites #898 and 11.4.1. No RTL and no other line changed. Stage ss 2W reverts it once RyuSim 2.4.2 is pinned. **Reverted in ss 2W** on 2.4.2 ("ss 2W results").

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

## ss 2.B results (Keccak core, unit-verified)

Design 1630, plan ss 2.B (doc 1643). The core is `SsKeccakRound`, `SsKeccakF1600` and `SsKeccakCore` in `rtl/keccak/`. Its status is **unit-verified, not yet KAT-green (Q2339)**: plan 2.C adds the UVM KAT environment. Every sim is on RyuSim 2.4.0-8545bd4, lint on svlint 0.9.3-cd4e620, and Libero builds on Libero 2026.1.0.17 (`cox-fpga-1`). Commits are the uploaded HEAD.

**Commit map.** The branch was rebased twice onto `main`. The tags `evidence/ss-2b-pre-rebase-1` (d28067b) and `evidence/ss-2b-pre-rebase-2` (ffd36cf) keep the earlier commits reachable. Each rebase only replayed this plan's commits on top of what `main` had added (the subaya-connector App entries in `.subaya/project.toml`, the `ci/run` checkout-root fix, the svlint upstream link), so the files a run used are unchanged across the map. Old → after rebase 1 → after rebase 2:

| Commit | Rebase 1 (onto 1362747) | Rebase 2 (onto 95db94d) | What it is |
|---|---|---|---|
| 745b088 | bcc3bbc | 43f7d1e | Task 1: `keccak_consts.py` |
| 898ead1 | 4c0e314 | ea82f7a | Task 2: `ssKeccakPkg`, status line |
| feff235 | 7d9f2a9 | 2a86c06 | Task 2: RHO table left-aligned (lint run 13850) |
| 9acb04f | 68a2c4a | f0a3145 | Task 3: `keccak-perm`, stub permutation |
| dd6b9ac | d01d850 | f99c5a4 | Task 4: `SsKeccakRound`, `SsKeccakF1600` |
| 6a730eb | 722dab0 | 1b46383 | Task 5: the `_sec` rule |
| 5f69855 | 5b9e988 | e7c6ac7 | Task 6: core bench, leaky wrapper, stub core |
| 151607f | 1402ece | dc0467e | Task 7: `SsKeccakCore` |
| 9053df4 | 3793800 | b7416c8 | Task 7: indent fix (lint run 13975) |
| 97dc764 | a887fc8 | e0c4375 | Task 8: the two negatives |
| d28067b | deef56f | ed1569d | Task 9: measurement top, SDC, job |
| — | 68dcc28 | 6beacb7 | Task 11: the 21-lane trim |
| — | ffd36cf | b8130e7 | Task 12: README rows |

**Runs.** Local probe commits (never pushed) are marked; each proves a check can fail. The rows marked *final* are the full `pr` set and both negatives at 5b1161e, which the PR reaches; the trimmed RTL there is byte-identical to ffd36cf's. The earlier rows stay as the record of how the stage got there.

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `lint-sv` | lint run 13850 | 898ead1 | **fail**: `style_indent` at `ssKeccakPkg.sv:70` (RHO rows padded to an odd column). Fixed by left-aligning the rows in the script and the package | — |
| `lint-sv` | lint run 13851 | feff235 | pass, 10 files | `a864f4d973e49500e3e7b737a02eca5203e9630cad480e468abe41093de64a9f` |
| `keccak-perm`, stub permutation | sim 13854 | 9acb04f | red as planned: `checks=810 errors=606`, `zero state: latency … got 'h64, expected 'h18` | `37605ebde85f129ff86bd3089859c8be7245fed3c2699af7529404d56db8f2e3` |
| `keccak-perm` | sim 13857 | dd6b9ac | pass, `checks=810 errors=0`: zero state, 200 random states, a clear; exactly 24 cycles each | `d4088255a1b130114e4124335a3c7dc9faaa3fcc7ad22f880433491ee3a6dda1` |
| `keccak-perm`, RC[5] bit 0 flipped (probe a32d030) | sim 13861 | a32d030 | fail as expected: `errors=202` | `736e7249cbc210f54a42becb56347a86edd9a3e6de5f5e1b4d4e0afdb274305b` |
| `lint-sv` | lint run 13863 | dd6b9ac | pass, 12 files | `6021516576b585f4ee965ceecb8e816c87bb73b4143b1faed0726618a6944d45` |
| `lint-sv`, `i_round` renamed `round` (probe ffad606) | lint run 13867 | ffad606 | fail as expected: `prefix_input` at `SsKeccakRound.sv:11` | `58b53d6ee9c1d601c5a53066d90e6fff6f07722e2ed6a29f6c9d87feb9bcfe15` |
| `keccak-sha3-256`, stub core | sim 13872 | 5f69855 | red as planned: `checks=5 errors=1`, `job 1 did not finish within 100000 cycles` | `a8279428d1d7bf13e0b27b5ffd5c3dced48e339480616271f9aa835c18d83af9` |
| `keccak-sha3-256` | sim 13873 | 151607f | pass, `checks=459 errors=0` | `cd7be6a7a5696dd0182a94569dcb8b84ee23ea5f636cdcce212de688cfddf0a0` |
| `keccak-sha3-512` | sim 13951 | 151607f | pass, `checks=264 errors=0` | `ad63a430d97dee760d9eb1fbdac689e021c8c763a81486219138a1f4673592b6` |
| `keccak-shake128` | sim 13955 | 151607f | pass, `checks=1521 errors=0` | `a81179da070854a10b8c44ab6703385a9d121898b40890975f216dbef87e2fce` |
| `keccak-shake256` | sim 13961 | 151607f | pass, `checks=759 errors=0` | `1ee03c6665682f440b459ac75c41c62706e15e725d24626ea1f0e8953f541019` |
| `keccak-trace` | sim 13965 | 151607f | pass, `checks=1756 errors=0` | `7a093203aaef729164463319befa8c12b98c5f8a56433c17ebf63baa8df385e3` |
| `keccak-rand` | sim 13969 | 151607f | pass, `checks=733 errors=0`; `RAND jobs=400 checked=364 aborted_in_absorb=9 aborted_in_squeeze=7` | `ec2487938ed90e318ed1f43a0d69021096bf4a9e2298ec1e173ce3d3c166bc54` |
| `lint-sv` | lint run 13975 | 151607f | **fail**: 4 × `style_indent` at `SsKeccakCore.sv:110-113` (concatenation continued at 23 spaces) | `8d7d94239f7aa997fc4613581d764a1011eb7cdc164c772c0b37f3f067a36b25` |
| `lint-sv` | lint run 13976 | 9053df4 | pass, 13 files | `7a6919d8e5f3258059bde5887636a3117e98b06632814fa5488ae7ab10342491` |
| `neg-keccak-corrupt` | sim 13981 | 97dc764 | red as expected: one `CHECK FAILED … record 26 tcId=211 …`, `errors=1` | `d71f965bce5a6d34672338c3a219f50d313f6ce1f407adc765fe77bcebc3f636` |
| `neg-keccak-leak` | sim 13986 | 97dc764 | red as expected: 69 `latency` failures, exactly the 69 cases whose first message byte has bit 0 set; no data errors | `843b1d6bc893614b75b1cc4d66b1a1719aee0ecfdde8dad3a9cc0388a7a14680` |
| `lint-sv` | lint run 13992 | d28067b | pass, 14 files | `52425ff496978f46d1cbe321ec4c9174414af097b866a394126f81f7ff4d26df` |
| `libero-keccak-core` | — | d28067b | refused before a build: App `keccak-core` not in the project (#1091). Registered on the coxswain's go (Task 10, App 1448; subaya-connector commits dd48ae3 and 1362747 on `main`, addition only) | — |
| `libero-keccak-core` at 5.0 ns | build 823 | deef56f | **timing met**, worst slack 0.627 ns (Fmax 228.7 MHz); **9,488 4LUT, over the 8,000 budget** (see below) | `79285ba696dd2c7a1429c1a6e82c1c52176ddcac11da4ec505a78937422e60c0` |
| `libero-keccak-core` at 1.0 ns (probe a0011ab, tag `evidence/ss-2b-libero-red`) | build 825 | a0011ab | red as expected: **timing failed**, worst slack −3.203 ns; `ci/run` exit 1 | `2fe1eef1744e9ccae602c00a8ad1cbf4b115f6289f22ab9a2dddbef06bd5b6bd` |
| `lint-sv`, after the trim | lint run 14135 | ffd36cf | pass, 14 files | `c15d57d0e3a6d2170570eb959c9fe2d3fdb750896deac79a41fb802995d2104e` |
| `keccak-perm` | sim 14136 | ffd36cf | pass, `checks=810 errors=0` | `da999b90fa3e206340b90a6212c76668944a9f8c8a8bf06aa1181d8a7aa48df1` |
| `keccak-sha3-256` | sim 14687 | ffd36cf | pass, `checks=459 errors=0` | `b4f31b0fae4f98c75d7d1850a9d0c2196140311965c84a45ce473bcf2686f847` |
| `keccak-sha3-512` | sim 14773 | ffd36cf | pass, `checks=264 errors=0` | `37fa1e69d03cf521e724f2df597c97d455fb9d51a86d39508dfb4f0578f07ca0` |
| `keccak-shake128` | sim 14780 | ffd36cf | pass, `checks=1521 errors=0` | `4100911f12aca4b943d2a9db29ce664cb9621651ecdf00419d9c6c930919502a` |
| `keccak-shake256` | — | ffd36cf | not submitted: `suya` got `TLS handshake timeout` posting `/v1/sim/runs`. One retry, below; it did not recur, so not filed | — |
| `keccak-shake256` | sim 14844 | ffd36cf | pass, `checks=759 errors=0` | `3e181ceee8b432e3790145a349735223fe2ca4ed0e58bfc51e7add55f5e53e23` |
| `keccak-trace` | sim 14791 | ffd36cf | pass, `checks=1756 errors=0` | `3028e35007258af50ec28b76b9aefa1a251eea3386abd0627afdf62392c5eba2` |
| `keccak-rand` | sim 14793 | ffd36cf | pass, `checks=733 errors=0` | `b8c3298a70fde1087b0cb8ac4c85abd52e1ca05e67512d26673e7862e280d815` |
| `neg-keccak-corrupt` | sim 14800 | ffd36cf | red as expected: `record 26 tcId=211 … (got 'h6677ce93df9dabbc, expected 'h6677ce93df9dabbd)`, `errors=1` | `fcfbfd2e53ce850499f5e827781c9d5b649ccb71ce296e6567cd63d46336faa7` |
| `neg-keccak-leak` | sim 14804 | ffd36cf | red as expected: `errors=69`, all `latency` | `22cbec2f2cfbeb0f771117e1df7aedb233790ab3a9211edb6109eaf885b06400` |
| `libero-keccak-core` at 5.0 ns, trimmed | build 829 | ffd36cf | **blocked, subaya-platform #1119**: Synplify could not check out its licence (FlexNet −76,234), synthesis died after 41 s, timing `unknown`. Not a design result. Its stored log holds licence details (subaya-platform #1120), so it is never bundled or quoted beyond this row | `4a39d37494d8a684cfc4054ba2dbad9dc0e1a5ed0f13a393ee92a2410a549af2` |
| `libero-keccak-core` at 5.0 ns, trimmed (on the coxswain's go after #1119 cleared) | build 838 | 5b1161e (RTL identical to ffd36cf) | **timing met**, worst slack 0.512 ns (Fmax 222.8 MHz); 8,776 4LUT, 1,753 DFF; `.job` sha256 `f1820d4c0807bcc5651629f467433625a92ced1dc7178aa6cf0cae2def2a0cce` | `c62af51dcf172debaa4cd5f7ac47cb8fb0e79daafa120654d9f440ecc881c54d` |
| *final* full `pr` set: `CI_CLAIM_WAIT=3600 CI_WAIT=60m ci/run --set pr` | runs 14945–15836 | 5b1161e | `set 'pr': 45 job(s) passed`: the 38 jobs on `main` and the seven new ones below | per job in `ci/out/<job>/result.json` |
| *final* `keccak-perm` | sim 15692 | 5b1161e | `checks=810 errors=0` | `e4f0797c59c83b874df5dda4d011f4e0963577cd0d9d5c3a3172c3784f055a35` |
| *final* `keccak-sha3-256` | sim 15694 | 5b1161e | `checks=459 errors=0` | `4e803ed6d49a487f4081d401163294c7d23e136c8de81302a7004bd8b961e959` |
| *final* `keccak-sha3-512` | sim 15696 | 5b1161e | `checks=264 errors=0` | `08511e4daa4b09a3e46c138ad585937fcb86138476ff639fcdb0b54771a27ca8` |
| *final* `keccak-shake128` | sim 15699 | 5b1161e | `checks=1521 errors=0` | `c91d5edcc9583b6d50df7db8906a9d41db8026af1c658118610a98e8500e3ad3` |
| *final* `keccak-shake256` | sim 15702 | 5b1161e | `checks=759 errors=0` | `f97ec13f3932e969fb6abe1bf6927815a91317664fe95a8c210c72f70f8b308e` |
| *final* `keccak-trace` | sim 15743 | 5b1161e | `checks=1756 errors=0` | `312d5b8e29546bd7ca9231b2468106ee97aed32ed8fc9c0c8728f76f5f192159` |
| *final* `keccak-rand` | sim 15745 | 5b1161e | `checks=733 errors=0` | `605a042689035748c6f0841242072daa9b871fb846a2eb702ced251d5f5b293e` |
| *final* `lint-sv` | lint run 15790 | 5b1161e | 0 violations in 14 files | `02fbd7d16830b00fa3af2602f3d5ba327cfa37156f2cf051d163eef85254aaeb` |
| *final* `neg-keccak-corrupt` | sim 15837 | 5b1161e | red as expected: `record 26 tcId=211`, `checks=459 errors=1` | `94289f6247dbc0059289f35f82a7a7b03584a379f097c3c627864a5c99a0425a` |
| *final* `neg-keccak-leak` | sim 15839 | 5b1161e | red as expected: `checks=459 errors=69`, all `latency` | `9cbe8bbbf4cd7507963ff254e460d417c0e8f8c38e977785db5b3f4a20187353` |

**Libero: one core at 5.0 ns.** The measurement top (`fpga/keccak-core/SsKeccakMeasureTop.sv`) wraps one `SsKeccakCore`, drives every input from a 64-bit LFSR and folds every output into one pin. Its own logic is the LFSR, the 64-bit fold register and `o_fold`: 129 DFF and, by its RTL, about 100 LUTs. Numbers are from Libero's `<top>_compile_netlist_resources.rpt`, whose device totals match the design's. The bundle has no per-instance report (subaya-platform #1111), so the table gives whole-top figures; the core alone is the whole top less the harness.

| Resource | Budget (one core) | Build 823, whole top (before the trim) | **Build 838, whole top (trimmed)** | Of which the harness | Device total (Libero) | Share of device, build 838 | Within budget? |
|---|---|---|---|---|---|---|---|
| 4LUT | ≤ 8,000 (design 1630) | 9,488 | **8,776** | about 100 (by its RTL) | 299,544 | 2.93 % | no: about 8.7k for the core, accepted by the coxswain as the measured per-core figure (below) |
| DFF | ≤ 2,000 | 1,753 | **1,753** | 129 | 299,544 | 0.59 % | yes: 1,624 for the core |
| LSRAM / uSRAM / Math | 0 / 0 / 0 | 0 / 0 / 0 | **0 / 0 / 0** | 0 | 952 / 2,772 / 924 | 0 | yes |

| Timing | Build 823 (5.0 ns, before the trim) | **Build 838 (5.0 ns, trimmed)** | Build 825 (1.0 ns, red on purpose) |
|---|---|---|---|
| Verdict | met | **met** | failed |
| Worst slack | 0.627 ns | **0.512 ns** | −3.203 ns |
| Fmax = 1 / (period − slack) | 228.7 MHz | **222.8 MHz** | — |

The design's 200 MHz target is met with about 11 % to spare. In build 823's synthesis report the worst paths run from the control logic (`f_clear` and the start/busy select) into the 1,600 state bits, not through the round; the 6 MHz between 823 and 838 is place-and-route variation on a different netlist.

**Design-1630 budget finding: the core's LUT count.** Build 823 measured 9,488 4LUT (CFG2 980 + CFG3 1,988 + CFG4 5,622 + ARI1 898, the ARI1 cells being Synplify's wide-mux implementation) against the design's ≤ 8,000 budget and 6,000–7,500 estimate. Why the design's guess was low:
- **The design assumed about 3 LUTs per state bit for the round (4,800).** Each of the 1,600 state bits' next value is θ (an 11-input XOR, shared column parities plus a per-bit XOR), then χ (three θ outputs), then ι on lane 0, then the select between the round's output, the absorbed load value and the held state. Synplify maps that to about 5 LUTs a bit, about 8,000 for the datapath alone.
- **The start/busy select drives all 1,600 bits** (fan-out 3,165), and Synplify replicated it for timing (90 LUTs of replication in build 823's synthesis report).
- **The absorb logic and the squeeze mux covered all 25 lanes,** but no mode has more than 21 rate lanes, so lanes 21–24 never take a word and are never squeezed. The coxswain's call was to trim this first and then accept what the trimmed build measures, provided timing is met and it stays under 10,000 4LUT. Commit 6beacb7 (68dcc28 before the second rebase; `MAX_RATE_LANES` = 21 in `ssKeccakPkg`) bounds both to the 21 rate lanes, a fixed public index range, so the constant-time argument is unchanged; every core job and both negatives were re-run green and red respectively at ffd36cf (above).

**What the trim bought:** build 838 measured **8,776 4LUT** for the whole top (CFG2 1,070 + CFG3 1,859 + CFG4 5,141 + ARI1 706), **712 fewer than build 823**: 192 in the wide-mux cells (ARI1 898 → 706, the squeeze mux) and 520 in the other LUTs (8,590 → 8,070, mostly the absorb logic of lanes 21–24). The core alone is about 8.7k, about 9 % over the design's 8,000. The coxswain accepted the trimmed build's figure as the measured per-core budget (timing met, under the 10,000 ceiling they set; decision: coxswain message 01MAGJ6F4BQ2KYBAEDFXPHJF30, 2026-12-23). The remainder is the round itself, as explained above, so no further trim is planned.

**Farm share, an input for ss 7.** Using the whole-top 8,776 4LUT per core (an upper bound: the harness adds about 100), 4 cores take 35,104 4LUT (**11.7 %** of 299,544) and 8 cores 70,208 (**23.4 %**). The design planned 11–21 % at its 8,000 budget. Flip-flops (1,624 a core) and RAM/math (none) don't constrain the farm.

**Cost per ML-KEM-768 operation,** from `keccak-trace`'s 32 `KECCAK` lines (sim 14791 at ffd36cf; sim 13965 at 151607f printed the same counts): core cycles for every Keccak call of the operation, back to back, with no gaps or back-pressure.

| Operation | Keccak calls | Core cycles, min–max over 8 jobs | Design estimate | Operations a second, one core at 222.8 MHz |
|---|---|---|---|---|
| keyGen | 17 | 1,953–2,043 | about 2,000 | 109,000–114,000 |
| Encaps | 18 | 2,003–2,093 | about 2,000 | 106,000–111,000 |
| Decaps | 18 | 1,995–2,085 | about 2,000 | 107,000–112,000 |
| Decaps, tampered | 18 | 1,995–2,085 | about 2,000 | 107,000–112,000 |

Six of the 8 jobs sit at the minimum; jobs 3 and 6 need one or two more SampleNTT squeeze blocks (24 cycles each, plus the words), the rejection-sampling variation ss 2.A's trace counted. Operations a second count Keccak alone on one core at build 838's Fmax; ss 5 and ss 7 add the NTT and data movement. So one core covers the Keccak share of the proposal's ≥ 100k operations a second (§5.1), as design 1630 expected.

Decaps of a tampered ciphertext takes exactly as many core cycles as the untampered decaps of the same job (all 8 jobs), as the implicit-rejection path requires.

**PR checks and required checks.** PR #33 at 8a8cbdd: all 56 `pr`-set checks green. The seven new ones are subaya-connector jobs [17986](https://subaya-dev.com/fpga-llm/projects/360/jobs/17986) (`keccak-perm`), [17987](https://subaya-dev.com/fpga-llm/projects/360/jobs/17987) (`keccak-sha3-256`), [17988](https://subaya-dev.com/fpga-llm/projects/360/jobs/17988) (`-sha3-512`), [17989](https://subaya-dev.com/fpga-llm/projects/360/jobs/17989) (`-shake128`), [17991](https://subaya-dev.com/fpga-llm/projects/360/jobs/17991) (`-shake256`), [17992](https://subaya-dev.com/fpga-llm/projects/360/jobs/17992) (`-trace`) and [17993](https://subaya-dev.com/fpga-llm/projects/360/jobs/17993) (`-rand`). The PR merged as 56ed000. On the coxswain's go, from `main` 56ed000:

- `ci/protect --check` exited 1. The drift was exactly the seven new `keccak-*` jobs, all additions.
- `ci/protect` printed "updated ruleset 30237390".
- `ci/protect --check` printed "ruleset 30237390 matches the pr set" and exited 0.

The ruleset now requires 56 checks. Its `bypass_actors` is `[]`, unchanged (no bypass since #31). PR #33 was squash-merged, so the branch's own commits (5b1161e, e9670a8, 8a8cbdd and the rebased commits in the map above) are kept reachable by the tag `evidence/ss-2b-final` (8a8cbdd, the merged head). The pre-rebase commits are kept by `evidence/ss-2b-pre-rebase-1` (d28067b) and `evidence/ss-2b-pre-rebase-2` (ffd36cf), and the 1.0 ns probe by `evidence/ss-2b-libero-red` (a0011ab).

## ss 2.C results (Keccak core KAT-green, UVM)

Design 1630, plan ss 2.C (doc 1663). The Keccak UVM KAT env is `verif/keccak/uvm/`:
- `ss_keccak_if`;
- `ss_keccak_uvm_pkg`: the agent, the ACVP, ML-KEM and random sequences, the scoreboard and the tests;
- `tb/ss_keccak_uvm_tb.sv`, plus the leak top.

It is built on ss 1.B's `ss_uvm_pkg::ss_base_test`, `ss_kat_vec_pkg` and `ss_kat_latency_check::record_kind`. Every sim ran on RyuSim 2.4.1-44e4a2d, and each commit is the uploaded HEAD. No RTL logic changed in 2.C, only `SsKeccakCore.sv`'s status comment, so **Libero build 838 (5b1161e) is final**: timing met at 5.0 ns, 8,776 4LUT ("ss 2.B results").

**What the env checks.** Every completed job gets five counted checks:
- the request on the wire is the one sent;
- the DUT against the golden sponge;
- the DUT against the expected value, which is NIST's digest or the golden model's recorded Keccak call;
- the golden sponge against the expected value;
- the latency (cycles from command to last word, less the bench's own stalls) against the cycle formula.

Every job's cycles also go to `ss_kat_latency_check` per call shape (`"<MODE> in=<B>B/<w>w out=<w>w"`), so each shape must take one latency. For ML-KEM, the golden model's result is checked against NIST in the same run (keyGen: ek and dk; Encaps: c and K; Decaps: K), along with its Keccak call count (17, 18, 18). So NIST checks the golden model, and the golden model's recorded calls check the DUT.

**Task 1: 2.B re-proved on the 2.4.1 image** (at fdc2552, before any 2.C commit):

| Job | Run | Result | Log sha256 |
|---|---|---|---|
| `keccak-perm` | sim 23268 | pass, `checks=810 errors=0` | `b6c56be09e740e7d8633a72947a28f538c58d0960bfab68956ac76d1dd4cc1be` |
| `keccak-sha3-256` | sim 23269 | pass, `checks=459 errors=0` | `af0c867b935740735c809f191d456814f909d271fc5993d8de38eba9d8e037b4` |
| `keccak-sha3-512` | sim 23271 | pass, `checks=264 errors=0` | `bdd039e63aae42a700183d612257c530ebd0cdeb0b768f4cb533c5cee7d98828` |
| `keccak-shake128` | sim 23272 | pass, `checks=1521 errors=0` | `68886c5b5f38398e3ab56ebf259a5acd23c55378a8fbc203e013c45c368314a2` |
| `keccak-shake256` | sim 23273 | pass, `checks=759 errors=0` | `ff816f06f412aabe3eb027453de65dbdcd2f8e6d592aefd1057c7e6050563699` |
| `keccak-trace` | sim 23275 | pass, `checks=1756 errors=0` | `f0d03cbc341fc951edaeb73c04bada113ca92d9e1331845335251d152a689aa0` |
| `keccak-rand` | sim 23277 | pass, `checks=733 errors=0` | `94e4dc836d3adaaf901edcddc43462cebc03cbe39aaac1baa64fc7c9fffb9633` |
| `neg-keccak-corrupt` | sim 23278 | red as before: `errors=1`, record 26 tcId=211 | `ac84ac0d83b759eb18d4f7bc2a03477f0cf0316f90061316eda8b77db9678223` |
| `neg-keccak-leak` | sim 23280 | red as before: `errors=69`, all latency | `4c30576173234fe221737f22c00aab8f7461047780510ee15be0c301c4bcbf84` |

**Tasks 7–9: the UVM jobs** (`nightly` and `manual` under lean CI). The roadmap merge squashes the branch, so each cited commit is tagged: eff784c `evidence/ss-2c-red`, 264e522 `evidence/ss-2c-green` and fb9db5b `evidence/ss-2c-neg`. fdc2552 is on `main`.

| Job | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `keccak-uvm-sha3-256`, red first (stub package, no tests) | sim 23286 | eff784c | red as planned: `UVM_FATAL [INVTST] ... +UVM_TESTNAME=ss_keccak_acvp_test not found` | `4f36964ef8a3a76c43aa6376141df3e71bb698cabfbf7457a5583ca35a9b4d90` |
| `keccak-uvm-sha3-256` | sim 23336 | 264e522 | pass, `checks=907 errors=0`: 151 cases, 151 shapes | `022f0732c94986c4de5434cbc5eab641ff23b8a623f1a8f5f6fd34d33ebe8b0a` |
| `keccak-uvm-sha3-512` | sim 23322 | 264e522 | pass, `checks=517 errors=0`: 86 cases, 86 shapes | `3ccfd3072f91727346f4a626a3736eb84d753e2ff2b8d50fee791822518fdab6` |
| `keccak-uvm-shake128` | sim 23339 | 264e522 | pass, `checks=3008 errors=0`: 505 cases, 482 shapes | `7ecfaedb56cd7285fa55b823353b85434808be4d466cbc22bf80d6c00fa715ce` |
| `keccak-uvm-shake256` | sim 23338 | 264e522 | pass, `checks=1482 errors=0`: 251 cases, 226 shapes | `84051e5e328a415abb4d5f4a155ed5ebf7012d6e556e68a92a0d959f3e79d05e` |
| `keccak-uvm-mlkem-keygen` | sim 23344 | 264e522 | pass, `checks=2206 errors=0`: 25 NIST cases, 425 Keccak calls, 5 shapes (5·425 + 3·25 + 1 + 5) | `9bc0c05ebce84a12b3963fa1ac85b63622d07953ef8b462b50316edf61f6bbaa` |
| `keccak-uvm-mlkem-encaps` | sim 23349 | 264e522 | pass, `checks=4656 errors=0`: 50 cases, 900 calls, 5 shapes | `31ab9af774ddeeeb3fc846e950364106233c80f23681916ad4c73d9546756b6e` |
| `keccak-uvm-mlkem-decaps` | sim 23353 | 264e522 | pass, `checks=4790 errors=0`: 52 cases, 936 calls, 5 shapes | `dd1e51562bfacc72576e736e353fe92870219dde664bc6d24a81d3418f4fba73` |
| `keccak-uvm-rand` (`+in_gap=25 +out_bp=25`) | sim 23355 | 264e522 | pass, `checks=1433 errors=0`: 400 jobs, 42 aborted (both mid-absorb and mid-squeeze), 358 shapes | `c6dc80cb3ed19e3d5aca6d9474a0c973fd33485cb69447ce41afe35981899fcb` |
| `neg-keccak-uvm-flip` (`+dut_flip=26`) | sim 23369 | fb9db5b | red as expected: `checks=907 errors=2`, both `KECCAK_MISMATCH` on NIST SHA3-256 record 26 tcId=211 (DUT vs the golden sponge, DUT vs NIST; got `'h6677ce93df9dabbd`, expected `'h…bc`) | `42821c2f3093f3797307ac1d29cfa97037bcc912c43a66829337152a15244a2e` |
| `neg-keccak-uvm-nocheck` | sim 23371 | fb9db5b | red as expected: `made no checks` | `890e3986777c312a42c7b3eeb67198b9c182ee4d9fa1b6ba6c8ec84f49d3b7eb` |
| `neg-keccak-uvm-leak` (set `pending`) | sim 23370 | fb9db5b | **blocked on RyuSimAlt #909**: compile error, `HierRef outside module scope has no per-instance binding: 'ss_keccak_uvm_leak_tb.u_tb.kif'`. Not a design result | `b3fe43b2115cc9867c51b92cbe659c7c6bfa69801ae97595fb47dd5fab755883` |

**The ML-KEM shapes and their latencies:**

| Shape | Used by | Cycles |
|---|---|---|
| SHA3-512 33B (G on d‖k) | keyGen | 38 |
| SHA3-512 64B (G on m‖H(ek) or m′‖h) | Encaps, Decaps | 42 |
| SHA3-256 1184B (H(ek)) | keyGen, Encaps | 370 |
| SHAKE256 1120B → 32B (J(z‖c)) | Decaps | 362 |
| SHAKE256 33B → 128B (PRF, η = 2) | all three | 46 |
| SHAKE128 34B → 504B (SampleNTT, 3 blocks) | all three | 141 |
| SHAKE128 34B → 672B (SampleNTT, 4 blocks) | all three | 186 |

Each cycle count equals the formula `1 + w + [last word full] + 24b + o + 24s`. SampleNTT's output length depends on the public seed ρ, so it splits into two shapes, each constant.

**Leak negative.** The coxswain decided (2026-12-24) to wait for #909, with no bench reshape. Until it ships, 2.B's plain `neg-keccak-leak` (sim 23280 above, on the same RyuSim) is the proof that the constant-latency check catches a data-dependent stall on this core. The ss 1.B latency check itself was proven red by `neg-kat-uvm-leak` ("ss 1.B results"). A follow-up PR adds the UVM leak run once #909 is fixed; plan 2.C Task 9 stays open until then. **Run in ss 2W.B on RyuSim 2.4.3-88c1df4: red as designed, sim 29435** ("ss 2W.B results").

**Findings:** RyuSimAlt #909 (blocks `neg-keccak-uvm-leak`) and #910 (found while reducing #909, not blocking). Both are in the table below. Reproducers ran through `suya sim run`: sims 23373, 23374, 23375 and 23387.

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

**Required checks (after PR #23 merged as ceec95d, 2026-12-23, on the coxswain's go).** From `main` ceec95d:
- `ci/protect --check` exited 1. The drift was exactly the 2 new `pr` jobs, both additions: `pcie-resp-bursts` and `pcie-resp-regs`.
- `ci/protect` printed "updated ruleset 30237390" and exited 0.
- `ci/protect --check` printed "ruleset 30237390 matches the pr set" and exited 0.
- Ruleset 30237390 now requires 49 checks, and its `bypass_actors` is still `[]`.

**Subaya Apps after the merge.** `suya app list --project 360` lists 7 Apps: Default (kept, `is_default`), libero-smoke, core-probe, bringup, pcie-regen, poly-synth and keccak-core. `manifest_sync` reads `synced` at ceec95d, with nothing in `kept`. `main` has no commit after ceec95d, so Subaya's reconcile made no bot commit; the last `subaya-connector[bot]` commits to `.subaya/project.toml` (1362747, dd48ae3) predate the merge.

PR #23 was squash-merged, so the branch's own commits (5a1dd00 … 012f7a1 and the builds cited above) are kept reachable by the tag `evidence/env-2b-final` (558d5f6, the merged head; all 49 checks green there).

## 2.C results (env 2, design 1537, plan 1661)

Subaya's bench runner programs the bring-up image onto the Splash Kit, and the kit's own UART output is the acceptance.
- The board is listen-only (#1082), so the image prints `count N build XXXXXXXX` by itself.
- `fpga/prog/uart-check` wants 30 steady lines carrying the build's commit after the last banner (David, plan 1661 Q2375).
- Run records are in [`docs/hw/runs/`](../docs/hw/runs/README.md). The restart analysis is in `docs/hw/bench-host-setup.md`, "Restarts after PROGRAM".

| Check | Result |
|---|---|
| `uart-check-test`, red (Task 1) | host run 17978 at a8a6771, before the checker existed: six FAIL, `cannot open …/uart-check` (log 10d0b198742cadd47c9e0335ce013e701b119177cb253afc66b7bba8eee5eebe). Host run 17980 at a4ffebc passed all six cases, but `ci/run` failed it for having no `REPO_CHECK` line (the host contract); fixed in b9c84ca |
| `uart-check-test`, green | host run 17991 at b9c84ca, `REPO_CHECK name=uart-check-test result=pass` (log 23e2e51c7e0083b1bc0cace55c6a5f5f88ed37f28eb3573e7e80b71350b1bad3). In `nightly` under lean CI |
| `SsBringupTop` takes `BUILD_COMMIT` (Task 2) | at d0831f0 (PR #39 as ed83fee). lint 18004: svlint 0.9.3-cd4e620, 0 violations in 31 files (1112d40aecc772894c2144d07b6cd684f3ba9efbf03ae909d3d6684bbfdb2efb). RyuSim 2.4.0-8545bd4: `bringup-banner` sim 18065, checks=1690 (96f0ac29968320651c1cfae53f5fb2c2b04a3690b7be5dd97714baa79fcb29c6); `bringup-echo` sim 18082, checks=492 (73e14646f7264781995a7ce6070e5d5a2b2732c8ec136936ed0dbc0b8fe14c1f); `bringup-echo-during-banner` sim 18084, checks=436 (07317a0d1b50dad20f1557f2eaecb0063e32c382d91198f1bd10d995b78cbe69). Counts as in 2.B |
| `bringup` via `ci/run`, not stamped | **build 860** at c0776d0 (with `[apps.build] commit_generic` in the branch's `project.toml`): timing met, 16.569 ns, but the `.srr` reads `BUILD_ID` = DEADBEEF. CI builds then got no `[apps.build]` settings from any ref (subaya-platform #1143, closed by suya v0.43.0). Log 448fa5491e95fe9e35528084d7f2a0aa788a02c0f3a92522db23ec7414cdcf37 |
| `bringup` stamped (Task 3) | **build 863**, the #1143 workaround (coxswain), from a clean checkout of 861874e: `suya build bringup --project 360 --source . --commit-generic BUILD_COMMIT --runner cox-fpga-1`. The same command without `--runner` was refused with a 422 ("Libero SoC builds only on a Subaya Runner that has it installed … Build with --runner"). Timing met, worst slack 16.644 ns at 20 ns, 207 DFF / 367 LUT. Synplify: `Setting default value for parameter BUILD_COMMIT to 32'h861874e5`, `BUILD_ID` = 0x861874E5. `.job` 73b1186cb06747b2b63f670d534f0c86cce993d72f088c2ef58d359f393f67f4, log dc0cbb97fe1ab01172c804542010a788bf0a0caef17a1f64b318a3812b185152. Pins as 860. **The image for Task 6** |
| Bench runs 189 and 190 (Task 4) | Subaya's #1044 acceptance runs of build 796, recorded in `docs/hw/runs/hw-189.md` and `hw-190.md` with capture sha256s. `uart-check` fails 189 (a restart, 1 line after the last banner) and passes 190 |
| Bench prerequisites (Task 5) | suya 0.42.0 on bc2 (0.43.0 since, and `ci/suya.version` with it); `suya hw boards`: `splash-a ready`, listen-only. Factory restore dropped (David, Q2376) |
| Green bench run (Task 6) | **bench run 295**: build 863 programmed and verified, then `uart-check` on the capture (sha256 7b477e06e2407a42ee9ff633e57c98471890b2622c1becfec26cc22cb38cf892) with 861874E5 and 30: `banners=2 restarts=1 lines=30 result=PASS`. Remote programming needs no one at the bench (David, via the coxswain), so the run id and the UART check are the evidence. **First attempt, run 294, FAILED** because of the plan: its `--uart-fail 'build DEADBEEF'` matched the previous image's pre-PROGRAM output, which the capture includes (uart sha256 bb77e27fc6e9d82ab16068cd5d5923c35d8aa0e3a6fede00945546d4d8fce243; `docs/hw/runs/hw-294.md`). 295 is the same command without `--uart-fail` |
| Red bench run (Task 7) | **bench run 296**, listen-only (`--build 863`, which suya requires even without `--program`, #1150), expecting the stale `build DEADBEEF`: FAIL as designed, `timeout after 20s`, exit 1. Capture (06a38201c23a883dcd58e7f859b3c337264a22f07e5eaac53ea351585487d97e): 20 steady lines of `build 861874E5`, no banner |
| Lock check (Task 8) | **run 297** (listen-only, can't finish) cancelled with `suya hw cancel` about 12 s in; `splash-a` still `ready`. **Run 298** straight after was admitted at once and PASSED (`build 861874E5` matched; uart e0aa13e9802fb8198f3f595d484b6300599cc75f7e7945bc85606a3e777daf01). No run here programs |
| udev rule after a replug (Task 9) | David replugged the kit's USB and confirmed at 2026-12-24 01:46Z ("done, nothing odd"). **Bench run 303**, listen-only: PASS, `count 00004F70 build 861874E5` (uart 17428785a01bc64d7a7d964e5f1c59badcce6b05a7d9888054dc8311e83097f0), so the image ran through the replug. The `/dev/serial/by-id` link is as before. `suya hw boards` read `jtag_missing` for about 30 s, then `ready`. **The FlashPro node came up 0666, not 0660**: `/etc/udev/rules.d/88-cyusb.rules` (no package owns it; itself world-writable) overrides our rule. So the node-perms check fails the plan's 0660 expectation; David accepted the 0666 node and the world-writable rule as they are (2026-12-24, "just leave it"). See bench-host-setup.md, "After a USB replug" |
| Restart analysis (Task 10) | `docs/hw/bench-host-setup.md`, "Restarts after PROGRAM". **Evidence:** each UART capture opens when the run starts and holds the previous image's output from before PROGRAM. Counts equal uptimes to the second (runs 190, 294, 295, 296), and listen-only runs 296, 298 and 303 show no restart without PROGRAM. **Inference, the remaining reading (H1):** VERIFY halts the fabric and its exit re-initialises it, giving the second banner. H2, the fabric running through VERIFY, is refuted by run 294. Commented on #1114 |

## ss 3.B results

NTT, INTT and base multiplication (design 1629, plan 1637). Every sim run is RyuSim 2.4.0-8545bd4 on runner-home1 through `ci/run`, one at a time (`CI_CLAIM_WAIT=3600 CI_WAIT=60m`). Lint runs are svlint 0.9.3-cd4e620, host runs are the repo's own checks, and Libero builds run on `cox-fpga-1` through Subaya's `libero` lane. Commits are the uploaded HEAD. Where the branch was rebased, **Commit** reads `run commit → commit on the PR branch`, and the run commits are kept reachable by `evidence/ss-3b-*` tags.

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `poly-rom` — red as planned: unknown module SsNttZetaRom, SsPolyGammaRom | sim 13212 | a8cf0ba → f9d14e5 | fail | `6a6a2db56141a13f1853722f6de8bc7fe0edbdd4266dea403aa30f0ca6655d42` |
| `poly-rom` — green, every zeta and gamma | sim 13213 | ba32afb → 4ba9736 | pass | `490cacc4bc1ac17282979082d2c6f606d206151dfbbafcdec868ee4b56314971` |
| `lint-sv` — 11 files | lint 13221 | ba32afb → 4ba9736 | pass | `202bdbd5aa44bccaf2a9de71513a847868b18de8d4ec687e67ca0097a467d61d` |
| `poly-bank2` — red as planned: unknown module SsPolyBank2 | sim 13223 | 0007fb6 → 7e3b5e2 | fail | `bc2b66dfd715b8c21a17871b6854ea8e2f60b8a3aa126d51d919fee0852b1254` |
| `poly-bank2` — green: pair and single-port routing | sim 13227 | e452165 → e92d9d5 | pass | `c8f3d4accc22bc53ff339848630ba87a7c2cf0e34765d57d92b35f95d27ea11f` |
| `lint-sv` — 12 files | lint 13230 | e452165 → e92d9d5 | pass | `ffda0ed1320d9fde8966d3bad9c5d31b9f494a24fa2a8d4b021a4af3907d5ee1` |
| `poly-ntt` — red as planned: unknown module SsNttCore, undeclared NTT_CYCLES | sim 13231 | dee9367 → b2a9c87 | fail | `977eb27c46f3abefdce16fe89ac5fe74ec110ea9303aa709d84dcee07ac9c434` |
| `poly-ntt` — green: 1258 NTTs; 473 s total, sim 421 s | sim 13232 | 477d84b → 4543aca | pass | `d01bf44b203da8ae93b1ef8672440584733aeb25e013ca65e11ceb6ac47b75a8` |
| `poly-intt` — green at the Task 6 commit | sim 13248 | 477d84b → 4543aca | pass | `2a803c64314f53b4b988c8e456597dfed66230915030c4411a595edc73b5e22b` |
| `poly-ntt-roundtrip` — green at the Task 6 commit | sim 13258 | 477d84b → 4543aca | pass | `152797bdb4deb760f32f52356fc6db1eaf4cce388631ed61726d3458a82a7572` |
| `lint-sv` — red: 2 x 'begin   // comment' spacing in SsNttBf (style_keyword_maybelabel) | lint 13262 | 477d84b → 4543aca | fail | `26bf65191b409eff952bd347c8d5bb444606d1ae61bb3e49468e05512d7edbe0` |
| `lint-sv` — green, 16 files | lint 13263 | 2479a2a → b6f3bb6 | pass | `eee4ea0249a00275ce8bfa1694903a5dd326cc992c6a80c4d92807d6a6d65f77` |
| `poly-basemul` — red as planned: unknown module SsPolyBasemul, undeclared BM_CYCLES | sim 13264 | 90a9ce2 → 43857f2 | fail | `8e40c02d76bf484e5db3a1cddc93a9561c2b48af2ed7af73158a511764b69981` |
| `poly-basemul` — green | sim 13265 | defc689 → 5560c19 | pass | `06acd0d8fbe3155ba146071adec78a148fa92af478e8a9e9cd021b6566d0f065` |
| `poly-basemul-acc` — green | sim 13266 | defc689 → 5560c19 | pass | `abb9a1addb80aa7b36aaf5e450411eec60125956395ca4500e0c91173baa55b2` |
| `lint-sv` — green, 18 files | lint 13269 | defc689 → 5560c19 | pass | `7b4318e33b1e2798cdffae62f556482f0667473a319826b5dd0837fb2e8c3cbc` |
| `neg-poly-ntt-corrupt` — red as designed: errors=1, ntt, case 2, coefficient 0 | sim 13270 | f8fa20e → 68be9e0 | fail | `2e39fb066edeeb772eaf4658300fc1f53408184fab0a7a9833d43dc338dc016f` |
| `lint-sv` — red: 13 odd continuation indents in SsPolySynthTop (style_indent) | lint 13277 | 71a376f → 2f7e1db | fail | `n/a: log replaced by run 13278 before it was recorded` |
| `lint-sv` — green, 19 files (SsPolySynthTop included) | lint 13279 | 32e3c3f → 97ff8d9 | pass | `8002cddcf3290c540b10eee9af86da50de12a217f589cd875a15c5e6e44eb7ee` |
| `libero-poly-synth` — red as planned: Subaya started no build: App poly-synth is not in this Subaya project (#1091) | build — | 32e3c3f → 97ff8d9 | refused | `n/a` |
| `libero-poly-synth` — build 814 @831b464: timing FAILED -2.121 ns @5.0 ns (u_el compress multiply, 3 cascaded MACCs); Math 46 (ntt 16, bm 20, el 10) vs budget 36; job sha d94040ed...; raised to coxswain | build 814 | 831b464 → bf6a701 | fail | `02eb5099a51b3a3fd30edf5b5f75c6aa6a519a1a68726e45e508e4d201364c67` |
| `poly-elem-add` — red as planned: bench expects 134, RTL 133 (latency got 'h85 expected 'h86) | sim 13431 | c116e3d → 0f60e6f | fail | `d083dd4747052e7a3bba0d42ddae0f4cc6c8f7b5252168c66437d080ca76cdc9` |
| `poly-elem-add` — green at 6e6f264 after ELEM_LAT 3->4 | sim 13452 | 6e6f264 → 069af73 | pass | `0a33e35dd451379b669ca9dd780a21411754e1ca0d4384cf08814a913ed7faa6` |
| `poly-elem-sub` — green at 6e6f264 after ELEM_LAT 3->4 | sim 13453 | 6e6f264 → 069af73 | pass | `8434ee2f2f61de02f926ed0c2f92b5041e685e699ad5a8f1cb32b65bde8cc264` |
| `lint-sv` — green at 6e6f264 after ELEM_LAT 3->4 | lint 13454 | 6e6f264 → 069af73 | pass | `8b7c4ba72b5d07d8f7ebff6f3fa48fac0095f547c59bce06cc79c3a1e30a0de2` |
| `poly-compress` — green at 6e6f264 after ELEM_LAT 3->4 | sim 13455 | 6e6f264 → 069af73 | pass | `58fd83d61a4cc9af0d87668a588bcf85c1d64b2a69d1e9500e5c47072a660584` |
| `poly-decompress` — green at 6e6f264 after ELEM_LAT 3->4 | sim 13456 | 6e6f264 → 069af73 | pass | `6490eaaf5a4471fbcecb1256be429c4e61ccdbfb5adb22f7046db40c3776a63a` |
| `neg-poly-corrupt` — red as designed at 6e6f264 | sim 13457 | 6e6f264 → 069af73 | fail | `23ed0372cfe1d31821b327f76339803a1776e517a4afdfecd6e6d8746ee25b57` |
| `neg-poly-latency` — red as designed at 6e6f264 | sim 13458 | 6e6f264 → 069af73 | fail | `571db0466bc0c77a8409c6aba0f22c9fd696aa2b91c2bda9f46dfeb27e0c429f` |
| `libero-poly-synth` — build 819 @6e6f264: timing FAILED -0.673 ns @5.0 ns; u_el gone from top 20; all 20 now SsModMul x_sec_q -> xm = x*BARRETT_M (2 cascaded MACCs) -> t_sec_q (tq MACC A reg), in u_ntt bf m1/m2 and u_bm; job sha e2702d5d...; raised to coxswain | build 819 | 6e6f264 → 069af73 | fail | `ffd696d02b0ef4f7e033d0ed1d02590f8db1bedd9255377fab2e832d1158230c` |
| `poly-modmul-0` — red as planned: bench expects the MUL_LAT 5 latencies | sim 13480 | d3cf8c3 → 705493c | fail | `b04165d12479b4dc1e9f92adb27192a2dc3d94b3383c4dbb0beb90ae75d992ba` |
| `poly-basemul` — red as planned: bench expects the MUL_LAT 5 latencies | sim 13486 | d3cf8c3 → 705493c | fail | `321352416065f40cee87d312952a88054e4cfcf4508d222e68ae1e9a17bc605f` |
| `poly-ntt-roundtrip` — red as planned: bench expects the MUL_LAT 5 latencies | sim 13487 | d3cf8c3 → 705493c | fail | `2717f36f51a0d49535a05f5c6aae184b0d09f9966e089206979d5797a4f58cde` |
| `lint-sv` — as expected at 8ffc72a (MUL_LAT 5) | lint 13493 | 8ffc72a → c63df90 | pass | `94ad721dce4126ead9cf248bdb90ff3ecbf2fcbe89069101b9030180d1d10449` |
| `poly-modmul-0` — as expected at 8ffc72a (MUL_LAT 5) | sim 13494 | 8ffc72a → c63df90 | pass | `464f8066e4b6feed209c3b7af6394f16224dd7fe707de81c597acd66d5092cc4` |
| `poly-modmul-1` — as expected at 8ffc72a (MUL_LAT 5) | sim 13495 | 8ffc72a → c63df90 | pass | `e247e6f4122dc99a476924c6f38e4093735b0c60da1e992b0cb31b0291bba775` |
| `poly-modmul-2` — as expected at 8ffc72a (MUL_LAT 5) | sim 13496 | 8ffc72a → c63df90 | pass | `d210812a7d6e7c18ec85240b1a53f440f8ae20ebcd397e5b1c6252cdcaed9fb8` |
| `poly-modmul-3` — as expected at 8ffc72a (MUL_LAT 5) | sim 13497 | 8ffc72a → c63df90 | pass | `0925d3a4fdbfc28b2536daf4414f9bc5fa3c074c883114a7f1f9bf8afd5a430a` |
| `poly-basemul` — as expected at 8ffc72a (MUL_LAT 5) | sim 13498 | 8ffc72a → c63df90 | pass | `788358871a9ed13a9ac67dfefc85dcd6fcbeb68d1b271a9f7c0d4af3111a9c5c` |
| `poly-basemul-acc` — as expected at 8ffc72a (MUL_LAT 5) | sim 13499 | 8ffc72a → c63df90 | pass | `958f0e5d154fd8f06b4e78cccdbc24dcfa400bbb514f3649a0dee07f5e869ccd` |
| `poly-ntt-roundtrip` — as expected at 8ffc72a (MUL_LAT 5) | sim 13500 | 8ffc72a → c63df90 | pass | `dc99947731d850630e36b626f3cbadd7f06aa832285ee964d133c390cee3235c` |
| `poly-ntt` — as expected at 8ffc72a (MUL_LAT 5) | sim 13501 | 8ffc72a → c63df90 | pass | `ed1472234547c8a419d4e47c7e733d65a20c6bab96e73bf5e5eed5b454db73f0` |
| `poly-intt` — as expected at 8ffc72a (MUL_LAT 5) | sim 13508 | 8ffc72a → c63df90 | pass | `af10f439c4db7a03cfe322e2ca17d4c9cfc5af89cb4c1fe866f22923a6d420db` |
| `poly-elem-add` — as expected at 8ffc72a (MUL_LAT 5) | sim 13518 | 8ffc72a → c63df90 | pass | `48dcec92a3d04696a96c486d4b7188685eb1ba564cff431f7de439358fce029c` |
| `poly-elem-sub` — as expected at 8ffc72a (MUL_LAT 5) | sim 13521 | 8ffc72a → c63df90 | pass | `0d1a046fedf7a0361729df5dcfcf04270722f4bad40a854941c60b2e2abf23d6` |
| `poly-compress` — as expected at 8ffc72a (MUL_LAT 5) | sim 13523 | 8ffc72a → c63df90 | pass | `bf4d9f3ab96a46040dae5e7a51fa87d0ff3499657de6556179091900690802b1` |
| `poly-decompress` — as expected at 8ffc72a (MUL_LAT 5) | sim 13524 | 8ffc72a → c63df90 | pass | `87290eed044ccc8a60ada8f534db982c23c64cda344271aa85f0fbb7e110e3a5` |
| `neg-poly-corrupt` — as expected at 8ffc72a (MUL_LAT 5) | sim 13525 | 8ffc72a → c63df90 | fail | `007faddfd6810ac71966254941ccc06b0a9965fac37cc41f988f7068999e0a5a` |
| `neg-poly-latency` — as expected at 8ffc72a (MUL_LAT 5) | sim 13527 | 8ffc72a → c63df90 | fail | `647b52cc8dab38ce35c2b28293660802cc00418e319ddb9d6c014e6b9a1ec201` |
| `neg-poly-ntt-corrupt` — as expected at 8ffc72a (MUL_LAT 5) | sim 13528 | 8ffc72a → c63df90 | fail | `8d85ed8f43cc36c9fe830ef34d7009883f00aeb95888e8a9cc703b55b57ac4c9` |
| `libero-poly-synth` — build 821 @8ffc72a: timing FAILED -0.456 ns @5.0 ns (slow_lv_ht); SsModMul gone from top 20; all 20 now LSRAM read data (u_ef/u_eg RAM1K20 A_CLK, RD_LAT 1) -> u_el stage 1 (sum1_sec_q, phh2/plh2 MACC B); MACC 46 unchanged (ntt 16, bm 20, el 10); job sha 53631ac1...; raised to coxswain (decision 11) | build 821 | 8ffc72a → c63df90 | fail | `a471ad008fcca4d9dcdf8f421801abe3e65f05b590a81fd1b2fe1e72cde7017b` |
| `poly-rom` — bench-first for RD_LAT 2 at 1abbcf5 | sim 13614 | 1abbcf5 → 57375b2 | fail | `99cd07882d2702494ccd217f87d82edca59ea0d0c3d51d9c2c8a1f60dfe98cd9` |
| `poly-bank2` — bench-first for RD_LAT 2 at 1abbcf5 | sim 13658 | 1abbcf5 → 57375b2 | fail | `92802d07545cf3bd4baa7ad44c7173a7d75ed79519eedb2cc98382b11419cf2b` |
| `poly-elem-add` — bench-first for RD_LAT 2 at 1abbcf5 | sim 13660 | 1abbcf5 → 57375b2 | fail | `547efde573316c538baa8c01a2bc5b8ffddae4c3435e91104121491d976d108d` |
| `poly-basemul` — bench-first for RD_LAT 2 at 1abbcf5 | sim 13700 | 1abbcf5 → 57375b2 | fail | `11c616c7385de530f1bc03f73b02b05d0f985b8401ae0c55d3b2d9c8ff6c7949` |
| `lint-sv` — as expected at 3b95bfa (RD_LAT 2) | lint 13846 | 3b95bfa → 9647c4a | pass | `65c18a068f1af93395fd180f8cf07d027039b13bbd39fa019064cad6208b2c0e` |
| `golden-poly-roundtrip` — as expected at 3b95bfa (RD_LAT 2) | sim 13847 | 3b95bfa → 9647c4a | pass | `20cae4b5d8a1e7cd51d2319f3fb7c895b0f4d0af0cc7b2888af24b0c5849cdb3` |
| `golden-poly-schoolbook` — as expected at 3b95bfa (RD_LAT 2) | sim 13852 | 3b95bfa → 9647c4a | pass | `8215218c605196009242d4aa9f0db3123b2c90faf0295729fb99e7a908c1751e` |
| `golden-poly-compress` — as expected at 3b95bfa (RD_LAT 2) | sim 13855 | 3b95bfa → 9647c4a | pass | `ace80f65614a07431eac0ad9c8c7ccb7fd95f22bbab50ae3ca3ff9718de111d9` |
| `golden-poly-cbd` — as expected at 3b95bfa (RD_LAT 2) | sim 13858 | 3b95bfa → 9647c4a | pass | `74dbd50bc2e19ffba0bd062d60d1f83561ab9cc91a9d24f3f8f413010a76cda0` |
| `golden-poly-sample` — as expected at 3b95bfa (RD_LAT 2) | sim 13860 | 3b95bfa → 9647c4a | pass | `ffe3e750fe81d693046e807d15ab28325dd67e7d23c0f0cc8d25cab774b5b790` |
| `poly-modaddsub` — as expected at 3b95bfa (RD_LAT 2) | sim 13862 | 3b95bfa → 9647c4a | pass | `efd5d5b370839b624ab0809c91a588ba96924b8500bc9fcd0bd36a7e667b5912` |
| `poly-modmul-0` — as expected at 3b95bfa (RD_LAT 2) | sim 13870 | 3b95bfa → 9647c4a | pass | `b44b3fdab3cc0bb1fbfee35141e33e7d216ed70ab4dd09be8578f3668940f0c7` |
| `poly-modmul-1` — as expected at 3b95bfa (RD_LAT 2) | sim 13950 | 3b95bfa → 9647c4a | pass | `8bc262e08cf073b6854681e17745f9e706e03f0d215335527589a29d85e69d33` |
| `poly-modmul-2` — as expected at 3b95bfa (RD_LAT 2) | sim 13959 | 3b95bfa → 9647c4a | pass | `2692a2ccc7c754199076bf6932f10038a890ab6488758cee09bdb6d8a93b9da2` |
| `poly-modmul-3` — as expected at 3b95bfa (RD_LAT 2) | sim 13964 | 3b95bfa → 9647c4a | pass | `af27acdf373de8c5ff955710b355640bb418ad3833d0b4c7104e488479be37ed` |
| `poly-elem-add` — as expected at 3b95bfa (RD_LAT 2) | sim 13970 | 3b95bfa → 9647c4a | pass | `56ad642007c8e23bd60243a6c87a2d3e91569888abcb274113063e709d1edc90` |
| `poly-elem-sub` — as expected at 3b95bfa (RD_LAT 2) | sim 13974 | 3b95bfa → 9647c4a | pass | `d7f2920f19267af190dcedc95339aab50a3b33969958f0e5fb544d40d180b2d9` |
| `poly-compress` — as expected at 3b95bfa (RD_LAT 2) | sim 13980 | 3b95bfa → 9647c4a | pass | `3ab65c6938bb3aa76a802a11a67d5bd8b78b9264227c0676eeda2c2df8c9bc4d` |
| `poly-decompress` — as expected at 3b95bfa (RD_LAT 2) | sim 13983 | 3b95bfa → 9647c4a | pass | `d0adf68f9059f322b0d09dec8c68801d8bf1a93e53e01af1deb5290313a6eb08` |
| `poly-cbd-bytes` — as expected at 3b95bfa (RD_LAT 2) | sim 13987 | 3b95bfa → 9647c4a | pass | `2b5f13c093f5ed199667aa32f8f900f75e30488bec9a9e6bbda295da9d58f4fa` |
| `poly-cbd-rand` — as expected at 3b95bfa (RD_LAT 2) | sim 13988 | 3b95bfa → 9647c4a | pass | `26fbf3b27346ca76d2731a3abc5fb743cdd69f1f9a7de546ed575316e5e78d1c` |
| `poly-sample-ntt-seed` — as expected at 3b95bfa (RD_LAT 2) | sim 13993 | 3b95bfa → 9647c4a | pass | `f305eaa469c94fa66b5a326b9329b4221997fef16c38890406424641afdfad88` |
| `poly-sample-ntt-stall` — as expected at 3b95bfa (RD_LAT 2) | sim 13994 | 3b95bfa → 9647c4a | pass | `5505c55a4e606099de0ff0506bcc798f651f6af172b0fa2a1db16e072b2e89fe` |
| `poly-sample-ntt-reject` — as expected at 3b95bfa (RD_LAT 2) | sim 14037 | 3b95bfa → 9647c4a | pass | `ce944182dc3f47701990fbcd243a692030e727cc273bb659c471cbb000aef622` |
| `poly-rom` — as expected at 3b95bfa (RD_LAT 2) | sim 14113 | 3b95bfa → 9647c4a | pass | `dc4bcddbb60c69e13d7aa10eab8e913450849f8d1b6d358d33c327327a54e7ef` |
| `poly-bank2` — as expected at 3b95bfa (RD_LAT 2) | sim 14117 | 3b95bfa → 9647c4a | pass | `b61eaef8cef0ef9b2908ca7cde30c33ce9d450faf7af2c1c2fe0e992e8dbc795` |
| `poly-ntt` — as expected at 3b95bfa (RD_LAT 2) | sim 14118 | 3b95bfa → 9647c4a | pass | `34e436143419a6aefa96dddcad02f8266c17d2e21ac703cff0b569a51d01d5ed` |
| `poly-intt` — as expected at 3b95bfa (RD_LAT 2) | sim 14131 | 3b95bfa → 9647c4a | pass | `3b5916e27ff1d2bbd0c0c9333672002fe391a11b6495c8d910a801e5a21c19ce` |
| `poly-ntt-roundtrip` — as expected at 3b95bfa (RD_LAT 2) | sim 14420 | 3b95bfa → 9647c4a | pass | `6d58d42be1837c24b4ea05d3ff0def70b787c5caeba7da9f3c5cce702c9f06a8` |
| `poly-basemul` — as expected at 3b95bfa (RD_LAT 2) | sim 14765 | 3b95bfa → 9647c4a | pass | `dbe3fb92f262f7a3ba0ed2b2878b1e84c164b1e405411a6131f6c39638df8b5a` |
| `poly-basemul-acc` — as expected at 3b95bfa (RD_LAT 2) | sim 14770 | 3b95bfa → 9647c4a | pass | `473560231d705bba42778d2fd49895e8db79d232afaacd766c9ed844e8cfb9f0` |
| `neg-poly-corrupt` — as expected at 3b95bfa (RD_LAT 2) | sim 14779 | 3b95bfa → 9647c4a | fail | `8ab8b2d6f1fba8286b45f12ee27373ebbd9ad2d46ddd64bdc507ad70742c3e9e` |
| `neg-poly-latency` — as expected at 3b95bfa (RD_LAT 2) | sim 14781 | 3b95bfa → 9647c4a | fail | `e39f3082d31bf021b9483eaffa644a7a6426139ad7d21d2908635327572f438a` |
| `neg-poly-ntt-corrupt` — as expected at 3b95bfa (RD_LAT 2) | sim 14785 | 3b95bfa → 9647c4a | fail | `6b5547c4dc0337cdaa7d162d264cd6fb269fd82e2acee3c3602776aa0e237cec` |
| `libero-poly-synth` — build 827 @3b95bfa: timing MET, worst slack +0.57 ns @5.0 ns; job sha 1a57333e... | build 827 | 3b95bfa → 9647c4a | pass | `4963ef4e6e47c0c9ba3e4fa55c5707b54e6173ba89d2194472f52caf5ab96515` |
| `neg-poly-corrupt` — red as designed at the PR head 3bde482 | sim 15922 | 3bde482 | fail | `fea5e2659767ed4eee6faf9bc61cbf8370672d50521626db59c3ccbb2dae0651` |
| `neg-poly-latency` — red as designed at the PR head 3bde482 | sim 15934 | 3bde482 | fail | `e9d5290bd4fed53d9971ded66f71ca2e0fe560e9624e5653fabc5578a3f42a22` |
| `neg-poly-ntt-corrupt` — red as designed at the PR head 3bde482 | sim 15935 | 3bde482 | fail | `0ad2fe79094f22b364f36e3022a1a6a224c3622e2ef2e3b28ea930644dad58ee` |
| `poly-ntt-0` — as expected at the PR head b79ea27; 280 s | sim 15977 | b79ea27 | pass | `870ec0962091146d63f8d5eb9c40b6cf1d012dc62603f7ac79dcb253af5481b1` |
| `poly-ntt-1` — as expected at the PR head b79ea27; 308 s | sim 15978 | b79ea27 | pass | `0e037f721ad1421c3da9291d053282f8055d1431c8f4eba58151a81030974347` |
| `poly-intt-0` — as expected at the PR head b79ea27; 276 s | sim 16062 | b79ea27 | pass | `721e8c30f7b90bf3d9e72d63bca85e86011fa3fc6c9082df648225ddb0a88808` |
| `poly-intt-1` — as expected at the PR head b79ea27; 325 s | sim 16066 | b79ea27 | pass | `c577cc177717fdb91d16d923395dceba0eca3ca245cc9cc9e800de199e54b002` |
| `poly-ntt-roundtrip` — as expected at the PR head b79ea27; 197 s | sim 16070 | b79ea27 | pass | `a26fdcb50ebd2671b2dd8686da6e8ad89c874e606e965b19990136d112222a1d` |
| `neg-poly-ntt-corrupt` — as expected at the PR head b79ea27; 622 s | sim 16151 | b79ea27 | fail | `e32d61af56818c091801c6aa1f5da5de82186200ded8311582aa66d5f5559ba5` |
| `neg-poly-ntt-corrupt` — red as designed with +count=3 (cases 0-2): 'ntt, case 2: coefficient 0 is 1, expected 0'; 52 s (was 622 s) | sim 16289 | 84ba02b | fail | `a414cc7f864ca0532a4089412ebd06cbc16d1b1fdda2f863b822f9f4c0503e4e` |

### Libero measurement (libero-poly-synth): timing met at 5.0 ns in build 827

Four builds, one Libero seat, one at a time. The gate is a timing verdict of `met` at 5.0 ns (200 MHz, `fpga/poly-synth/constraints/poly.sdc`). `failed` and `unknown` are not passes.

| Build | Commit | Verdict | Worst slack | Where the worst paths were | Fix (agreed by the coxswain) |
|-------|--------|---------|-------------|----------------------------|------------------------------|
| 814 | 831b464 | failed | −2.121 ns | `SsPolyElem` Compress_d product `n1 * COMP_M` (23 × 22): 3 cascaded MACCs, no output register, then the op mux | Split at bit 17 into 4 registered partial products, plus a sum stage: `ELEM_LAT` 3 → 4 (coxswain message 01MAFZPSCKF1KD7HS4EB8C5MP4) |
| 819 | 6e6f264 | failed | −0.673 ns | `SsModMul` Barrett `x * BARRETT_M` (24 × 13): 2 cascaded MACCs, no register between, in every NTT and basemul multiplier | Split at bit 17 into 2 registered partial products, plus a sum stage: `MUL_LAT` 4 → 5 (coxswain message 01MAG26Z78HMR9DK2T5G7KYTGG) |
| 821 | 8ffc72a | failed | −0.456 ns | LSRAM read data (RAM1K20 `A_CLK`, unregistered) → `SsPolyElem` stage 1 | Plan decision 11: `RD_LAT` 1 → 2, the RAM blocks' output pipeline register (coxswain message 01MAGCNG4D1H268S51VYXW7Q6S) |
| **827** | **3b95bfa** | **met** | **+0.57 ns** | `SsNttCtrl`'s public layer register → butterfly operand mux → MACC (control, not data); about 226 MHz | — |

bitstream.job sha256 for build 827: `1a57333ed80e9d61e60ad945adf31bf43fd73079bdb4e341674690e1862cec5d`.

**Why the published latencies moved.** Each fix adds one register stage to a path the measurement showed too long, and each constant is derived in `ssPolyPkg`. Every unit stays constant-time: the change is register stages only, and no control flow depends on data.

| Constant | 3.A / design 1629 | Now | Cause |
|----------|-------------------|-----|-------|
| `RD_LAT` | 1 | 2 | build 821 |
| `MUL_LAT` | 4 | 5 | build 819 |
| `ELEM_LAT` | 3 | 4 | build 814 |
| `BF_LAT` (now `MUL_LAT + 2`) | 6 (plan 3.B) | 7 | `MUL_LAT` |
| `BM_LAT` (`2 * MUL_LAT + 2`) | 10 (plan 3.B) | 12 | `MUL_LAT` |
| `ELEM_CYCLES` | 133 | **135** | `ELEM_LAT`, `RD_LAT` |
| `BM_CYCLES` | 140 (plan 3.B) | **143** | `MUL_LAT`, `RD_LAT` |
| `NTT_LAYER` | 71 | 73 | `BF_LAT`, `RD_LAT` |
| `NTT_CYCLES` | 498 (design 1629) | **512** (+2.8 %) | `NTT_LAYER` |
| `CBD_CYCLES` | 131 | 131 | unchanged: CBD only writes a bank |
| SampleNTT | groups + 3 | groups + 3 | unchanged: SampleNTT only writes a bank |

ss 5's engine schedule reads these.

**Utilisation, build 827** (synthesis per-instance report `synthesis/synlog/report/SsPolySynthTop_fpga_mapper_hier_area_report.xml`, and Libero's `SsPolySynthTop_compile_netlist_resources.rpt`). "Units" is the sum of SsNttCore, SsPolyBasemul, SsPolyElem, SsPolyCbd and SsPolySampleNtt. Every MACC belongs to a unit, so the units also own the MACC interface logic (1,656 LUT/DFF).

| Resource | Budget (one set of units) | Units only | Whole top | Device total | Within 25 %? |
|----------|---------------------------|------------|-----------|--------------|--------------|
| 4LUT | ≤ 8,000 | 4,870 (3,214 + 1,656 MACC interface) | 5,358 | 299,544 | yes |
| DFF | ≤ 8,000 | 3,705 (2,049 + 1,656) | 4,148 | 299,544 | yes |
| Math blocks | ≤ 36 | **46** (NTT 16, basemul 20, elem 10) | 46 | 924 | **no, 28 % over (budget finding below)** |
| uSRAM | ≤ 4 | 0 | 8 (the two `SsPolyBank2`s, X and Y; banks are budgeted separately) | 2,772 | yes |
| LSRAM | 9 planned | — | 5 (basemul F, G, A; elem F, G) | 952 | — |

X and Y were planned as 4 LSRAM. Libero put their 64-word halves in uSRAM (8 blocks), so the top uses 5 LSRAM, not 9.

**Design-1629 budget finding: Math blocks, 46 against ≤ 36.** The coxswain accepted the measured figure (option a; message 01MAFZPSCKF1KD7HS4EB8C5MP4). Each `SsModMul` maps to 4 MACC_PA (the product, plus the Barrett step's partial products and t·q), not the 1–2 the budget assumed. The count stayed at 46 through builds 814, 819, 821 and 827: the split products each fit one MACC, so the fixes added registers, not blocks. 46 is 5 % of the device's 924. **This is an input to ss 7's engine-count sizing.** A reduction rework of `SsModMul` is out of scope for 3.B, and would need a design of its own.

### The final pr set

| Check | Runs | Commit | Result |
|-------|------|--------|--------|
| *final* full `pr` set after the rebase: `CI_CLAIM_WAIT=3600 CI_WAIT=60m ci/run --set pr` | sims 14901–15888 (41), lint 15889, host 15890–15892 | 3bde482 | `set 'pr': 45 job(s) passed` |
| the three poly negatives at the same head | sims 15922, 15934, 15935 | 3bde482 | each failed as designed |
| `poly-ntt` and `poly-intt` sharded (plan decision 12: 657 s and 596 s in that set, over 8 minutes) | sims 15977, 15978, 16062, 16066 (280, 308, 276, 325 s); `poly-ntt-roundtrip` 16070; `neg-poly-ntt-corrupt` 16151 (failed as designed) | b79ea27 | as expected |

At b79ea27 the `pr` set is 47 jobs: the 45 above, minus `poly-ntt` and `poly-intt`, plus their four shards. Between them the shards cover the same 1258 cases each.

### The `poly-synth` App (Task 11)

Registered on the coxswain's go with `suya app add poly-synth --project 360 --device splash --path fpga/poly-synth --slug poly-synth`, then `suya app set ... --top SsPolySynthTop`. `suya app show poly-synth --project 360` (2026-12-23):

```json
{
  "id": "1435",
  "project_id": "360",
  "name": "poly-synth",
  "slug": "poly-synth",
  "path": "fpga/poly-synth",
  "device_row_id": "192",
  "ecosystem": "",
  "default_sim": "",
  "is_default": false,
  "arch": "fpga",
  "build_top": "SsPolySynthTop"
}
```

**Required checks (after PR #34 merged as f2fba4c, 2026-12-23, on the coxswain's go).** From `main` f2fba4c:
- `ci/protect --check` exited 1. The drift was exactly the 9 new `pr` jobs, all additions: `poly-rom`, `poly-bank2`, `poly-ntt-{0,1}`, `poly-intt-{0,1}`, `poly-ntt-roundtrip`, `poly-basemul` and `poly-basemul-acc`.
- `ci/protect` printed "updated ruleset 30237390" and exited 0.
- `ci/protect --check` printed "ruleset 30237390 matches the pr set" and exited 0.

PR #34 was squash-merged, so the branch's own commits (the `→` commits above) are kept reachable by the tag `evidence/ss-3b-final` (00551e7, the merged head).

The ruleset now requires 47 checks. Its bypass actors are `[]` before and after, as PR #31 left them.

## ss 3.C.0 results

The golden polynomial trace, replayed into every ss 3 unit (design 1629; plan 1662, Tasks 1–8). It isn't KAT-green yet. That needs plan 3.C's Phase 7, the UVM replay of every traced op of all the NIST cases, which waits on ss 1.B's UVM env (RyuSim 2.4.1, RyuSimAlt #889).

**What it is:**
- While armed, `ss_golden_ptrace_*` records every building-block call one ML-KEM-768 call makes: NTT, INTT, base multiplication (plain and accumulating), add, sub, Compress_d, Decompress_d, CBD and SampleNTT. Each record holds the call's inputs, its golden output, and for the samplers the bytes they read.
- `golden-poly-trace` checks every record against a fresh call of the same entry point. It also checks every call's record counts against FIPS 203 Algorithms 13–18, and that decaps returns encaps' K while the tampered decaps does not.
- `poly-trace-*` feeds each unit every record of its kind from 8 random keygen → encaps → decaps → tampered-decaps chains, through the unit bench's existing `one()`. So every replayed op gets the value, range and exact-latency checks a unit test gets.
- The chains come from the bench's `$urandom` stream, which `ci/run` seeds with 1 by default. So every run replays the same 8 chains (20 for `golden-poly-trace`). `CI_SEED=<n> ci/run <job>` draws different chains, and the seed is printed in the `TB_START`/`TB_RESULT` lines.

The model refactor behind the trace touched compress, decompress and Decrypt's subtraction (which became helpers) and the accumulates (which became `mul_acc`). It changed no arithmetic. All ten `golden-kat-*`/`golden-poly-*` jobs re-ran with identical check counts (53, 103, 70, 23, 23; 202, 21, 4, 6, 204).

Every sim run is RyuSim 2.4.0-8545bd4 on runner-home1 through `ci/run`, one at a time (`CI_CLAIM_WAIT=3600 CI_WAIT=60m`). **Commit** is the uploaded HEAD before the rebase onto 56ed000. Those commits stay reachable by the tag `evidence/ss-3c0-pre-rebase-1` (1512aca).

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `golden-poly-trace` — red: SS_PT_*/ss_golden_ptrace_* undeclared | sim 16677 | 979f51f | fail | `46f1896b31084ec244f83fb260a611537e5671544aaeb4b3f1a7a09efaa61e1e` |
| `golden-poly-trace` — green checks=9161 | sim 16681 | f286dfc | pass | `9cbea87f91bfd513062d909176bd81dd5120f3b932d1e198c74048f124c1c124` |
| `golden-kat-keygen` — re-proven, checks unchanged | sim 16682 | f286dfc | pass | `15cf9e93dae4680de922b43b22014eb763434bc02a4c672d98c11226df79d354` |
| `golden-kat-encaps` — re-proven, checks unchanged | sim 16686 | f286dfc | pass | `1d9bfef147f12f6a63d4f4c77f228c033ebb8eae81bbb88bc8c9d009e907da38` |
| `golden-kat-decaps` — re-proven, checks unchanged | sim 16687 | f286dfc | pass | `24747609bb286e0429ddb8d0859a285a8ecae3c0e8d4cbfb61654c9128f6376b` |
| `golden-kat-ekcheck` — re-proven, checks unchanged | sim 16688 | f286dfc | pass | `fcd51179ce0d89e152605eb659337a5e04618640c961b131a646640e7c52fc4c` |
| `golden-kat-dkcheck` — re-proven, checks unchanged | sim 16689 | f286dfc | pass | `b8faba08846f232dace47a9ed17bb753558714c50fa8e0cf3f1a2b1880694e9e` |
| `golden-poly-roundtrip` — re-proven, checks unchanged | sim 16690 | f286dfc | pass | `250b234282ff30160b60964b84347c0ab859efa7118588d6b44a7cd4cfb3af23` |
| `golden-poly-schoolbook` — re-proven, checks unchanged | sim 16691 | f286dfc | pass | `8fac6b9bdb4a5513cf979238bdbd2a7e89db1a59c50b7671cf21278bd7260017` |
| `golden-poly-compress` — re-proven, checks unchanged | sim 16692 | f286dfc | pass | `615c5709065e689e45d5d7fc321c3ebe9abb5a8f96ae9dd2cb5ce0d420cb6c8c` |
| `golden-poly-cbd` — re-proven, checks unchanged | sim 16694 | f286dfc | pass | `dc6a47b8a4e2d81fbf8211f6b8988ec92c33f9e19ab7635df4fc0cde43941340` |
| `golden-poly-sample` — re-proven, checks unchanged | sim 16697 | f286dfc | pass | `113a635cb1e3eeeb5bf741e191a219cd4eb57c1dab69abfbd88a5c9c81e1292c` |
| `neg-golden-poly-trace` — red as designed: 1 CHECK FAILED, chain 0 keygen op 5 | sim 16698 | ba51b60 | fail | `fe0dc1f9fc04cf332206dd72a42bc8389e7f3a7a0780442f5f80351858c5c854` |
| `poly-trace-ntt` — compile fail: my plan-extraction script pasted the wrong snippet into ss_poly_ntt_tb (not a RyuSim issue) | sim 16699 | 89c7bea | fail | `c263652aa33fc002a8df2fb08b61f67ea8e6459e43762248e9cf88302fd1bf4f` |
| `poly-trace-intt` — same compile fail, same cause | sim 16700 | 89c7bea | fail | `ee37b776f6f6248ce48023be05bee8ea4d3f473ca7efabedcea75f7510c73af6` |
| `poly-trace-ntt` — green checks=851, 168 NTTs | sim 16701 | 01150d2 | pass | `c0fc44d950f6ef8bab72b71387d5926258ce733e4680e33deca3e448c8b93329` |
| `poly-trace-intt` — green checks=571, 112 INTTs | sim 16705 | 01150d2 | pass | `1bc7f6dac4fcaa3321b78fb2cc61d0ef42b998f3e4e2b21a8f370cff97de5034` |
| `poly-trace-basemul` — green checks=3275, 816 ops | sim 16706 | f6ef931 | pass | `0d5663655d46575804858384c2c4703ddfbadd5a3860858f8539d481aa35bf62` |
| `poly-trace-elem` — green checks=2987, 744 ops | sim 16707 | f6ef931 | pass | `b4bfaf9eeb8f702329ff5ad87935ae2a9251b939f07d3f55e61fd1f96edd0f13` |
| `poly-trace-cbd` — green checks=1091, 216 CBDs | sim 16740 | 8899eb8 | pass | `fa72fd9a5576ff67d5c765020bb1c6a08a57ec6e910a49b8c2ada6867ef456b7` |
| `poly-trace-sample-ntt` — green checks=2027, 288 SampleNTTs | sim 16810 | 8899eb8 | pass | `e579a51c4f1b4368bd6f10c41a6012056b1baaac22b4bda4f85926063262183c` |
| `neg-poly-trace-corrupt` — red as designed: 1 CHECK FAILED, chain 0 keygen op 16 (2nd NTT) | sim 16811 | 1512aca | fail | `0b785ae7f1081787c977921f89e492a2ab9da586a37088aa7ffc25453f6da2c3` |

**The two compile failures (sims 16699, 16700) were my mistake, not a tool's.** The script I used to copy plan text into files pasted the header-comment snippet where `t_trace` belonged. Commit 01150d2 put the task there. No RyuSim or Subaya issue came up in 3.C.0.

**Replay run times** (`duration_seconds`, alone on the runner): ntt 118, intt 97, basemul 150, elem 101, cbd 48, sample-ntt 54. None is near the 8-minute line, so none is sharded (plan 1662 decision 6). In the full set below the slowest jobs were still the 3.B NTT shards, at 312 s and 311 s.

**Sets (lean CI, PR #38).** The 7 new jobs are in `nightly`, and `poly-rom` stays the poly smoke. The two new negatives are in `manual` with the rest of `ci/jobs.negative.toml`. No `ci/protect` step is needed: the `pr` set is unchanged.

**Watchdogs:** `ss_poly_basemul_tb` 500k → 1M cycles and `ss_poly_elem_tb` 200k → 1M, because 816 and 744 replayed ops are about 430k and 390k cycles. A watchdog is a hang stop, not a check.

### The full set and the final runs

The 7 jobs were `pr` jobs when this branch was cut, so the whole suite ran as one `pr` set before lean CI landed. After the rebase onto lean CI (35b0f72), the final head ran the 10-job `pr` set, the 7 new `nightly` jobs and the three poly negatives. The pre-rebase commits are kept by the tags `evidence/ss-3c0-pre-rebase-1` (1512aca) and `-2` (250976f).

| Check | Runs | Commit | Result |
|-------|------|--------|--------|
| full suite as the `pr` set, before lean CI: `CI_CLAIM_WAIT=3600 CI_WAIT=60m ci/run --set pr` | sims 16812–17759 (50), lint 17760, host 17761–17763 | 1512aca | `set 'pr': 54 job(s) passed` |
| the three poly negatives at the same head | sims 17764, 17765, 17766 | 1512aca | each failed as designed (`neg-golden-poly-trace`, `neg-poly-trace-corrupt`, `neg-poly-ntt-corrupt`) |
| the lean `pr` set at the final head: `ci/run --set pr` | sims 18076, 18079, 18083, 18085, 18089, 18091, lint 18095, host 18096, 18098, 18099 | 0643b14 | `set 'pr': 10 job(s) passed` |

The 7 new `nightly` jobs and the three poly negatives at the final head, each with `ci/run <job>`. Check counts are as before the rebase:

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `golden-poly-trace` — final head | sim 18102 | 0643b14 | pass | `f2172a956e44b38c0e5b49bfa7afb13e2b9eaf29f199a66e94a6ab1171782e33` |
| `poly-trace-ntt` — final head | sim 19252 | 0643b14 | pass | `66c3f08d2ff66893e257f0f4a8cf073ec4bd0826214743a117024c999e7a3908` |
| `poly-trace-intt` — final head | sim 19263 | 0643b14 | pass | `f0e9a5e1d281725cfcd24f67c74a3809b9283d2d0374f2053857b3d921026c0d` |
| `poly-trace-basemul` — final head | sim 19265 | 0643b14 | pass | `8b5aa9e70d3ce5514097d4bb47a8dd6a3b6a74ad3912f60827a0a568cf5cbd62` |
| `poly-trace-elem` — final head | sim 19266 | 0643b14 | pass | `faa2f241cc6f044ff53a7717e96ebf970b77d53ac01f637cf8a162c7a403af1b` |
| `poly-trace-cbd` — final head | sim 19268 | 0643b14 | pass | `212bbf9e0a2bfa43ddf292a4d6d6942022eb167fdc0292ca119e83eccde2f68b` |
| `poly-trace-sample-ntt` — final head | sim 19270 | 0643b14 | pass | `866b403d51caf0534228418c8c901956e24ff14ce6439780d05da3941728fbc3` |
| `neg-golden-poly-trace` — final head | sim 19273 | 0643b14 | failed as designed | `d537ddabde7c5bd86bada30b94c151822c8d9f960ba5c785ae774a8d9469857d` |
| `neg-poly-trace-corrupt` — final head | sim 19285 | 0643b14 | failed as designed | `44c75fd51b54681edf7c013fcdd60f84ae156977ee4ef4a8013d1f7d79b2f339` |
| `neg-poly-ntt-corrupt` — final head | sim 19286 | 0643b14 | failed as designed | `a158d7aa638b2ba43f2177f7754509ac1adab4ca71b6218ff7345bb52f5fb8f8` |

## ss 3.C results

The ss 3 polynomial units are **KAT-green**: every polynomial operation of every NIST ACVP ML-KEM-768 keygen (25), encaps (50) and decaps (52) case is replayed into the unit that does it, under UVM on RyuSim, and checked against the golden model (design 1629; plan 1662, Tasks 9–16). Each decaps case is also run with one ciphertext bit flipped (bit `(37·tcId + 11) mod 8704`), so the implicit-rejection path is covered too. 3.C.0 above built the trace; this is its UVM replay over the NIST cases. No RTL changed in 3.C, so **Libero build 827 is final** ("ss 3.B results").

**How it works.** For each NIST case, `ss_poly_nist_test` runs the golden model with the polynomial trace armed and checks the golden result against NIST (keygen: ek and dk; encaps: c and K; decaps: K, and the tampered decaps must not return K). Each traced op then becomes a job for one of five agents, one per unit, on one bench top, `verif/poly/uvm/ss_poly_uvm_tb.sv`. Every unit sits behind its own `ss_poly_unit_if`. The driver loads the operands, starts the op and reads the result back, and two monitors (request and response) feed that unit's scoreboard. Every op gets six counted checks:
- `POLY_WIRE`: the operands on the wire are the ones sent;
- `POLY_TRACE`: the trace record still matches a fresh golden call (`ss_poly_tb_pkg::ptrace_expect`);
- `POLY_MISMATCH`: the DUT result against the traced golden result, naming the first differing coefficient;
- `POLY_RANGE`: every output coefficient is in range;
- `POLY_WRITES`: the unit made exactly the bank writes the op needs: NTT/INTT 256 write cycles to the result bank and 192 to the source bank (the in-place layers 0–6; the twiddles are in ROM), every other op 128 to the result bank;
- `POLY_LATENCY`: the op's cycles against the unit's fixed latency.

The cycles also go to ss 1.B's shared `ss_kat_latency_check` per op kind, so every kind must take one latency across all its ops (constant time). The tampered decaps shares its kind's latency check. SampleNTT's latency excludes its `used/3` cycles of reading public seed bytes, since how many bytes rejection sampling reads depends on the public ρ, not on a secret.

**What it measured** (the whole NIST set, sims 23332–23512 at cf78c49):

| Unit, op kinds | Ops | Latency (cycles) | Checks |
|---|---|---|---|
| NTT | 924 | 512 | 5727 |
| INTT | 720 | 512 | 4503 |
| basemul (plain) | 2385 | 143 | 14493 |
| basemul (accumulating) | 2385 | 143 | 14493 |
| elem: add | 3155 | 135 | 19113 |
| elem: sub, Compress_d and Decompress_d for d = 1, 4, 10 | 1394 | 135 (all 7 kinds) | 8553 |
| CBD (η = 2) | 1228 | 131 | 7551 |
| SampleNTT | 1611 | 3 + `used/3` | 9849 |

Every op kind took exactly one latency. Checks per job = 6 · ops + 127 golden-vs-NIST checks + 52 tampered-decaps checks + 3 case counts + one per latency kind. Since the shards were added (deeecc5, `evidence/ss-3c-t14-shards`), every run also has one ran-a-case check, so the final-head whole-set jobs read one more (cbd 7552, sample-ntt 9850).

**Shards.** Five of the per-family jobs ran over the 8-minute limit as whole sets (ntt 756 s, intt 594 s, basemul 791 s, basemul-acc 832 s, elem-add 1039 s), and elem came within 5 s of it (475 s). Splitting by vector file would not do, because decaps carries about two thirds of the ops. So `ss_poly_nist_test` takes `+kat_shards=<n> +kat_shard=<k>` and runs the cases whose index, counted across the three files, is k mod n. The shards cover the set with no gap and no overlap. Every shard still checks every file's case count, and fails if it ran no case. The shard sums prove it: each family's shards add up to exactly its whole-set count plus the repeated per-run checks, (3 + kinds) · (n − 1) + n:

| Family | Whole set | Shards | Sum |
|---|---|---|---|
| ntt | 5727 | 2885 + 2848 | 5733 = 5727 + 4 + 2 |
| intt | 4503 | 2255 + 2254 | 4509 = 4503 + 4 + 2 |
| basemul | 14493 | 7277 + 7222 | 14499 = 14493 + 4 + 2 |
| basemul-acc | 14493 | 4944 + 4780 + 4780 | 14504 = 14493 + 8 + 3 |
| elem-add | 19113 | 6504 + 6310 + 6310 | 19124 = 19113 + 8 + 3 |
| elem (7 kinds) | 8553 | 4283 + 4282 | 8565 = 8553 + 10 + 2 |

**Random chains.** `poly-uvm-rand` replays 2 random keygen → encaps → decaps → tampered-decaps chains through the same env, `checks=3532` (586 ops · 6 + 2 chain checks + 14 latency kinds).

**Negatives** (`manual`, in `ci/jobs.negative.toml`):
- `neg-poly-uvm-flip`: `+poly_flip=2` flips bit 0 of the third NTT result in the response monitor. The scoreboard reports `POLY_MISMATCH` on NIST keygen tcId=26 op 17.
- `neg-poly-uvm-leak`: `+poly_leak=2` adds a cycle to that op. `POLY_LATENCY` reports 513 against 512, and the shared check reports two ntt latencies.
- `neg-poly-trace-{basemul,cbd,sample-ntt}-corrupt`: the PR #40 reviewer's nit 3. Each plain trace bench fails at the op whose expected value `+corrupt=2` flipped, as `neg-poly-trace-corrupt` already showed for the NTT.

**Sets (lean CI).** All 17 `poly-uvm-*` jobs are `nightly`, and `poly-rom` stays the poly smoke. Promoting UVM poly jobs to `pr` is stage ss VR's (plan Task 17, deferred).

**Run time.** A UVM poly job's first build after a source change compiles cold, about 13–19 minutes, before the test runs (sims 23287, 23517, 23574, 23746). Builds after that hit the cache, and every warm shard ran 242–396 s. The cold builds recurred on two first shards whose sources had not changed. That looks like runner-home1's object cache, and it went to the subaya-platform coxswain as a finding. It doesn't affect the results.

**Commits.** The roadmap merge squashes the branch, so every cited commit is tagged: cf78c49 `evidence/ss-3c-t14-whole`, deeecc5 `evidence/ss-3c-t14-shards` and `evidence/ss-3c-pre-rebase-1` (the head before the rebase onto d1fc08f), 00fef83 `evidence/ss-3c-ssrun` and ad1293b `evidence/ss-3c-t15`. The final head's tag is in the table at the end. Every run is RyuSim 2.4.1-44e4a2d on runner-home1 through `ci/run`, one at a time.

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `kat-uvm-lat-unit`, `record_kind` re-proven before any 3.C change | sim 23281 | fdc2552 | pass, `checks=4` | `0f2bbfdbe34c4f049b2200f602e030b3a8667cbc48425ba849dc45795ace033a` |
| `golden-poly-trace`, after the `ptrace_expect` refactor | sim 23282 | 9b100e7 | pass, `checks=9161` (unchanged) | `efc237c798a7477c4b5fe89f9f5732524c6dffa882abf39a854893121ae563c7` |
| `neg-golden-poly-trace`, same refactor | sim 23283 | 9b100e7 | failed as designed, chain 0 keygen op 5 | `13d8dab21a26c938b98824f32660574bf427b338fed678b08b667c0e229e169d` |
| `poly-uvm-rand`, red first: the bench top not yet in HEAD | (refused by `ci/run`) | e1bbdb1 | red as planned, nothing compiled | — |
| `poly-uvm-rand`, compile fail, ours: the scoreboard's `check()` and the driver's `run()` overrode `uvm_component`'s legacy virtual `check()`/`run()` with other arguments | sim 23285 | 5c43df2 | fail (`VirtualArgCountMismatch`), fixed by the rename in cf78c49 | not kept |
| `poly-uvm-rand` | sim 23329 | cf78c49 | pass, `checks=3532` | `c00ed2189ea0e018bb03fceb5fa5be5df26106318877a64e5d70d42e94462421` |
| `poly-uvm-ntt-nist`, whole set, 756 s | sim 23332 | cf78c49 | pass, `checks=5727` | `808f3fcf9c1ebf549ad62a912e49fcf27a3f060196638b390a278a324f043af8` |
| `poly-uvm-intt-nist`, whole set, 594 s | sim 23342 | cf78c49 | pass, `checks=4503` | `9379f453b2a8a1930f7bc40a38117aa83c3d54a742766888222f6d41c27fd638` |
| `poly-uvm-basemul-nist`, whole set, 791 s | sim 23372 | cf78c49 | pass, `checks=14493` | `0fce816452a4958c4fa6242994e236f6df7c8847057aa2d1db0efb4978141cb4` |
| `poly-uvm-basemul-acc-nist`, whole set, 832 s | sim 23463 | cf78c49 | pass, `checks=14493` | `8d0eb69013da530b059b49afb083f989abac265e9c7c10de46e8288d54a93fa3` |
| `poly-uvm-elem-add-nist`, whole set, 1039 s | sim 23469 | cf78c49 | pass, `checks=19113` | `dde0f6a4149374ac7e7640c4df6303c654b0dfaad38d5a835653e02d281794d6` |
| `poly-uvm-elem-nist`, whole set, 434 s | sim 23488 | cf78c49 | pass, `checks=8553` | `f6b00803a2b0bc96b1512d0811e1a80ca3f6495778fa25aaca98ab5aab35b161` |
| `poly-uvm-cbd-nist`, whole set, 260 s | sim 23511 | cf78c49 | pass, `checks=7551` | `3f325b4c3869c17fd8a7fe6d77e37d6c0ff5e7c4c2fe55082ca45f8f2fdd869b` |
| `poly-uvm-sample-ntt-nist`, whole set, 381 s | sim 23512 | cf78c49 | pass, `checks=9849` | `ce3e0c4e7a9c3167f9186ec34fc74a9eea57f4dc46ace5e88d981efe6a7a92a2` |
| `poly-uvm-ntt-nist-s0` | sim 23517 | deeecc5 | pass, `checks=2885` | `fbac35af6e5529f745ec097f1e6692cecbddc41d82fc640cfd8a8d699ffa47e7` |
| `poly-uvm-ntt-nist-s1` | sim 23556 | deeecc5 | pass, `checks=2848` | `1c646e4d326552dd4d40dc3133ec55361a6309f3d1bfee5a4f3d4ebdbd0246a9` |
| `poly-uvm-intt-nist-s0` | sim 23574 | deeecc5 | pass, `checks=2255` | `314026a52106af36540403ee10eb70aed2e4715c386a89b558f58d25cea486e3` |
| `poly-uvm-intt-nist-s1` | sim 23648 | deeecc5 | pass, `checks=2254` | `a7b657e964843f6a3d20436a6cd2996a2ad40d77eefb3dab53aa2341dc7004ec` |
| `poly-uvm-basemul-nist-s0` | sim 23666 | deeecc5 | pass, `checks=7277` | `2ee64201510f70d9ba4542d08548c85dced66f1bee31b9e69640a1a714e4f57c` |
| `poly-uvm-basemul-nist-s1` | sim 23673 | deeecc5 | pass, `checks=7222` | `2dbd864542a0fa72546bd8cf39d90b2f39be07a4135d03ac2f453e0e7f70394b` |
| `poly-uvm-basemul-acc-nist-s0` | sim 23698 | deeecc5 | pass, `checks=4944` | `b68049adce8b9c378eb51736607e7ed7b42604fb98359398dc9c8b5bace9fd10` |
| `poly-uvm-basemul-acc-nist-s1` | sim 23717 | deeecc5 | pass, `checks=4780` | `224ed22793736daf5bef6a845dedc1463d3fe8632a8635a9a73221a110133d92` |
| `poly-uvm-basemul-acc-nist-s2` | sim 23742 | deeecc5 | pass, `checks=4780` | `63666b1803956a49b4e3bfd61c18bf022064b91d275d3602166128e32b5a4df1` |
| `poly-uvm-elem-add-nist-s0` | sim 23743 | deeecc5 | pass, `checks=6504` | `aed92c0dfa4193e57c3e11a8b28b838d9e8aa217a244bc5512effc6ae19c27d3` |
| `poly-uvm-elem-add-nist-s1` | sim 23744 | deeecc5 | pass, `checks=6310` | `45db37929286352bdbcc890e0d99e73103983ffa7197e7d19baf4a7efb44448a` |
| `poly-uvm-elem-add-nist-s2` | sim 23745 | deeecc5 | pass, `checks=6310` | `10e74d655ea3e960513bb3949504c17a20ac5f7444d81f8afd617bf51a1a57f7` |
| all 16 poly UVM jobs after the rebase onto d1fc08f and the switch to `ss_uvm_pkg::ss_run()` (PR #53) | sims 23746–23830 | 00fef83 | 16 pass, check counts unchanged (elem, cbd and sample-ntt +1: the shard's ran-a-case check) | superseded by the final head's runs below; the PR lists each sha256 |
| `neg-poly-uvm-flip` | sim 23831 | ad1293b | failed as designed: `POLY_MISMATCH`, keygen tcId=26 op 17 | `b77e22289179b8bdc967ff14b287e89729103d93fd75f25e434af9e7d1982421` |
| `neg-poly-uvm-leak` | sim 23832 | ad1293b | failed as designed: `errors=2`, 513 against 512 cycles | `d9ad5ddd370aa2c4c8bc99e7e93217dbc3e98127965065ce6924a8fe0f468375` |
| `neg-poly-trace-basemul-corrupt` | sim 23833 | ad1293b | failed as designed: chain 0 keygen op 22 | `de0b9609ac9be1e18644e321e3a2540448411fc7bb639ac482f37fb6089032a1` |
| `neg-poly-trace-cbd-corrupt` | sim 23834 | ad1293b | failed as designed: chain 0 keygen op 10 | `cb62e47941d89d0916a95d61b5996ebe41a263243f85540c6a26240d54d4c9c3` |
| `neg-poly-trace-sample-ntt-corrupt` | sim 23835 | ad1293b | failed as designed: chain 0 keygen op 1 | `703f8be919c954fc0538c30d1a95e23a0de1c8029559bb8c8f382c452384f3fd` |
| `poly-uvm-elem-nist-s0` | sim 23836 | ad1293b | pass, `checks=4283` | `82371cae6e7ad6b9c34ba4b4a78fc199f9e007599b078cbb8a3e6146df07e0a2` |
| `poly-uvm-elem-nist-s1` | sim 23849 | ad1293b | pass, `checks=4282` | `0849c859646449785c830b90ffbaf5f9fac8831d45fd5ebb570c24b11ca2bade` |


### The final head

Every run below is at 235f55f (tag `evidence/ss-3c-final`), the last commit with code or jobs in it. The commit after it only adds this table. Check counts equal the earlier runs above, and every job ran under the 8-minute limit (longest: `poly-uvm-ntt-nist-s0`, 424 s, with no cold build this time).

| Check | Runs | Result |
|---|---|---|
| the lean `pr` set: `CI_CLAIM_WAIT=3600 CI_WAIT=60m ci/run --set pr` | sims 23862–23868, lint 23870, host 23872, 23874, 23876 | `set 'pr': 11 job(s) passed` |

| Check | Run | Result | Log sha256 |
|---|---|---|---|
| `golden-poly-trace` | sim 23878 | pass, `checks=9161` | `3cf2decb8f25f76186e6458c321c27e80144176465874561642a41e5e0d2c762` |
| `kat-uvm-lat-unit` | sim 23880 | pass, `checks=4` | `87f7a25ab61a169d30a56f7417256b8829ade54a0c2b5ce8792b38049de662ed` |
| `poly-uvm-rand` | sim 23881 | pass, `checks=3532` | `454c9cadff7f33fae3c57b3cf21eb86dc9c9da168e629e94fef2b39f68b2efc1` |
| `poly-uvm-ntt-nist-s0` | sim 23882 | pass, `checks=2885` | `d3e6b16044734dcf422fbac9502a3156e73dc5c479e3de1aa5b3000c176a7642` |
| `poly-uvm-ntt-nist-s1` | sim 23883 | pass, `checks=2848` | `3f6277fb5414e87e68bf40635628b51c396cf2d9f5108ad615411a85c7f7fed7` |
| `poly-uvm-intt-nist-s0` | sim 23884 | pass, `checks=2255` | `c9fe422376804b84ac1eba23cbde556e5a79b1c134e5e44868484c1b94af4752` |
| `poly-uvm-intt-nist-s1` | sim 23888 | pass, `checks=2254` | `012530350f73f892f3bef3a3d59283e0f49e57c431cdf1a6ef8fb6602d11769a` |
| `poly-uvm-basemul-nist-s0` | sim 23891 | pass, `checks=7277` | `14afbd8acbb73dc160b98cf9056b926aaea33c1e912f72fd9c1fe624bffa39e9` |
| `poly-uvm-basemul-nist-s1` | sim 23892 | pass, `checks=7222` | `638ca1de3776cb2ef592a34202b8e77a1419856f5988fa1a56fabe27d0f5d41e` |
| `poly-uvm-basemul-acc-nist-s0` | sim 23893 | pass, `checks=4944` | `349074e8e9c608154e3316d245c2757e920de6cea6be7aae9760f72feaafceef` |
| `poly-uvm-basemul-acc-nist-s1` | sim 23894 | pass, `checks=4780` | `648c4b0f2a044de30bc391cd290b208900d3c8389d1374b33842c107d8cf66c1` |
| `poly-uvm-basemul-acc-nist-s2` | sim 23895 | pass, `checks=4780` | `f6f321ecf468f664cfb1055df02fd9bad706a34869ffb072b6fd1bf3115bf699` |
| `poly-uvm-elem-add-nist-s0` | sim 23896 | pass, `checks=6504` | `b59ab8041f1ca66654226a2f8081a8a43e636dcc70a38db35bdbeabdf1000941` |
| `poly-uvm-elem-add-nist-s1` | sim 23897 | pass, `checks=6310` | `3bd904b164eabc1c60d15a11bf01aa7552ec75dab9adfa3d36465addbcf1a7f5` |
| `poly-uvm-elem-add-nist-s2` | sim 23899 | pass, `checks=6310` | `a56e481a4cc6b53f46f35d60c38694c3f546d53676f0673082ff51ad528b1093` |
| `poly-uvm-elem-nist-s0` | sim 23911 | pass, `checks=4283` | `38784ad19651a2a41d1aa184c5222a171a05df8602c17c0c8770d2f0193a4e02` |
| `poly-uvm-elem-nist-s1` | sim 23921 | pass, `checks=4282` | `975c3850bb9c7e0021ed649df82afc37a99121e4e27722f93c34c0dd714870a5` |
| `poly-uvm-cbd-nist` | sim 23936 | pass, `checks=7552` | `d067d86b771357033c6533816c92d42788fb441823c23eed5a550b581cbab1c0` |
| `poly-uvm-sample-ntt-nist` | sim 23937 | pass, `checks=9850` | `062936c8755b1d4d9dd91622b5a8d8cd38a2df52fd1cf509e2e77d4cdb8014af` |
| `neg-golden-poly-trace` | sim 23964 | failed as designed, `checks=459 errors=1` | `f7f7fb2b9d2531b36731ba5244297cf84b332ce92cb24662c1bdcbe39504a54c` |
| `neg-poly-uvm-flip` | sim 23965 | failed as designed, `checks=928 errors=1` | `bba43ea8458aaa10c7f81ffc4a0ca0a3a8e4a40df25ef2c01c3eff2c19a04f92` |
| `neg-poly-uvm-leak` | sim 23966 | failed as designed, `checks=928 errors=2` | `9d61a539b5c0f129ef6475ba4967ce45084c643c5f58a789dbbbdbbf70b4743e` |
| `neg-poly-trace-basemul-corrupt` | sim 23979 | failed as designed, `checks=412 errors=1` | `a5580f774e688e420f492eaddf656f1b1bcce0a026795e6563de771d54e6ccd8` |
| `neg-poly-trace-cbd-corrupt` | sim 23980 | failed as designed, `checks=139 errors=1` | `807ca13ae750486dd9f0c8a0ff34ac2701d099f2e38262bf965ec6fa57544702` |
| `neg-poly-trace-sample-ntt-corrupt` | sim 23981 | failed as designed, `checks=256 errors=1` | `8f4a70f5a602c0e9427866bb293665b735c4784b06de41b30305c75a67a281b2` |

## ss 4.A.0 results

The scatter-gather DMA (design 1670, plan 1672 Tasks 1–12), verified in plain SV. UVM verification (Tasks 13–17) waits for env 1.B. Sims ran on `runner-home1` through `ci/run` (`CI_CLAIM_WAIT=3600 CI_WAIT=60m`). Lint is svlint 0.9.3-cd4e620, and the core-probe runs are Libero 2026.1 builds on `cox-fpga-1`.

**Commits.** The PR merges by squash, so the commits cited here are kept by tags:
- `evidence/ss-4a0` (c91e84e, also `evidence/ss-4a0-pre-rebase-2`) holds every 2.4.1 run's commit: 838821a, 18b608e and d121e9e.
- `evidence/ss-4a0-pre-rebase-1` (388ccb6) holds the 2.4.0 runs' commits, from before the first rebase onto `main` e345877 (PR #44, the RyuSim 2.4.1-44e4a2d pin). Those rows name the pre-rebase commit → its twin after that rebase.

The branch was then rebased again onto `main` 2cc1c79 (env 1.B's `uvm-smoke`, PRs #46/#47) for the PR's required checks. Those checks are cited in PR #48.
- `evidence/ss-4a0-review` (the round 1 head) holds the review commits 59f2101 through e66cdd0, which the round 1 rows cite.

**RyuSimAlt #901.** Under 2.4.0-8545bd4, a testbench process that resumed from `@(posedge clk)` read registers after that edge's nonblocking update, so every BAR0 read came back one word high. The 2.4.0 rows below are red for that reason, not ours. The minimal reproducer is red as sim 19269 and green as sim 19264, where the only change is one `$display`. The same sources with only a monitor added in `SsDmaRegs` were green as sim 19267. David chose to wait for the fix rather than change the bench. Subaya's 2.4.1 image compiles with `-nba-elision` off (PR #44), and every `dma-plain-*` job is green on it.

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `core-probe` — PF_PCIE slave, ATR and identity parameter names | build 858 | 44d71b6 → 39c7815 | pass | artifact `7a24a282101b1b4a57961afbfed7d992ba5f2758edaa692f3fee00a59d7dbe6d` |
| `core-probe` — configured slave (probe-only `pcie-dma/`): 64-bit data, 32-bit address, 4-bit ID; every parameter read back | build 859 | 2ec60bd → ec8dbf2 | pass | artifact `12d9ca32324d7bbcbc0e1d54b6501751184208aa4969f868e5de747a77c923cb` |
| `lint-sv` — `ssDmaPkg` | lint 18100 | 51080b4 → 157df1d | pass | `d4006facdd3379da344d58af4309d6533b0715d6d7565105563043db7d51f3a7` |
| `dma-plain-fifo` — red as planned: unknown module SsDmaFifo | sim 18101 | d6e2ff1 → 9cbf554 | fail | `227bc717eef2e0e24672460757dadcb3a45c31a28b0100b86331387442848f1b` |
| `dma-plain-fifo` — green, 176340 checks (2.4.0) | sim 18103 | 71c2b13 → fd428de | pass | `59c13d23a8e6ef0e0e70bc457f3f2d34324cabb648081efdbca837f6a0bb7b50` |
| `dma-plain-regs` — red as planned: unknown modules SsDmaTop, SsDmaLoop | sim 19250 | e14bdd9 → 7e55052 | fail | `dad23ff1ff3cd9b2f248edaf0153f201c0ce6d450bfebaac8eddc1963c6ae091` |
| `lint-sv` — SsDmaRegs, SsDmaLoop, SsDmaAxiMux | lint 19251 | 820b980 → 9365c11 | pass | `87b2ffcf994e3e8ee370a2775387b21a49533aa5857509ad29b9f58cf3893d1d` |
| `lint-sv` — SsDmaH2c, SsDmaC2h | lint 19253 | a552c6e → 25fc5c6 | pass | `b82b9298914f94894cbf395aa8b55efdb475019b420c125b814e4892c668fed7` |
| `dma-plain-regs` — red, #901: 30 of 346 checks, every read one word high (2.4.0) | sim 19256 | 110a456 → 2691d11 | fail | `72dd1af8dbc0bc73864984bc7fbdd62a5eee8ded767be508f3c6f41c29cb6268` |
| `dma-plain-smoke` — red, #901 (2.4.0) | sim 19257 | 110a456 → 2691d11 | fail | `715661a54425882cc7a8f0638825c2fb4f220b68db74e5cc58672a175043946a` |
| `dma-plain-sg` — red, #901 plus the HEAD/TAIL invariant (2.4.0) | sim 19258 | 110a456 → 2691d11 | fail | `b41dc8d32fc1937a1a65a866ddeb988b83e16c2cff1b6a948bf24c5f29999f0c` |
| `dma-plain-wrap` — red, #901 (2.4.0) | sim 19259 | 110a456 → 2691d11 | fail | `d938b78dce8dba2afe9c2c9b046b22a199e9812ea3c8b0db5683cbbd0230a01c` |
| `dma-plain-backpressure` — red, #901 (2.4.0) | sim 19260 | 110a456 → 2691d11 | fail | `a9de8d8cc46cf49fc2d0b929d4d0afb6e2821673e9255819a4108ca72a1cda21` |
| `dma-plain-errors` — #901 sent the bench into a status poll on a payload slot; cancelled by `ci/run` at 60 min (2.4.0) | sim 19261 | 110a456 → 2691d11 | cancelled | `49afafddc295f25b4409d6991756949ba839bc0645ec42bd6ef7b743ce1b8ed4` |
| `dma-plain-rollover` — red, #901: 7 of 659834 checks; ran to the end, 1.12M cycles in 1746 s (2.4.0) | sim 19262 | 110a456 → 2691d11 | fail | `c2d7cbbc8b399410a604a447430efd00bd9f1feced784d48d490ade5d692c855` |
| #901 reproducer, no `$display`: `errors=3` | sim 19269 | — (60-line file, in the issue) | fail | `8300b4c88e9ef8a88a8ca7d73a801ae104c499eb0e66fc30db145eb5ae0004ea` |
| #901 reproducer, with one `$display` in the DUT: `errors=0` | sim 19264 | — | pass | `33ac34fd77b3100f24e2760d3df98ef61c7013686a8726a5b8f032c3183ff213` |
| `ss_dma_tb +test=regs` with only a `$display` monitor added in SsDmaRegs (scratch sources, not committed): `errors=0` | sim 19267 | 110a456 + monitor | pass | `ce566adc63e8efdb534069bea70304287734b6361b708869234569ff097724ab` |
| `dma-plain-fifo` — 2.4.1 | sim 22933 | 838821a | pass | `b4802d81c8f7b5d0ab272f221cf87301b79f37eefcbd180d2ae285181778fd00` |
| `dma-plain-regs` — 2.4.1, 229 checks | sim 22935 | 838821a | pass | `1e56fe13863964b0d10149e23f1b47564a14dc6b60e93f3aa9552933cbcc45b3` |
| `dma-plain-smoke` — 2.4.1, 4138 checks | sim 22936 | 838821a | pass | `baa9e361d19d400644c550fbf829c5ee37f329a79ecfa48fbc5ab8bf87b9e0a1` |
| `dma-plain-sg` — red, bench bug: HEAD/TAIL invariant too strict (fixed in 18b608e) | sim 22937 | 838821a | fail | `68e2e03752ada2ac4f696c6de984ae0d136349aa64f48fcd27edcf1d4896f8cf` |
| `dma-plain-wrap` — 2.4.1, 10767 checks | sim 22938 | 838821a | pass | `41ac59a7557827c0f2abb6b37e2f311139d8aa14a16984edb26e6d6b8ecdef71` |
| `dma-plain-backpressure` — 2.4.1, 4299 checks | sim 22941 | 838821a | pass | `912e011634a8a665a37827d1c32147a21a848a2bb0712d100ee734168c73767c` |
| `dma-plain-errors` — 2.4.1, 8267 checks | sim 22942 | 838821a | pass | `92f248eeac94d334b75acd4330fbac2e278c7e8656797e02100a1d1d70332a22` |
| `dma-plain-rollover` — 2.4.1, 659834 checks; 1.12M cycles in 1529 s (about 734 cycles/s) | sim 22945 | 838821a | pass | `73efbc98db0eb13408d42ee77764677473564dfd143198aa9c0642209defa7ce` |
| `dma-plain-sg` — 2.4.1, 160138 checks | sim 22960 | 18b608e | pass | `3e9d56395c4ebba879a72478b7d89a4b9acbf205ef5b981ef335b706c5ba8f79` |
| `neg-dma-plain-leak` — red as designed: `NONINTERFERENCE: control differs at 795`, `c_tvalid` only | sim 23005 | 18b608e | fail | `5e97b05e25798952c6843ccf7094ef23c10aa15db43b07b338c6f8957bd9da17` |
| `neg-dma-plain-corrupt` — red as designed: `C2H descriptor 1 word 1`, bit 0 flipped | sim 23007 | 18b608e | fail | `6885936af0441c1a5159dc72c6af89564cc4911d18349973a3d6fc19a60ea697` |
| `dma-plain-fifo` — pre-review head, 176340 checks | sim 23026 | d121e9e | pass | `179a1660902df60f0c8d026161eadd79274063a6279f3f7a099cb764cc0423db` |
| `dma-plain-regs` — pre-review head, 229 checks | sim 23029 | d121e9e | pass | `edb062c3fcfa8ee4377e0aaf9f64edbd514f18176d03c7966a6b7cc3455d8871` |
| `dma-plain-smoke` — pre-review head, 4138 checks | sim 23032 | d121e9e | pass | `c140ffabf944e5c816b0599334c28790739f61512c065a3d863af05c3d872907` |
| `dma-plain-sg` — pre-review head, 160138 checks | sim 23033 | d121e9e | pass | `56be061fa28a5c4d98c9260eae1cfee8452fb07ee87353cc18d30720166f0f9b` |
| `dma-plain-wrap` — pre-review head, 10767 checks | sim 23035 | d121e9e | pass | `88f6193ece96aa9170e6e2f48e1c09754c3082d927843ee2c37f059d43870e8d` |
| `dma-plain-backpressure` — pre-review head, 4299 checks | sim 23036 | d121e9e | pass | `29279d43e5df3bd33c9a99b4fbe36bb10e105d5ff1fd400c0796db1d8940e299` |
| `dma-plain-errors` — pre-review head, 8267 checks | sim 23037 | d121e9e | pass | `d1f4f7fe5231a140448a52fe7d04fae9bc8b34c316c6b73610f063474e97b99a` |
| `dma-plain-rollover` — pre-review head, 659834 checks | sim 23039 | d121e9e | pass | `d67b15b1217cced9e0b368134a4375734c10fc8581289fb28b23721a57bb9337` |
| full `pr` set at the pre-review head: `ci/run --set pr`, 10 of 10 pass | sim 23017, sim 23027, sim 23034, sim 23038, sim 23040, sim 23042, lint 23043, host 23055, host 23057, host 23058 | d121e9e | pass | per run in `ci/out/<job>/result.json` |

**Findings (bugs found and fixed here):**
- **Bench, watchdog (838821a):** `MAX_CYCLES` 20M is about 8.7 h at this bench's speed, so a hung run (sim 19261) could never end inside `ci/run`'s 60 min wait. It's now 2.5M: rollover, the longest scenario, needs 1.12M.
- **Bench, HEAD/TAIL invariant (18b608e):** the check `TAIL - HEAD <= size` was stricter than design 1670. The host recycles a slot when it sees DONE, and DONE reaches memory before the status write's B response, which is when HEAD advances. So `size + 1` is legal for that one slot. The bound is now exactly `size + 1` (sim 22937 red, 22960 green).
- **RyuSim, #901:** filed from this work. Fixed for us by Subaya's 2.4.1 image (PR #44).
- No RTL bug was found before review. Every red run traced to #901 or to one of the two bench fixes above. PR #48's review then found one; see round 1 below.

### PR #48 review, round 1

The independent review of 6907c30 found a real RTL bug (soft reset vs H2C's status write) and asked for five more changes; all are in this round. Red runs first, then the fix, then every job again at the final head.

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `dma-plain-reset` — **red, finding 1**: 60 soft resets in random traffic. `a_clr_quiet` fires at T5695: H2C's status AW was up when `o_clr` landed. Then the host model sees the orphan AW paired with C2H's W (`status write strobe ff`), every later soft reset hangs with CTRL[8] stuck, and the watchdog ends the run at 2.5M cycles (`errors=476`). The first error (T3035) was the bench's own stream-stability SVA across a clear, fixed in e66cdd0 | sim 23166 | 59f2101 | fail | `7263c6cd73b88f1ec1ddbfcfa1f7b49cc0bb69aac928bdf8b493868728de4132` |
| `dma-plain-errors` — **red, finding 5**: the buffer at 0xFFFF_FFC0 + 128 wraps, and the DMA reads from 0x0 (`stray DMA read at …0020`); finding 3's halt-enable check also red | sim 23178 | 59f2101 | fail | `4d615e04844a23a687588f0e6df26805ea02b5e1b2c3ab34e98427d7d4e147d0` |
| `dma-plain-regs` — **red, finding 3**: `zeroed descriptor: the halt cleared the channel's enable: got 'h1` | sim 23179 | 59f2101 | fail | `cca3dd5bd962adf15d799cd9dc7b8b29e9d4330252f93672fc1226c9f0467146` |
| `lint-sv` — red: a multi-line `if` in the first `f_check` edit (no `begin`/`end`, odd indent). Amended before push; its commit is not on the branch | lint 23180 | (amended) | fail | `365fa20c63d5119e3fed1d952fcfff5f1fcb5e0ece07fe42d7f0746b9239d7db` |
| `lint-sv` — green after the amend, 40 files | lint 23182 | ce72498 | pass | `dc8e7a2faafe7f08be1f96d52b61f4c4eb5704fc31f606ff8969fbcc71ddc306` |
| `dma-plain-reset` — green after the fixes, 38297 checks | sim 23290 | e66cdd0 | pass | `1409cd7c0dc107ad96045191423dd1384526d32dab89cb424495bce46dd30427` |
| `dma-plain-fifo` — round 1 head, 176340 checks | sim 23305 | e66cdd0 | pass | `0ee8b82fb604c4a32dc493c6ebe366b592c08837487ae82065ffcac5b716ce67` |
| `dma-plain-regs` — round 1 head, 233 checks | sim 23307 | e66cdd0 | pass | `8fb09662e8226d425cf2321909c4f169d587ff77e89c4fbce6ad0569fd27f452` |
| `dma-plain-smoke` — round 1 head, 4138 checks | sim 23309 | e66cdd0 | pass | `54a0ace14c8fdbaaa346f666d14ffca31dc2278a81255fe7b1d7107030aa578a` |
| `dma-plain-sg` — round 1 head, 160138 checks | sim 23311 | e66cdd0 | pass | `9fd2e6b35ed25e0dda0a7b4f191d46c6f12cf87d844b5a0235c4fb3198d219cb` |
| `dma-plain-wrap` — round 1 head, 10767 checks | sim 23312 | e66cdd0 | pass | `49d9bda239d133644be68dc020775a40a704a54fb88969ac2a9c52734514e10b` |
| `dma-plain-backpressure` — round 1 head, 4299 checks | sim 23313 | e66cdd0 | pass | `4e05f324dd70c799aede3b4858e856c80f0f83f9cf78d888c82f45ef076faa0b` |
| `dma-plain-errors` — round 1 head, 6550 checks | sim 23314 | e66cdd0 | pass | `f29f77a62b9c9e30ef318958cf3dedff83a98049efdd6e1060284c072b6a3eb8` |
| `dma-plain-rollover` — round 1 head, 659834 checks | sim 23304 | e66cdd0 | pass | `d69ecf725e2c678f0de633f0ade04f0e66e0b2423bb53a8cbe52d0935a8596a3` |
| `neg-dma-plain-leak` — red as designed: `NONINTERFERENCE: control differs at 795` | sim 23316 | e66cdd0 | fail | `8bb8cbad506eac3c2afa1bf922864ef4327d779722ab8b61b7e5a3880bde23df` |
| `neg-dma-plain-corrupt` — red as designed: `C2H descriptor 1 word 1`, bit 0 flipped | sim 23317 | e66cdd0 | fail | `45558d3fd80869b7b2e6e8b716f0429f7c9aedf4280fb1aaeeb6a88ba06eec34` |
| full `pr` set at the round 1 head: `ci/run --set pr`, 11 of 11 pass | sim 23302, 23303, 23308, 23310, 23315, 23319, 23320, lint 23323, host 23324, 23326, 23328 | e66cdd0 | pass | per run in `ci/out/<job>/result.json` |

**Round 1 findings and fixes:**
1. **RTL, soft reset vs H2C's status write (fff3d68).** H2C reported quiet in `S_DATA` in the cycle it was about to go to `S_SAW`, so the clear could land with AWVALID up (AXI4 A3.2.1), leaving an AW with no W and the mux's W lock latched. H2C is now quiet in `S_DATA` only with beats still to request and no data error. C2H needed no change. With the fix, both mux grant locks are provably clear at every clear; `a_clr_quiet` checks it at the port, and `+test=reset` exercises it.
2. **CI, rollover's timeout (53cb4d9):** 15m to 45m, because the run takes 1529–1746 s and peaks at 11.7 GiB.
3. **RTL, halt clears the enable (2695ba5)**, as design 1670's error table says. Checked in every `expect_halt`.
4. **RTL, the declassification point is masked (e2bf28e):** `o_desc_rdata = i_rdata_sec & {64{desc_beat}}`, with `desc_beat` = RVALID and a descriptor RID. Payload never reaches the public net.
5. **RTL, `f_check` (ce72498):** a buffer whose last byte is at or past 2^32 gets ERR_ADDR. Checked on H2C and C2H.
6. **Bench, HEAD/TAIL (53caafe):** the size + 1 allowance applies only while that channel waits for its status B (`S_SB`); otherwise the bound is size again.
7. **Bench, stream stability across a clear (e66cdd0):** found by `dma-plain-reset`. `o_clr` clears both ends of each stream by design, so the hold rule is exempt only in the clear cycle.

**What #1014 means for `dma-plain-reset` (added in ss 2W.B).** RyuSimAlt #1014 draws a random `repeat` count again before every iteration, so on every RyuSim up to 2.4.3 the random wait before each soft reset is shorter than the bench says. Measured: every one of the 60 resets lands within 60 cycles of the end of the doorbell step, not 0 to 400 (sim 28773). The checks and verdicts of every run cited in this file stand, but "soft resets in random traffic" covers only those first 60 cycles. Rerun the job once a RyuSim with the fix is pinned ("ss 2W.B results").

### Follow-up: PR #48's three review nits

The bench gained three changes, all in `ss_dma_twin`. `a_clr_empties` checks `clr |=> !h_tvalid && !c_tvalid`, the other half of the stream-stability exemption. `a_clr_quiet` now fails the run at once through `tb_fail` instead of leaving it to the watchdog. The HEAD/TAIL SVAs name `S_SB` instead of `3'd6`/`4'd9`. The red run is on a scratch commit that undoes fff3d68's H2C fix, kept by the tag `evidence/ss-4-nits-red`. The green rows are at f8a0824, kept by `evidence/ss-4-nits`.

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `dma-plain-reset` on the H2C bug (scratch: fff3d68 undone): `a_clr_quiet` ends the run at T5695, 62 s end to end, where it used to wait about an hour for the watchdog | sim 23399 | 6e4e22f | fail, as intended | `ae810889ea9fc7d1f3bd2aafa96f7319a90ff70c2d34c17c2b9fba18c0812de8` |
| `dma-plain-regs`, 233 checks | sim 23413 | f8a0824 | pass | `712234eda4be8ec2e280e8d938fd38bf3d27080a407fdd14935e0d2be9234f26` |
| `dma-plain-smoke`, 4138 checks | sim 23414 | f8a0824 | pass | `16d318b29422fe3b8b265343fba3c8baa152f4cf4055ee7349a72ae41c004afa` |
| `dma-plain-sg`, 160138 checks | sim 23415 | f8a0824 | pass | `741cc8178303885f1d3b1711d278921164dfec065f4fcf8018648e6138e202d6` |
| `dma-plain-wrap`, 10767 checks | sim 23416 | f8a0824 | pass | `63a534deea900d33e3a3b30b8e203bb1b11813d13073cdc7fd4b06e4f4bda8f0` |
| `dma-plain-backpressure`, 4299 checks | sim 23417 | f8a0824 | pass | `c741de9a9b9ea0bf08ae81f7037f5c055ae53fb54ef0dd1a2c2b704cedf70218` |
| `dma-plain-errors`, 6550 checks | sim 23418 | f8a0824 | pass | `ed041dc32b1dcaca9a2a004a7795e10086b2222f9d7814f14c94fd31e51fdd15` |
| `dma-plain-reset`, 38297 checks | sim 23412 | f8a0824 | pass | `420b320e22f7555c2a8611731ee653f124f09b481e6c348997544aa1431cf9fd` |
| `dma-plain-rollover`, 659834 checks | sim 23411 | f8a0824 | pass | `d5152393230a01aa91064bda85ca191d6c25bf3d5e921ecdd4cb11cee6c83e61` |
| `neg-dma-plain-leak`, red as designed (`NONINTERFERENCE`) | sim 23419 | f8a0824 | fail | `c3e0a55efa7b630fde874ecaa290aae36a59bdb22468180a744e02a5d372cc90` |
| `neg-dma-plain-corrupt`, red as designed (`CHECK FAILED`) | sim 23420 | f8a0824 | fail | `bac97d532ca9c3eb8d4481a6ab2986bc06b9750f1a2d972add06d81b70c286bc` |

`dma-plain-fifo` doesn't use `ss_dma_twin`, so it wasn't rerun.

## UVM seam: the fatal catcher before `run_test()` and late errors

ss 4.A's first `dma-smoke` run (sim 23549, before its test existed) asked for an unknown `+UVM_TESTNAME`. uvm-core raised `UVM_FATAL [INVTST]` before any test was built, so `ss_base_test`'s catcher wasn't installed yet: the run ended in `$finish`, exit 0, with no `TB_RESULT`. `ci/run` failed it from the UVM report summary; Subaya's PR check fails it too, because it requires a `TB_RESULT ... errors=0` line (`judgeSim`, [subaya-platform #1172](https://github.com/Seiraiyu/subaya-platform/issues/1172)), so this gap was a missing result line, not a false pass. The second gap was a real false pass on the PR gate, and it is the one Subaya's coxswain asked us to check: before this change, `ss_base_test::report_phase` (main 51f47b9, `verif/uvm_common/ss_uvm_pkg.sv` lines 65-70) was the only place `UVM_ERROR` + `UVM_FATAL` reached `errors=`, so an error reported after it (in `final_phase`) printed `TB_RESULT ... errors=0` and exited 0, which the PR check would pass.

The fix (c23c8a2) is one shared task, `ss_uvm_pkg::ss_run()`, that every bench top now ends with instead of its own `run_test()` lines: it installs the catcher before `run_test()`, and after it folds any errors or fatals not yet counted into `errors=` before `tb_done()`. `report_phase` and `ss_run` share one running count, so no report is counted twice. Two `manual` negatives prove both gaps, red first at ed25b5c and red as designed at c23c8a2. Every other UVM job and negative was rerun at c23c8a2.

| Job | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `neg-uvm-bogus-test` — **red first**: `INVTST` fatal (`UVM_FATAL : 1`), no `TB_RESULT`, exit 0. Subaya's own status for the run is `succeeded`; both judges fail it only because the `TB_RESULT` line is missing (`ci/run` also reads the UVM summary; `judgeSim` doesn't, #1172). Not a false pass, but the log doesn't say why it failed | sim 23559 | ed25b5c | fail (expected text missing) | `3f3f610f084c773753d3511553f601eb168e39d3b1876eabb4decf62823798d7` |
| `neg-uvm-late-error` — **red first**: `UVM_ERROR : 1` (`LATE_ERROR`, final_phase) yet `TB_RESULT ... checks=64 errors=0`, exit 0. `ci/run` failed it from the UVM summary; Subaya's PR check would have **passed** it (the real false pass) | sim 23560 | ed25b5c | fail (expected text missing) | `271f3cb418e5b82af9743e3a9338e04c026acf7716749c1f2d817190447f0384` |
| `neg-uvm-bogus-test` — red as designed: `TB_RESULT ... test=ss_no_such_test seed=1 checks=0 errors=1`, `$fatal` | sim 23561 | c23c8a2 | fail | `2c1f50eadc1cb2ab747a7b3e28552046e52a974a8439da89ef0de94f287f878b` |
| `neg-uvm-late-error` — red as designed: `TB_RESULT ... checks=64 errors=1`, `$fatal` | sim 23563 | c23c8a2 | fail | `a710a36a1bcc5bba118d298aeb1f4ba4e2ac08d0fea014ce5ec6f0d6c2adc9d6` |
| `uvm-smoke`, 64 checks | sim 23564 | c23c8a2 | pass | `eaa7b9108763dc269565c25cc6a6f6869852f971b60e051dba1d4e0bdb4e18ca` |
| `uvm-backdoor-probe`, 6 | sim 23571 | c23c8a2 | pass | `7e3bc9a156d38962fc2163a5fb0dac1d645d310d34c306b69d3c3caf41529702` |
| `kat-uvm-stub-nist`, 898 | sim 23567 | c23c8a2 | pass | `d8fdf594031a18e19f51005d39394086ae5b94302b349776fbd96afb8e69cd94` |
| `kat-uvm-stub-rand`, 655 | sim 23568 | c23c8a2 | pass | `7d2ec2e3db3e95df6573c89d3cdad60c64b7d11a67fc6264028466807e7af7db` |
| `kat-uvm-lat-unit`, 4 | sim 23570 | c23c8a2 | pass | `06a6a52211939ca95faca6dd2deb8ce4f36a42e818d6062b80eed941ff37bd09` |
| `keccak-uvm-sha3-256`, 907 | sim 23572 | c23c8a2 | pass | `de6dd662a74880908578d94c680390452c365d16ebd2a7b83f2ed01ec596c856` |
| `keccak-uvm-sha3-512`, 517 | sim 23573 | c23c8a2 | pass | `5649d572d7912558da10629b8fdad46963725b12281860168a2cda122d369d87` |
| `keccak-uvm-shake128`, 3008 | sim 23575 | c23c8a2 | pass | `ae1998702197a17c56ee8b354e1e3afa04dc22de812e72145cddc84191628c6f` |
| `keccak-uvm-shake256`, 1482 | sim 23576 | c23c8a2 | pass | `213aa510db2fad8ed52a7d794a3af2cbe01e8704dd0e1c08f561c54aaf156391` |
| `keccak-uvm-mlkem-keygen`, 2206 | sim 23577 | c23c8a2 | pass | `81f4b9c14291b3a2ac276f38bd33c380f442f038fbcd55cdcb33480e9d51d63e` |
| `keccak-uvm-mlkem-encaps`, 4656 | sim 23578 | c23c8a2 | pass | `e9b86cf952030f7e1e4ab1afd70ad498df5d879bc0777522c78e5fb395ae9259` |
| `keccak-uvm-mlkem-decaps`, 4790 | sim 23579 | c23c8a2 | pass | `9781ff1cac758f06cec31f67901febc4e25d8a74e00edc0a62b30097d27c90a4` |
| `keccak-uvm-rand`, 1433 | sim 23580 | c23c8a2 | pass | `eaa81cfd9f1a9f46aea8af7bbac5e68e86445931ed43ed2b374c907068b8bd67` |
| `neg-uvm-error`, red as designed | sim 23581 | c23c8a2 | fail | `67ef3cd822103090460be2a4dda44b8634aabea8dc4484131b0ef004c3ef78f6` |
| `neg-uvm-fatal`, red as designed | sim 23582 | c23c8a2 | fail | `3caf49aff42ff25d3c02a25f17c47b3df5547cc1a67c9c99442bab595d3b4853` |
| `neg-uvm-hang`, red as designed | sim 23583 | c23c8a2 | fail | `a2f29f74e2824b98e3eb45f0d4eaaf8d48a8b3d84b4f54f573d2e4e8482a7575` |
| `neg-uvm-no-checks`, red as designed | sim 23584 | c23c8a2 | fail | `a1e6ec51fb37ab96cfed8fd384fb66e4671753ce3cb2e5bbbea1bd4c819a21c9` |
| `neg-kat-uvm-flip`, red as designed | sim 23596 | c23c8a2 | fail | `5f0e43612b919655bfdb2236dfdd38741bba8540fe17ab857ca7341721ac8204` |
| `neg-kat-uvm-leak`, red as designed | sim 23597 | c23c8a2 | fail | `34abf976befa7487d71e3b7defc46c2c6ac5f2455a36e1b1f89c7b4d6a355922` |
| `neg-kat-uvm-nocheck`, red as designed | sim 23598 | c23c8a2 | fail | `b77004783c5c98f8972dde60f7194bbedfeffceb38e659e0a7ea7b334ddfb3b6` |
| `neg-kat-uvm-proto`, red as designed | sim 23599 | c23c8a2 | fail | `f15ac1a2896b191e633f706e5e2e810ae9476bc328f94a8b6e48de99566a4751` |
| `neg-kat-uvm-lat-unit`, red as designed | sim 23600 | c23c8a2 | fail | `903b0f4d9e85ebcb38e1b8963875e5c78457155fca2c99fd62ec6149b9591bfb` |
| `neg-keccak-uvm-flip`, red as designed | sim 23601 | c23c8a2 | fail | `0af57a2022995e85095c421f3d6dd985604b74e8015c5cb4ac90d307d8eccefc` |
| `neg-keccak-uvm-nocheck`, red as designed | sim 23603 | c23c8a2 | fail | `ea3e86bafef01a726113d2cc97c0f5ff6c611a7a0794ac0315319b6250ca9a91` |
| `neg-keccak-uvm-leak` (set `pending`) — still blocked on RyuSimAlt #909, the same compile error as sim 23370; not a result of this change | sim 23602 | c23c8a2 | fail (compile) | `b747874c511c5660922070106148ae4efc340313c03af24666fbe585bfdd15bc` |
| `lint-sv`, 0 violations | lint 23565 | c23c8a2 | pass | `d090598ae78905ac21075d39686e2d3975d56f5fc4ac2eaee890161f9beee3db` |
| `reuse-lint` | host 23566 | c23c8a2 | pass | `ddd8d6f8615a10c1be0466ce6c8e1a0f3cf908823de75b8d149a3613283ebfd8` |

**Review round 1 (6108cc5).** The review asked for four changes:
- correct the README and the comments on what the judges need (#1172);
- add a note on runs that end inside UVM;
- guard `ss_fold_errors` against wrap;
- make a fatal's `errors=` count the UVM errors reported before it.

Every UVM job and negative was rerun at 6108cc5:
- Every passing job has the same check count as at c23c8a2.
- The negatives' `TB_RESULT` lines are unchanged: `neg-uvm-error` 64/64, `neg-uvm-fatal` `errors=1`, `neg-uvm-hang` `errors=1`, `neg-uvm-bogus-test` `checks=0 errors=1` and `neg-uvm-late-error` `checks=64 errors=1`.
- `neg-keccak-uvm-leak` wasn't rerun, because it is still blocked on #909.

| Job | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `kat-uvm-lat-unit` | sim 23644 | 6108cc5 | pass | `36850f124b4e0d0dffafc8f427d5181bb3300c0be8dcff83a4284afdc8f30a4a` |
| `kat-uvm-stub-nist` | sim 23642 | 6108cc5 | pass | `e6cbcae277251150053202f6aef4a0ae2943e53f7f291f9fd8c9cec1fb61f98f` |
| `kat-uvm-stub-rand` | sim 23643 | 6108cc5 | pass | `d35cf14e3c3b212c08076818c102e1bcf42b205fb742eeb732117783f098f400` |
| `keccak-uvm-mlkem-decaps` | sim 23653 | 6108cc5 | pass | `2312968748aa959355176ecad416a5a41ac52526e13ba9d5ec21113eb42a6c50` |
| `keccak-uvm-mlkem-encaps` | sim 23652 | 6108cc5 | pass | `bc8403bcb78188c1c4c3fd62f5f6c6f5111c38ccd3b4d295fa566d9f5ad17173` |
| `keccak-uvm-mlkem-keygen` | sim 23651 | 6108cc5 | pass | `d948c230c8df78d2c4ea9a96d55b736aea86d5871cf46cfd7b6124117f0260d7` |
| `keccak-uvm-rand` | sim 23654 | 6108cc5 | pass | `995eb3c1fd2cf25352b84922c3ad4f80337e1276d966017d73b09ce2a9c2b8c9` |
| `keccak-uvm-sha3-256` | sim 23646 | 6108cc5 | pass | `87b12d8d24426fe8528b63f75bc220765a8507f689b87041098ee80cea2c3fe7` |
| `keccak-uvm-sha3-512` | sim 23647 | 6108cc5 | pass | `48c3d66c452e8cba2e336a37cec2aed1ac810193e0db895f12b3df1db59be1fb` |
| `keccak-uvm-shake128` | sim 23649 | 6108cc5 | pass | `090ca3bc65d2f888b8d6c50b53195da0a6cbfbd0f31daf5f1db81053ec6e579f` |
| `keccak-uvm-shake256` | sim 23650 | 6108cc5 | pass | `c4f421d9a19f55e63390a8e9f16e2c7465c9dccb89d36a1be25adb06446ecf28` |
| `neg-kat-uvm-flip` | sim 23659 | 6108cc5 | fail (as designed) | `c212395440fa74a56d00f75eba6aa8ceab4e00110c84872ecf3137d142e8d965` |
| `neg-kat-uvm-lat-unit` | sim 23663 | 6108cc5 | fail (as designed) | `f905b5275af97fae2fba7e27f7335f37b424b3688d7f3d66545c0a00cbb83142` |
| `neg-kat-uvm-leak` | sim 23660 | 6108cc5 | fail (as designed) | `e6fb2d5f6533870f84f7be5e747ac6ce2b7bf5503bd0c3e4df0c2d146b6ea059` |
| `neg-kat-uvm-nocheck` | sim 23661 | 6108cc5 | fail (as designed) | `0a6f6c743a2e974392ea48332babe47a114a5b50a11709d4e6c1c511236208ed` |
| `neg-kat-uvm-proto` | sim 23662 | 6108cc5 | fail (as designed) | `001da1bec5bbde5c77c73633981afb8ef068f6488a29f0161574bd23f69c1718` |
| `neg-keccak-uvm-flip` | sim 23664 | 6108cc5 | fail (as designed) | `530d16b455ef423e1a1a8529493cab86e38c49d2f6e1b47d2aac6fa0869abdbf` |
| `neg-keccak-uvm-nocheck` | sim 23665 | 6108cc5 | fail (as designed) | `369834e34fbb30b7a379c169fbd26982f2a3d4e9d42c3f5691957a5c87dc7f8f` |
| `neg-uvm-bogus-test` | sim 23628 | 6108cc5 | fail (as designed) | `36fb4f25133cefda2adda899f1dcf84622cd8e0bf907bb1583b0911e3ee5d693` |
| `neg-uvm-error` | sim 23655 | 6108cc5 | fail (as designed) | `208c43cf9e44a2d4253178a4d443bfd1b773a21d6ce3f7e2e93f2624c855d70e` |
| `neg-uvm-fatal` | sim 23656 | 6108cc5 | fail (as designed) | `e0be3981a57a6f6918a38975e5327db95a431231cc42577e6061bccbaeda377b` |
| `neg-uvm-hang` | sim 23657 | 6108cc5 | fail (as designed) | `05f7f8716b158ac00e7d886e44261138bee6011839b9324cba16d0bb81bd7129` |
| `neg-uvm-late-error` | sim 23640 | 6108cc5 | fail (as designed) | `5d487ba571c77c02bf8347df5206da1173eeb7b3cb8f586af162448a76991d50` |
| `neg-uvm-no-checks` | sim 23658 | 6108cc5 | fail (as designed) | `a3cb7b6e58851b2e66ec37453fbc03427d30b59315c6555b82ad8c1ec6b5785d` |
| `uvm-backdoor-probe` | sim 23645 | 6108cc5 | pass | `915ed39744ddb4f8906c66e3bf2ab56a0580d13d38a7b0725a1e0e5cd1d09b8a` |
| `uvm-smoke` | sim 23641 | 6108cc5 | pass | `f811b136f4c6b4ff14cd2de20ae125faa63e0b74e743e19983660d2956bf839e` |

## ss 4.A results

The DMA's UVM environment (design 1670; plan 1672 revision 2, Tasks 13–18), built on env 1.B's `ss_uvm_pkg` and ss 1.B's patterns. It uses AXI agents, a frontdoor `uvm_reg` model of BAR0, a host model that owns the rings, and a scoreboard that checks every byte on the wire and every reaped status. Sims ran on `runner-home1` through `ci/run` with `CI_CLAIM_WAIT=3600 CI_WAIT=60m`, on RyuSim 2.4.1-44e4a2d.

**Before the plan.** A probe on a scratch branch (tag `evidence/ss-4a-gate-probe`, 2592761) checked first that RyuSim runs what the plan needed:
- `uvm_reg` works (sim 23435).
- A class declared inside the bench module can call that module's functions.
- An interface function that reaches a module function by hierarchical name, through a virtual interface, is refused: [RyuSimAlt #913](https://github.com/Seiraiyu/RyuSimAlt/issues/913). The plan uses the first pattern.

The whole environment was then drafted and run on a second scratch branch (tag `evidence/ss-4a-uvm-draft`, 39b0d62). Revision 2's decisions come from those runs, but scratch runs aren't evidence: every row below was rerun on `cox/ss-4a`.

**Commits.** The PR merges by squash. The runs before the rebase onto `main` d1fc08f (PR #53) name the pre-rebase commit → its twin after the rebase. The tag `evidence/ss-4a-pre-rebase` (d4074be) holds the pre-rebase commits. `evidence/ss-4a` holds the final head, which the final-head rows cite. After the rebase, `ss_dma_uvm_tb` ends in `ss_uvm_pkg::ss_run()` (PR #53).

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `dma-regs` — red first: `ci/run` refused to stage (`verif/dma/uvm` not in HEAD), so no sim was created | — | 04b8bd6 → e9363e2 | fail | — |
| `dma-regs` — frontdoor reset, read/write and bit-bash sequences, plus a doorbell halt; 119 checks | sim 23519 | c1abbb6 → 3489c00 | pass | `4c6f6652f635a51b36c5ff02f60911c673251825acbe7cad9ae45a0f0796b8d2` |
| `lint-sv` | lint 23520 | c1abbb6 → 3489c00 | pass | `c6874f2f325fb9bc72ae23f3b029a045977bb30d25314d4f563fb4cb31cdb794` |
| `reuse-lint` | host 23521 | c1abbb6 → 3489c00 | pass | `b0f41f880911afff34e0fedcf52b42d0f39ed714ac9b7fc2ae49a6d466216962` |
| `dma-smoke` — red first: no test yet. `UVM_FATAL [INVTST]` came before any test existed, with exit 0 and no `TB_RESULT`. Both judges fail a run with no `TB_RESULT` line (subaya-platform #1172), so this was a missing result line, not a false pass. PR #53 ("UVM seam" above) closed the gap for every UVM bench | sim 23549 | 9777db4 → ae1929f | fail | `90d01aff7aa0fe8ac9443749a7f01c8fb498c28a213a7efcc9dff696e34a4fc3` |
| `dma-smoke`, 10691 checks | sim 23551 | 4c5cec0 → 31418a6 | pass | `c32603358ef0f2ecf8a8eeba7ef0ee72cda4a92304f70398a708cb1ecf5edbaf` |
| `dma-sg-random`, 300 packets, 415867 checks; 331 s simulating, 405 s on the runner | sim 23552 | 4c5cec0 → 31418a6 | pass | `57174e77f406934ad593d867e597262eec62aba490d1f0363ef25d8f5cd68356` |
| `dma-ring-wrap`, 26835 checks | sim 23553 | 4c5cec0 → 31418a6 | pass | `5a5afd572b8bdf783907437a92eb8affd99f5a17167376e631ea08a6f6cebdd2` |
| `dma-backpressure`, 11048 checks | sim 23554 | 4c5cec0 → 31418a6 | pass | `5a56edb2f399e43da05a78ad303077f07943c2d867bfd368440b5b77791822b8` |
| `dma-noninterference`, 40003 checks | sim 23555 | 4c5cec0 → 31418a6 | pass | `721113e40f7392fe28c171b17be51706a176a9a3b981d1e6842adbee53487ba9` |
| `dma-errors` — Subaya's submit timed out and no run was created ([subaya-platform #1157](https://github.com/Seiraiyu/subaya-platform/issues/1157)) | — | 4c5cec0 → 31418a6 | not run | — |
| `dma-errors`, 15255 checks (the retry) | sim 23562 | 1c27f25 → e97244c | pass | `d0be2ffdb40d438036f867295a2ee4ddb4feb79140a6703995a2ef19b62b5404` |
| `neg-dma-uvm-leak` — red as designed: `NONINTERFERENCE` at time 665 | sim 23557 | 1c27f25 → e97244c | fail | `5213b08c88f0e450ad944489c6dc5031fb52db97ee557cd69d2a3568f517f543` |
| `neg-dma-uvm-corrupt` — red as designed: 3 × `DMA_DATA`, `errors=3` | sim 23558 | 1c27f25 → e97244c | fail | `f64ada2a5c1a3953b97814cd8f7c1e6d0ecfdb5e28631f7d45603f6a5b25afb1` |
| `dma-smoke` warm, timed for Task 18: 43 s wall, 27 s on the runner, object cache 88/0 | sim 23627 | 1c27f25 → e97244c | pass | `9cc24c31d00b5a32a8b972c0cb90dde10674dd9d66ca2bd1a858f9b3c71e43fa` |

`dma-smoke` became the DMA block's `pr` smoke (Task 18), because its warm run is far inside the coxswain's ~5 min bar. An earlier timed warm run (sim 23569) took 1214 s, but only because it queued behind 29 seam jobs.

### The final head (9016d24)

These runs are at 9016d24: the branch rebased onto `main` d1fc08f, with `ss_dma_uvm_tb` on `ss_run()`. They cover:
- the `pr` set, 12 jobs including `dma-smoke`;
- every DMA job in `nightly`, 6 UVM and 9 plain;
- the four DMA negatives.

The check counts match the earlier runs. The tag `evidence/ss-4a` points at 9016d24.

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `lint-sv` | lint 23728 | 9016d24 | pass | `3a7a4d052ad12355028c58e02504ce9b6b772927f7e589f26dfaef5cf08baa41` |
| `reuse-lint` | host 23730 | 9016d24 | pass | `3a4474aeb0cac8cf8d9a05d88e0946199e4128ded9bf1634e0eec8491f41585c` |
| `secret-scan` | host 23733 | 9016d24 | pass | `d8f8ac1de700186fbe350ca809729b1277669149c88c9848791af8889ecccf7e` |
| `kat-regen` | host 23735 | 9016d24 | pass | `41ce57f8fd88e33a6d68ad34747182f97108011c4a535932e365527257251e97` |
| `plain-smoke`, 310 checks | sim 23710 | 9016d24 | pass | `13fb56dd08522ae8a27f0c19b535416e7c0c4a9050412e6740a849bc358b637f` |
| `uvm-smoke`, 64 checks | sim 23711 | 9016d24 | pass | `3aa31219fef9275809a2090b912833288c142914d7d832a4d8b015ffd6e35500` |
| `bringup-echo`, 492 checks | sim 23723 | 9016d24 | pass | `0290198f01e907f61af3cf273f223b36a96fe98a655eb7fa3158b50f49333e6f` |
| `pcie-resp-bursts`, 150 checks | sim 23726 | 9016d24 | pass | `3b4e845e2ad9511271c65d6c78954e1f46d9179fadc0273f95e943cd305c973a` |
| `keccak-perm`, 810 checks | sim 23718 | 9016d24 | pass | `5bf4f1b201e342cd379c2e5f28e2c4c979681c66b07bac435428be494e03b730` |
| `poly-rom`, 511 checks | sim 23721 | 9016d24 | pass | `5046299810e7b453462560a2f61905280b9b14b4560ae9bcbe56fe1074aacdc1` |
| `golden-kat-dkcheck`, 23 checks | sim 23715 | 9016d24 | pass | `c73474e02c0715b03c70208ff6580766791d5131ba58f6787d2ac4a70cbe6e75` |
| `dma-smoke`, 10691 checks | sim 23738 | 9016d24 | pass | `d71b0ad5f86526aa3de72a3c71dc2a44eea42fa63b0a91906252ddc2f8251a87` |
| `dma-regs`, 119 checks | sim 23729 | 9016d24 | pass | `a71591948a46e9d45399eb76d64d9a4011e41f2b6be9366d6720924d5ca16062` |
| `dma-sg-random`, 415867 checks | sim 23713 | 9016d24 | pass | `8e11fe765ff46bbb993c2b78a6b4073efbdb522a50f22905b2ebdb109628c93a` |
| `dma-ring-wrap`, 26835 checks | sim 23731 | 9016d24 | pass | `7788c36bb149923da3cc1a78ffb6aae42dc90e70d5f53e0f0bfd4932123146ff` |
| `dma-backpressure`, 11048 checks | sim 23732 | 9016d24 | pass | `38b1909580257aae38edff7c8f09d7aaa79db1a7680c5d30e38a8404b31a5564` |
| `dma-errors`, 15255 checks | sim 23734 | 9016d24 | pass | `c2288ee3083a5b7a3cd1867ce540d025c42eb1a82242fa9441e030ce3e21adc4` |
| `dma-noninterference`, 40003 checks | sim 23736 | 9016d24 | pass | `1531681c24807717b907646e74618acaf40556157175d2a3636a9cce5c987e4e` |
| `dma-plain-fifo`, 176340 checks | sim 23714 | 9016d24 | pass | `b0a07befefeaa45ee63a2dfe89648c339100fdc0353b82b3cd82840532d44201` |
| `dma-plain-regs`, 233 checks | sim 23716 | 9016d24 | pass | `ce307387d94f8c67a8f98437bcaec57c22c1a8a481788d43ca9c46629919ab3e` |
| `dma-plain-smoke`, 4138 checks | sim 23719 | 9016d24 | pass | `8b0d2132703f7089e1c6a2b61635078a1c74242ec7dc8f379b5d5ce94d1b81d3` |
| `dma-plain-sg`, 160138 checks | sim 23720 | 9016d24 | pass | `f5aa7322e40ae476ef0f2054f6803280c14fc2388d9be220842cdfc8618f182e` |
| `dma-plain-wrap`, 10767 checks | sim 23722 | 9016d24 | pass | `8c173a3d79fa6aefcde618f3808d30162d158065b9e3cf5eab0dcb1caf75c134` |
| `dma-plain-backpressure`, 4299 checks | sim 23724 | 9016d24 | pass | `6ac59f8150b1df27bdee999a18d4f4a68f1748f5abf5adae3ce4982b38d75691` |
| `dma-plain-errors`, 6550 checks | sim 23725 | 9016d24 | pass | `6ba49c2143cb408da7b6c3e563b8949d53edebe3fca5f2f833be4aff93903282` |
| `dma-plain-reset`, 38297 checks | sim 23727 | 9016d24 | pass | `ac56aeed77ca177db4b8299999b4a5435771ab8d5200ce8507bd9d50919e4033` |
| `dma-plain-rollover`, 659834 checks | sim 23712 | 9016d24 | pass | `20b709c6cadf960f8d9c9454715d077580f3480ec7ab438b0fdb0ca4c3ae3403` |
| `neg-dma-plain-leak`, red as designed ('NONINTERFERENCE') | sim 23737 | 9016d24 | fail | `d7517f26dc02254ebd45ad5774aa6044756a0fd7fc2444b9d126568d2bb35a56` |
| `neg-dma-plain-corrupt`, red as designed ('CHECK FAILED') | sim 23739 | 9016d24 | fail | `a2c3ff6188c482ef9bf8fa00e5a318da32a713211106a340fe38d24a38b44489` |
| `neg-dma-uvm-leak`, red as designed ('NONINTERFERENCE') | sim 23740 | 9016d24 | fail | `4a91f48c03f0dccefdaf4beba9e4d1771d029a7d665f923acdeeb4a44424c74a` |
| `neg-dma-uvm-corrupt`, red as designed ('DMA_DATA') | sim 23741 | 9016d24 | fail | `678bbc32d302b0b7bac3f5e3149884088d54c343643264cec572c5da9f7bcacd` |

## ss 4.B results

The loopback image and the bench tool (design 1670 phases 4 and 5; plan 1725). `SsPcieTop` now carries `SsDmaTop` and `SsDmaLoop` behind PF_PCIE: BAR0 on its AXI master, and the DMA bus-mastering through its AXI slave. `sw/bench` holds the VFIO bench tool `ssdma-loop` with its unit tests, the root helper and the bench script. Nothing is programmed in 4.B: the bench runs are plan 4.C's.

**Branches.** The Libero story ran on `cox/ss-4b`. The host story ran on `cox/ss-4b-host`, in a second worktree, so that commits there never touched a tree a Libero build was staging from. It was merged into `cox/ss-4b` with a merge commit (984e25c), so every commit cited below is in the PR's history.

**The integration (Tasks 1–4).**

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `pcie-regen` — red first: `SsPcieTop` wires `PCIESS_AXI_1_S_*`, which PF_PCIE_C0 doesn't have with its slave disabled. Synplify `@E: CS168 … Port PCIESS_AXI_1_S_AWVALID does not exist` | build 885 | 4a67518 | fail | `5c89b2497297bf49b7c3c373d8735bf3ed42a0dd6726c0a578d09bad52eb76b1` |
| `lint-sv` on the new top | lint 23774 | 4a67518 | pass, 0 violations in 40 files | `7bbf8fe11419436af2d18e256cf7d1764d8e0c1f302a3c2f7338e21db807240b` |
| `core-probe` (the components check) on the real `fpga/pcie/components`: `SLAVE_STATE_TABLE_0` Enabled, `SLAVE_SIZE_TABLE_0` 4 GB, both address tables 0x0000, `CLASS_CODE` 0x108000, 29 `PCIESS_AXI_1_S_*` ports | build 886 | 2ce54da | pass | artifact `18a24bdf7747b01795d5101679ff4afad864556b20aea36ed47259029b190d2a` |
| `pcie-regen` with the slave window: timing met, worst slack 4.077 ns on `clk_axi_100m`, 0 unconstrained paths. 4LUT 3713, DFF 1991, LSRAM 10, uSRAM 11 | build 888 | 2ce54da | pass | `cdb05c5b83b3d0af0b3ed4292b3a2f05117f22d7620536e3f63e2b979c28ac9a`; `.job` `01ae30ea33053ab99258b86bd602bc2dee42f9d61b57e1879f36dc55adac2994` |
| `pcie-regen` with the TL/AXI clock groups: no SDC errors (synthesis, placer, timing), timing met at the same 4.077 ns, 0 unconstrained, identical utilisation | build 889 | cd52cee | pass | `638a40728e76e77450086befa4305bce3d8710d5ec9f205c169ad3981369367e`; `.job` `097b51649e521eea141b64e406e88cc1b6ffd2fe379e15eaab00f3863bda3db6` |
| `dma-regs` with the BAR0 master stalling (new in Task 4), 273 checks | sim 23788 | 1608952 | pass | `6a27088b3e5aff6a1bef8d73c77010bb2f2bfe047cc30ad8ba0f50e22e3330c5` |
| `dma-plain-regs`, 233 checks | sim 23789 | 1608952 | pass | `a8b77084cc71d86f497ad7964cf8bb1058c356a908616a08c646a6786dc770de` |

What the builds found:
- **Libero accepts the 4 GB window.** Design 1670 had listed whether it generates as an open question.
- **Task 3 had no red to show.** Build 888, without clock groups, already met timing with 0 unconstrained paths. In its pin-slack report `ltssm_meta[*]:D` has no slack, because SmartTime treats PF_PCIE's `PCIE_1:LTSSM` pins as unclocked, so the path is never analysed. The groups (`pcie.sdc`) state the crossing on purpose, so any TL-clock fabric path added later is cut by intent rather than by accident. Build 889 shows Libero accepts them and nothing else changed.
- **The LTSSM crossing.** It goes through two AXI-clock flops (`ltssm_meta`, `ltssm_sync`); the `ltssm_meta → ltssm_sync` hop is timed on `clk_axi_100m`.

**Retiring `SsPcieAxiResp` (Task 4).** `fpga/pcie/rtl/SsPcieAxiResp.sv`, `verif/pcie/tb/ss_pcie_resp_tb.sv` and the jobs `pcie-resp-regs` (nightly) and `pcie-resp-bursts` (`pr`, the PCIe responder block's smoke) are removed. Every check they made is carried by the DMA benches against `SsDmaRegs`, the BAR0 slave that replaced `SsPcieAxiResp` in `SsPcieTop`:

| `ss_pcie_resp_tb` check | Where it is now |
|---|---|
| ID reads back, is read-only | `dma-regs`: `uvm_reg_hw_reset_seq` and the access checks; ID excluded from writes; INCR read beat 0 |
| SCRATCH full and byte-strobe writes | `dma-regs`: SCRATCH strobes; `dma-plain-regs`: byte strobes |
| unmapped offsets read 0, unmapped writes dropped | `dma-regs`: unmapped words; `dma-plain-regs` |
| the 4 KiB window aliases | `dma-regs`: aliasing |
| BID/RID echo AWID/ARID, OKAY | `dma-regs`: every raw burst checks the ID echo and OKAY |
| INCR reads and writes across ID, SCRATCH and unmapped words, RLAST only on the last beat | `dma-regs`: INCR bursts with the RLAST check |
| a FIXED read repeats one word | `dma-regs`: FIXED bursts |
| random VALID/READY stalls from the master, 20 random SCRATCH round trips | `dma-regs` since 1608952: `ss_axi_mst_driver.stalls` adds 0–3 idle cycles before AW, AR, every W beat, BREADY and every R beat, and the INCR, FIXED and 20-round-trip checks run again with it on |

The last row was a gap. `dma-regs`' BAR0 driver never stalled, so the knob was added in this plan, as Task 4 asked for any row with no match. `ss_pcie_resp_tb`'s comment also said W beats could be offered before AW was accepted, but its code never did that: it waited for AWREADY before the first W. So nothing was lost there.

**The bench tool (Tasks 5–11).** Every `bench-build` run below is Subaya's host lane (`subaya/host`, tool 2026.12-1efe698). The image has `cc` (Debian gcc 12.2.0) and `<linux/vfio.h>`, so the tool builds and is tested there with no hardware.

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `bench-build` — red first: the probes pass (cc, `<linux/vfio.h>`), then `gen_regs.py failed` (no `sw/bench`) | host 23775 | 97ef19f | fail | `318b4446ab16d66a45197453cf0c92ab23ac28430d0e41f58e3d964a4438a9ed` |
| `bench-build`: the header compare passes, then `sw/bench does not build cleanly` (no `build.sh`) | host 23776 | 6637440 | fail | `487aa7719b3701724724ab6418f59b8edc30744d2827db0061c07bfeaa0ae217` |
| `bench-build` — Task 7 red: `ssdma.h: No such file or directory` | host 23778 | 65869d8 | fail | `0ae9ca964d5c00c27a50ebd040402c355e509d4ae1f0e206fa419c01cbf1aa28` |
| `bench-build`: `-Werror` build clean, `ssdma-test: 68 checks, 0 failed`; then no `ssdma-loop` (Task 8 red) | host 23779 | a58a249 | fail | `32b95fcca5a01ec0dc4932f02e985d62755d32375cec54d44af1135e0770b0d1` |
| `bench-build`: `ssdma-loop --fake` `mode=all … errors=0` and `mode=red … errors=0 red_err=4 recovered=1`; then no helper test | host 23780 | 069de17 | fail | `c6e230d89db14583fc649d275de0431e158f170c72d379b76ff290f8778f9116` |
| `bench-build` — Task 9 red: the test runs, no helper to copy | host 23781 | 806bfb7 | fail | `c98fc6dec9fc77f8747f956329f0f32ad49fa7d9ec1581e2cd899a3872b7c344` |
| `bench-build` green end to end: the 17 helper cases pass. **22 s wall, 3.9 s on the runner** | host 23782 | b1a8db5 | pass | `97f7b5fa0b3e6e62996f22decf3dbe2174cdf2344ae95f2227df17a264be92be` |
| `reuse-lint` — ours: `gen_regs.py` holds the generated header's SPDX lines as strings, and REUSE read them as an invalid expression | host 23783 | f220148 | fail | `8223c4536573264306c6c9597997898c0f985a50dcc08e56ef6b805f4b4d1509` |
| `reuse-lint` after `REUSE-IgnoreStart/End` around them (the generator's output is byte-identical) | host 23785 | edd2cf9 | pass | `e1ec39483be6c9d3e2792d39891ce1a74c8ae0bd2b9e57a41830dd95cfebfc63` |
| `bench-build` | host 23786 | edd2cf9 | pass | `5a1a80ee048a7147afe17604d225d755b541679a183ac9136cc8cca83c15f121` |

`bench-build` joins `pr`. It is the stage's one host build-and-test job (design 1670), and it takes 22 s end to end, well under the 5-minute bar for a `pr` job.

The `--fake` figures (about 1.5 GB/s, 1.6 M packets/s, p50 0.5 µs) measure the in-memory model and the host image, not the card. They are printed only to show the modes run. The VFIO path is compiled but not run, because the host lane has no device; its first run is plan 4.C's, on bc2.

Filed: [subaya-platform #1176](https://github.com/Seiraiyu/subaya-platform/issues/1176), a script step before programming in `suya hw run`. Until it ships, a reprogram takes two runs (`sw/bench/README.md`, "Reprogramming").

**Final head.** All at 0cf0f3f, RyuSim 2.4.1-44e4a2d. The `pr` set as it stands after this PR (`bench-build` in, `pcie-resp-bursts` out): 12 of 12 passed. Then `pcie-regen`, and the DMA's `nightly` and negative jobs, since the DMA's verification is the gate for an image that carries it. The tag `evidence/ss-4b` is 0cf0f3f.

| Job | Run | Result | Log sha256 |
|---|---|---|---|
| `bench-build` | host 23822 | pass | `6172d8affed4714c9706bc0dd8b6da20bcf95b9a1c5612b24461efc37f36f339` |
| `lint-sv` | lint 23810 | pass, 0 violations in 39 files | `6dad7ca1eea328139a410b027752ccd8a1f6c45adaf9c7e82918fab47d9cf7fb` |
| `reuse-lint` | host 23814 | pass | `f87f8215161fa395d80d94909875be46830d01c54849369a35cf04a7ce926fe7` |
| `secret-scan` | host 23816 | pass | `ac6a97f838ae75f486d0e9e614c587ac17d40b79b94943dbda77b5e079065109` |
| `kat-regen` | host 23819 | pass | `22be9c3132e9c205e24042751261d6666f775d58a3cbbcea0a9adffc28965ace` |
| `plain-smoke` | sim 23796 | pass, 310 checks | `5f74521046b8407dc0801c1b5e51f775651a636e16c5310271c1c2ee5dec1349` |
| `uvm-smoke` | sim 23798 | pass, 64 checks | `3425f99202566c2aa16b8511af2e1dcd09f32f9c5d371fc3c31cc40dbb28ba79` |
| `golden-kat-dkcheck` | sim 23800 | pass, 23 checks | `f2615dce0a340ecec0f7d4e71d6c9dac178fe49e8ea94781fc29f221496bde52` |
| `bringup-echo` | sim 23808 | pass, 492 checks | `7120452cb618a59ad2bb4a7578e2865e93c991771648f39d39ca27e3292fa747` |
| `keccak-perm` | sim 23803 | pass, 810 checks | `f5b267fb7805d7fb8a7af5da58581751656998ab4cd62f3fd0ef554e1f69694d` |
| `poly-rom` | sim 23805 | pass, 511 checks | `a26c92ca7fe1da6b2bc2cbc185678eb84ae08d684afec028f01dd026d3335f04` |
| `dma-smoke` | sim 23825 | pass, 10691 checks | `7ff54d1bbb2461a531f381bab29bbe6adf89319f9d48f39f9f58b51b1d10cb30` |
| `pcie-regen` | build 890 | pass: timing met, worst slack 4.077 ns on `clk_axi_100m` | `.job` ee269b37a2cfdff926f6ff628d628c24890455357b363b3686c7e3262f5c0380; log 5fe24e942cf58995251a7f498f048ac34ab8fbcf4b85682c670c353e33d510c5 |
| `dma-regs` | sim 23799 | pass, 273 checks | `153a073f1978f68d6fef12d64caeb5dcdfea12cefee051464134b4e7fd3c7c44` |
| `dma-sg-random` | sim 23801 | pass, 415867 checks | `0963f6a2180c96f4bc21a96f8f8abcceccd7835fe18b45f7595adeae697d9d1a` |
| `dma-ring-wrap` | sim 23802 | pass, 26835 checks | `3624b67701fced90b3b7bf844e22858df3b753daa294016817be35f9fc8f387c` |
| `dma-backpressure` | sim 23804 | pass, 11048 checks | `266e909f72afdac8dda8beea7aa39dbb76a98f1e4e1170bec1f1f2c7e6e9648e` |
| `dma-errors` | sim 23806 | pass, 15255 checks | `53001a63420cde9fc00518a03e7d074887a75625016bbfaa0aef5785c60ddd2c` |
| `dma-noninterference` | sim 23807 | pass, 40003 checks | `700231f2064cbe40dc92a4520953aa912188a32715c4fb682c38008db585ca06` |
| `dma-plain-fifo` | sim 23809 | pass, 176340 checks | `ef5e463b0c1386002974cabcb333bbf5a2b61b841c61583dd8b95f23477f34fb` |
| `dma-plain-regs` | sim 23811 | pass, 233 checks | `57cf7785a635adba6c1f5c15a48c960ee1c4c7d49b4af6ff88e7504bc01e1081` |
| `dma-plain-smoke` | sim 23812 | pass, 4138 checks | `c1e84ac1f2e6ff82685f0f9714b7ccbb8f705c0ea5fbf4ea39bcd0518cd972a7` |
| `dma-plain-sg` | sim 23813 | pass, 160138 checks | `0ae0d2c1c1b10a85818aaf014c6243a49a4e473ffd37c392c4041b4cc781bf2f` |
| `dma-plain-wrap` | sim 23815 | pass, 10767 checks | `e553d7cda95502a3f779eaf690ab9774de0fc4bc416bde81eacb9b02dd99176c` |
| `dma-plain-backpressure` | sim 23817 | pass, 4299 checks | `1f4350dd9d723c54b6bd7709748a25864128908a61777c4e65a6acd82cb24876` |
| `dma-plain-errors` | sim 23818 | pass, 6550 checks | `10e31945e3500b9f80bae3b51bb5693ad9c582b2f7bf1e0de4cd6b89699fd70d` |
| `dma-plain-reset` | sim 23820 | pass, 38297 checks | `8d0930d0b8578bdd75cd9fb75c32fd104df102acfaeff749824a0e129432dd55` |
| `dma-plain-rollover` | sim 23821 | pass, 659834 checks | `12da0063c699855162ab4bfc0c21d64a336aad7b5da1e248712964a57f941ff9` |
| `neg-dma-plain-leak` | sim 23823 | red as designed | `8ea7805b8274ab97e64b1eaf2b3aaddf59a2620380f42c2a3010a898efa0a8bf` |
| `neg-dma-plain-corrupt` | sim 23824 | red as designed: C2H descriptor 1 word 1 off by one bit | `5e7038607e1bf18ee3a7d6ac56f3a9fd416348d74214bf228df267c31b87e380` |
| `neg-dma-uvm-leak` | sim 23826 | red as designed: `NONINTERFERENCE` | `aee54ff495bd08c6cbaf670e71ba3edeadee037ca74da8131a5ec6f6fd86b804` |
| `neg-dma-uvm-corrupt` | sim 23827 | red as designed: 3 of 10691 checks | `8ac0b93c757cd7ba839c826408dc12b4ef457fc2d17a2ed5383503387d8684e2` |

## ss 4.C results

Loopback on the kit (design 1670 phase 6; plan 1726). **Done: Gen2 x4 loopback green on the kit, build 912.** The run ids of the bench runs are in `docs/hw/runs/`. Remote runs need no one at the bench (coxswain ruling, plan 4.C), so the coxswain ticks R1 to R7 on the run id and its captures. Only H1 to H4, David's sitting, need a member. The design's wording "with David or Tige at the bench" is superseded by that ruling, which is a note, not a deviation.

**The bench prerequisites (Tasks 1–3).** All host runs are Subaya's host lane.

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `bench-build` — Task 1 red: `ssdma-loop --fake --mode id` is refused (no id mode) | host 23869 | 4edcf86 | fail | `6c7dae775e22671b69ef22f19e7956dc28a879f63c5540827e7b8c0cb03a962a` |
| `bench-build` with `--mode id`: `SSDMA_RESULT mode=id bytes=0 errors=0 id=0x5353504300000002 link=0x0` | host 23871 | bc1efd0 | pass | `0080e6a86c110c3546f65005a3521c71ef524807ce536f2016b85458c8a083d8` |
| `bench-build` — Task 2 red: `run-loopback_test.sh` fails every case (the old script calls `sudo`, exit 127) | host 23873 | db32b67 | fail | `1f759284e46a81c6c76d71f1e38948ac388559825cae816c023a789b18cfe8a5` |
| `bench-build` with the bench modes: `run-loopback_test: every case passed` (22 cases; the plan counted 21). 83 s wall, 58 s on the runner, still under the 5-minute `pr` bar | host 23875 | fa1d0a6 | pass | `9052d6caaa0420558873df3cb47a14d6a99e88d4ff743439921c81e244ac3b90` |
| `reuse-lint` after Task 3's docs (the memlock drop-ins, David's window) | host 23879 | 333715c | pass | `e708649a7ad345b4dc1585449fcd71a197ad8b75dcf58b71ee7392ed1941e8ae` |

**The image (Task 4, R0).** `rtl/` and `fpga/` are unchanged since 0c6b2d9 (`git diff 0c6b2d9 -- rtl fpga` is empty), so this build is 4.B's final image (build 890) rebuilt at the branch head, for the bench runs to name.

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `pcie-regen`: timing met, worst slack 4.077 ns on `clk_axi_100m`. 4LUT 3713, DFF 1991, the same as build 890. Libero 2026.1 | build 891 | 333715c | pass | `28fbf14f0fce7fad3ca186e30b77606543a6544f7e49aacaed031590c4a9e16a`; `.job` `699f4a5ccc725fa70a5db868b94b6daf5bd16a310156e2b25f361e8c26c9ed18` |

**The diagnostic image (Task 9a).** R3 found no device, and the loopback image can't say why (no UART, and LINK reads only after enumeration). `fpga/pcie-diag` is the same endpoint plus a status line on the console UART: PERST#, the TX PLL lock, PCIE_INIT_DONE and the LTSSM state (`fpga/pcie-diag/README.md`).

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `lint-sv` with `SsPcieDiagTop` and `SsPcieStatus` | lint 24763 | 5e59911 | pass, 0 violations in 41 files (both new files among them) | `a68f56d94054c29285660eb86c8ff37ff5d5d2047b9a83093b1fd410e7a6410e` |
| `pcie-status`: every line byte for byte through a power-up sequence, the sticky `seen`, a glitch that starts no line, the heartbeat | sim 24764 | 5e59911 | pass, `checks=10423 errors=0`, RyuSim 2.4.1-44e4a2d | `a85c32e88da3fb1162a2d6ca6c987dae81a5285b828f6cc00b2e527ce88469dc` |
| `pcie-status` red proof: `seen` made non-sticky on purpose (reverted at fbd3997, RTL identical to 5e59911) | sim 24767 | 14b4141 | fail, `errors=7`, as intended | `d92c016b2bbeef540441ae7b941360bb3540e7162288a6425c6a8d0537f48709` |
| `pcie-diag`: timing met, worst slack 4.027 ns on `clk_axi_100m`. 4LUT 4010, DFF 2194 (891's plus 297 and 203 for the status line). `BUILD_COMMIT` 7f70e88b. `o_uart_tx` on R4. The whole `Design_Initialization_Data_Report` (PCIe controller and bridge, the four XCVR_0 lanes, the TX PLL) is identical to build 891's apart from its header | build 899 | 7f70e88 | pass | `bd580d08fc769ae25a6c4613afec71e5b7d73ea37106f4a7be9bc0a6e13156cd`; `.job` `23cfc86c17544771a9cb087f9168331b0d8a00013f58dc1d89cf5a081fa24763` |

It needed two Subaya bot PRs to `main` before its first build (SlotShield #65 and #66; subaya-platform #1186 and #1187). It is programmed only on the coxswain's go, after David's `lspci -vvv` answer.

**The root cause, and the fix.** Builds 891 and 899 never trained a link. Microchip's AN4597 demo image did train, in the same slot, which put the fault in our image (`docs/hw/runs/hw-318-322.md`). Diffing our component configuration with the demo's found one PHY difference. Our PF_TX_PLL had `TxPLL_OUT` 5000, but UG0685 (DS50003188K, `CLKS_FROM_TXPLL_TO_PCIE_#`) says a link that mixes Gen1 and Gen2 needs 2500. A Gen2 endpoint is that case, because it trains at Gen1 first. We had misread the setting as the lane rate. Fixed in 0a161e3 in `fpga/pcie` and `fpga/pcie-diag`.

With the fix, the link trained x4 but only at 2.5 GT/s. That was a host cap: bc2's firmware leaves an empty root port's target speed at 2.5 GT/s. Kernel lockdown refused a `setpci` retrain, so we rebooted bc2 with 912 in the kit's flash, and the port then trained at 5 GT/s (`hw-323-324.md`). **The kit must hold a working image when bc2 boots.**

| Check | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `pcie-regen` with `TxPLL_OUT` 2500: timing met, worst slack 4.077 ns on `clk_axi_100m`. 4LUT 3713, DFF 1991. Compared with 891's initialization data, one register differs: Q0_PMA_CMN `TXPLL_DIV_1` 0x00320014 → 0x0019000A. No port-width warnings | build 912 | 0a161e3 | pass | `7b3948d6b96152f29fd35461aaeec43fdd36f0b224eb38fdbfc1b3cdcd44d3ac`; `.job` `5f5e29e48b0261ff34e0724b94ca93c23245d36ca49579b12d89aeafe21f1561` |
| `apb-probe`: `SsApbProbe`, the DRI/PCIESS APB register poller (parked: simmed, not wired into `SsPcieDiagTop`, because the fix made it unnecessary) | sim 25429 | 6a2bbb0 | pass, `checks=89 errors=0`, RyuSim 2.4.1-44e4a2d | `b80c024a632f12f1d477026c36f958c25fd99a18da9aaa3ac033c0298b1a7d3e` |
| `pcie-status` after the `SsPcieStatusLine`/`SsLineMux` split | sim 25430 | 6a2bbb0 | pass, RyuSim 2.4.1-44e4a2d | `b61ebabfa1e9000cf77e5548ab634d4dcdd3434375f633309fbd8223c8cdda0d` |
| `lint-sv` | lint 25428 | 6a2bbb0 | pass | `565482421dc6faa6c20df20014723bce511a884aa693d0003a3acc1ba4c0842b` |
| `apb-probe` on the RyuSim 2.4.2 pin, after merging `main` | sim 25723 | 9cee261 | pass, `checks=89 errors=0`, RyuSim 2.4.2-9b1369c | `6d5c144f697792d50671977b0f3d95deb0e6680a62e3d7edf749e9649bb8e68a` |
| `pcie-status` on 2.4.2 | sim 25724 | 9cee261 | pass, `checks=10423 errors=0`, RyuSim 2.4.2-9b1369c | `e3dd11bfe3a579128be2aed0e5470ed0e139339c5384307e6776aefc6faa5e65` |
| `lint-sv` on the merged head | lint 25725 | 9cee261 | pass, 0 violations in 46 files, svlint 0.9.3-cd4e620 | `056a19a63d27041694910b973cba588f820e2040591cc6b3f16795b1fd4f7067` |

**The bench runs (Tasks 5–13).**

| Step | What it shows | Bench run | Result |
|---|---|---|---|
| R1a | `run-loopback.sh ready` fails before David's window: memlock 8 MiB, no helper | [309](../docs/hw/runs/hw-309.md) (305, 306 [before #1177](../docs/hw/runs/hw-305-306.md)) | red as expected: `memlock_kib=8192 helper=no device=none detail=memlock_below_64MiB`. Script from the repo at 333715c (`--script-source repo`, suya 0.45.0) |
| R2 | program build 891 while the kit is still on its standoffs: PROGRAM and VERIFY pass | [310](../docs/hw/runs/hw-310.md) | pass; `.job` sha256 equals build 891's |
| H1–H4 | David's one sitting: the helper and the memlock drop-ins over SSH, then bc2 off, the kit **directly into a slot (no riser: only x1 risers to hand)** on its own 12 V, and a cold boot | — | done 2026-12-26 (David) |
| R1b | `ready` passes: memlock 256 MiB, helper runnable | [311](../docs/hw/runs/hw-311-312.md) | pass: `memlock_kib=262144 helper=yes` |
| R3 | enumeration at Gen2 x4, BAR0 assigned, the ID register reads back | [312](../docs/hw/runs/hw-311-312.md), [324](../docs/hw/runs/hw-323-324.md), [325](../docs/hw/runs/hw-325-331.md) | 312 fail (no link, builds 891/899); 324 fail on `link_speed` only (2.5 GT/s, host cap); **325 pass** on 912: `speed=5GT/s width=x4 bar0=8000300000`, ID `0x5353504300000002`, group 29 alone, no DMAR |
| R4 | the loopback sweep, 10 GiB, `errors=0` | [326](../docs/hw/runs/hw-325-331.md) | **pass**: `bytes=10740886312 errors=0`, no DMAR |
| R5 | throughput (≥400 MB/s each way, at 64 KiB), packet rate (≥100,000 pkt/s at 1,600 B), latency (recorded, no bar) | [327, 328, 329](../docs/hw/runs/hw-325-331.md) | **pass**: 404.0 MB/s (card H2C 404.0, C2H 404.0), only 1% over the bar, with a shared limit still to identify; 119,582 pkt/s; p50 9.9 µs, p99 10.4 µs |
| R6 | the red run: at least one DMAR fault, every one naming our device, with the count | [330](../docs/hw/runs/hw-325-331.md) | **pass**: ERR_DATA, H2C halted; **1** DMAR fault (DMA Read, `[85:00.0]`, `0x15000000`, reason 0x71), none other; 303,104 bytes clean after a soft reset; bc2 up |
| R7 | reprogram without a reboot, in one run (`--pre-script`, subaya-platform #1176) | [331](../docs/hw/runs/hw-325-331.md) | **pass**: `removed 0000:85:00.0`, PROGRAM and VERIFY, rescan at 5GT/s x4 with the same BAR0, sweep 1,113,550,312 bytes `errors=0` |

## ss 5.A results

The job format and the engine program (design 1738 phases 1 and 2; plan 1741). `rtl/mlkem/ssMlkemPkg.sv` fixes the job format, the buffer layout and the micro-op encoding. `rtl/mlkem/tools/mlkem_prog.py` holds the program and generates the ROM (`ssMlkemProgPkg.sv`), its C copy (`verif/mlkem/prog/ss_mlkem_prog.h`) and the host header (`sw/bench/ssmlkem_job.h`). A C interpreter (`verif/mlkem/prog/ss_mlkem_prog_exec.c`) runs the program job by job, as the engine will, and `mlkem-prog` runs it over every NIST ML-KEM-768 case before any engine RTL exists. Every run below went through `ci/run` on Subaya, one at a time. The host lane has no simulator, so no RyuSim version applies.

**Why NIST is the independent check.** The interpreter uses the golden model's building blocks (NTT, CBD, SampleNTT, the codecs, the hashes) for each micro-op, and the random chains compare it with the golden model's whole-function ML-KEM. Agreement with golden alone would not catch a bug the two share. So every NIST case goes through both the program and the golden model's own functions, and each must equal NIST byte for byte. A NIST/golden disagreement fails the run even where program and golden agree.

| Run | Shows | Id | Commit | Result | Log sha256 |
|-----|-------|----|--------|--------|------------|
| `lint-sv` | `ssMlkemPkg.sv` lint-clean (0 violations in 40 files) | lint 24298 | 419ac7d | pass | `033ab46b756b9ae47c1ea29e95480aa1f36b1fbdc1eb4495eb93fb9a2a6ee923` |
| `mlkem-prog`, red | the job exists and runs; no generator yet | host 24299 | e045ecc | fail as expected | `092f0026b9e6cf49cb78c9c0bb9c59e2a9e83452af392aa848a98abc2c4562eb` |
| `mlkem-prog`, red | `--check`: the program passes its static checks, the three generated files are fresh; the build fails, no interpreter or test yet | host 24300 | 892bcca | fail as expected | `1b65a21c205f6c741ed952eac36bda1bf0179a02c931f314bea7f08931034879` |
| `lint-sv` | `ssMlkemProgPkg.sv` lint-clean (0 violations in 41 files) | lint 24301 | 892bcca | pass | `3e9e5ecc015b7595386a35b661470277f9092cb648a73a7cc23f3c9ce4494bb7` |
| `reuse-lint` | the generator's printed licence lines are fenced | host 24302 | 892bcca | pass | `60f3533e6dfe02505795bedab023fa50265a2462bb4adb4d3b0140d04d4adcf1` |
| `mlkem-prog`, red | the test compiles under `-Werror` with no diagnostic; gcc stops on the missing `ss_mlkem_prog_exec.c` | host 24325 | 866b86e | fail as expected | `f4fd4e3a00efa14c9cd45a4127548e2cf146cbd10661c6f2ff2b354e64084c74` |
| `mlkem-prog` | 167 NIST cases (program and golden both equal NIST), 1,000 random chains with tampered decaps, 125 bad-ek/bad-dk rounds, 9 framing cases: `PROG_RESULT cases=4926 checks=35160 errors=0`, no program faults | host 24386 | b4f0776 | pass | `0206841f5d30550a9757f2b20a73006c9ed08673b65caab6b10a5631516ae32e` |
| `neg-mlkem-prog` | ENCAPS's first SAMPLE (micro-op 56) with an index byte flipped: `errors=1050`, first `PROG_CHECK FAILED encaps c equals NIST (case 26)` | host 24476 | b4f0776 | fail as expected | `aacadf2a4f8e53339f6196158bbdf8c8493a32fa5ee9dcfbb0edfcf2db2cc00f` |
| `mlkem-prog` at the docs head (no code change since b4f0776) | the same `PROG_RESULT cases=4926 checks=35160 errors=0` | host 24612 | 77f5af4 | pass | `ad18c019746c614b6cc313380333c8a3a9ceba7ac4aa80c67fa008881db7e688` |
| `lint-sv` at the docs head | 0 violations in 41 files | lint 24613 | 77f5af4 | pass | `6f299c5ee193e658dd3250baab59e355d1d118b0fe1e3bf09cc77ae47cd223df` |
| `reuse-lint` at the docs head | the new READMEs carry licence information | host 24614 | 77f5af4 | pass | `11a7b6c8a37fcbfb0d798f1ddda4a35542461bd9d39e3318b9af973985d9da74` |
| `secret-scan` at the docs head | no secrets | host 24615 | 77f5af4 | pass | `ee8cd1295ffdc0c1bbf0e92d41a7d02df0a1882cc3cfc83698722dcb135c0cfe` |

The cited commits are kept by tags, since the merge squashes the branch: `evidence/ss-5a-t1` (419ac7d), `evidence/ss-5a-red1` (e045ecc), `evidence/ss-5a-red2` (892bcca), `evidence/ss-5a-red3` (866b86e), `evidence/ss-5a-prog` (b4f0776) and `evidence/ss-5a-final` (77f5af4).

**Program size:** KEYGEN 44 micro-ops, ENCAPS 61, DECAPS 85, EKCHECK 6, DKCHECK 5 (201 ROM words of 70 bits). The liveness check proves the 10 polynomial slots enough (design 1738 expected about 12).

**Cycle model (provisional, plan 1741 decision 5),** from run 24386:

| Kind | Jobs | `job_cycles` | `job_cycles − sample_cycles` |
|------|------|--------------|------------------------------|
| keygen | 1,025 | 8,910–9,014 | 6,781 |
| encaps | 1,175 | 11,664–11,768 | 9,535 |
| decaps | 1,177 | 16,461–16,565 | 14,332 |
| decaps-tampered | 1,000 | 16,461–16,565 | 14,332 |
| ekcheck | 270 | 414 | 414 |
| dkcheck | 270 | 382 | 382 |

Every job of a kind leaves the same value once `sample_cycles` is subtracted, and tampered decaps equals decaps: the program has no step whose time depends on anything but ρ. The figures agree with design 1738's estimate (DECAPS ≈ 16,400 cycles, 164 µs at 100 MHz; meeting the 150 µs objective is ss 7's). They are estimates until plan 5.B pins `LAT_SEQ`, `LAT_CODEC_C`, `LAT_MOVE_C` and the Keccak/sampler overlap to the RTL.

**What this does not show:** anything about RTL. The packages carry no logic and nothing instantiates them yet. The engine's KAT-green evidence is plan 5.B's.

## ss 5.B results

The ML-KEM-768 engine RTL (design 1738 phases 3–5; plan 1746). Every run below went through `ci/run` on Subaya. Each RyuSim run used the pin in `.suya/toolchain.lock` at its commit, and its row gives the full version: RyuSim 2.4.1-44e4a2d up to the merge of ss 2W (2f33333), RyuSim 2.4.2-9b1369c from contingency C (61bb737) on, and RyuSim 2.4.3-88c1df4 from 04d82bb on. The host and lint lanes have no simulator.

**Where it stands: the engine is KAT-green in UVM on RyuSim 2.4.3-88c1df4.** All 167 NIST ML-KEM-768 cases pass, as do the random chains, the error and back-pressure test and the non-interference bench, and the three negatives fail as they must. The runs are at cad2d12, whose RTL and benches are those of 40ba6df; cad2d12 changes only the two jobs files (the UVM jobs run without a trace, below). The first UVM run found a real fault in our RTL, described next. Timing: the engine measures **175.2 MHz** at the 5.0 ns constraint (build 1018), so it doesn't meet 200 MHz. Design 1738's amended gate is a measured figure recorded for ss 7, not "met".

### The role fault

**What was wrong (sim 28866).** Encaps returned a wrong c2, from byte 960 on, and an honest decaps returned a wrong K. The ten polynomial slots sit behind three roles: F (source), G (second operand) and D (result). `SsMlkemPolyFile` ORs together the address and data of every role that selects a slot, so a role that isn't in use must drive zero. A role picks its slot by the low four bits of its operand's address, whatever memory that operand is in. DECODE's source is a word buffer, not a slot, but role F still reads the low bits of the buffer address as a slot number. In five of the program's DECODEs (micro-ops 45, 95, 132, 179 and 191) that number is the slot DECODE is writing. The engine masked role F's write enable but not its write address and data, so the NTT's last address and data were ORed into those five DECODEs' writes and words landed in the wrong places.

**Why no earlier test saw it.** Until sim 28866, every 5.B result came from unit benches, the C interpreter, lint and synthesis. **None of them ran a valid encaps or decaps through the whole engine**, so none supported a claim that the assembled engine was correct. The unit benches have their own memories. The C interpreter runs the same program but doesn't model port muxes. The generator checks that the slots a micro-op names are different, but doesn't count a buffer address as naming a slot. The only bench that ran the whole engine was the UVM one, and RyuSim couldn't build it before 2.4.3.

**The fixes.** Every mask is a decode of the public micro-op. No register was added and no cycle count changed.

| Mask | Was | Effect | Fixed in |
|---|---|---|---|
| Role F and D NTT write address and data | none | **wrong c2 and K** (sim 28866) | 7ab90ec, `is_ntt` |
| Role F read address from the codec | `is_cod`, so also on in DECODE | no wrong result known | 7ab90ec, `is_enc` |
| Role D write port a from the codec | `is_cod`, so also on in ENCODE | none: the write enable is 0 there (sim 29096) | 40ba6df, `is_dec` |
| Role D write port a from HashIo | `is_hio`, so also on in HASH | none: the write enable is 0 there (sim 29445) | 40ba6df, `is_smp` |

The last one was hidden at first: the role checker stopped reporting after four errors per rule, and ENCODE used up all four. 46d9844 limits the reports per check and micro-op kind instead, and sim 29445 then showed both.

**What catches it now.**
- `ss_mlkem_role_check` checks every role's reads and writes on every cycle. It is bound in the UVM bench, on both twins of the non-interference bench, and in `mlkem-top`.
- `mlkem-top` runs whole keygen, encaps, decaps and tampered-decaps jobs through `SsMlkemTop` against the golden model, without UVM. A future gap in RyuSim's UVM support can't leave the assembled engine untested again.
- `mlkem-smoke`, the same kinds of job in UVM, is in the `pr` set.

**Left out on purpose.** Role F's select could also depend on the operand's memory space, so that a buffer address never selects a slot. That adds logic in front of the slot read-address registers, the path that limited the clock in build 929. `ss_mlkem_role_check` guards the rule instead.

#### Audit: every shared port and AND-OR mux in the engine, at 40ba6df

Two kinds of select exist. An **AND-OR mux** is right only if every term except the wanted one is zero. A **priority mux** (`?:`, `if`) picks one driver, so a leftover value elsewhere can't reach it. Every mask below is a decode of the micro-op's public fields.

**Polynomial roles (`SsMlkemEngine` into `SsMlkemPolyFile`), all AND-OR.** "Used by" is what the micro-op table in `ssMlkemPkg` says.

| Port | Used by | Terms and masks |
|---|---|---|
| F read a | POLY, ENCODE | NTT `is_ntt`, basemul `is_bm`, elem `is_el`, codec `is_enc` (was `is_cod` until 7ab90ec) |
| F read b | NTT, INTT | `is_ntt` |
| F write a, b (enable, address, data) | NTT, INTT | `is_ntt` (address and data were **unmasked** until 7ab90ec: the fault) |
| G read a | BM, BMACC, ADD, SUB | basemul `is_bm`, elem `is_el`. COMP and DECOMP don't use G but drive it with F's own address: on F's slot the OR leaves the address unchanged, and no other slot is read then |
| D read a | NTT, INTT, BM, BMACC | `is_ntt`, `is_bm` |
| D read b | NTT, INTT | `is_ntt` |
| D write a | POLY, CBD, SAMPLE, DECODE | `is_ntt`, `is_bm`, `is_el`, HashIo `is_smp` (was `is_hio` until 40ba6df), codec `is_dec` (was `is_cod` until 40ba6df) |
| D write b | NTT, INTT | `is_ntt` (address and data were **unmasked** until 7ab90ec) |
| wipe | WIPE | priority on port a's address; data masked with `!i_wipe_en`; port b's enable forced off |
| read data out | | AND-OR over the slots by the role's select: one slot matches at most, so one term at most |

**Word roles (`SsMlkemEngine` into `SsMlkemWords`).** Addresses, spaces and the RAM ports are priority muxes, so an idle unit can't merge into another's address. The write enable and the write data are AND-OR, masked by `is_hio`, `is_cod` and `is_mov`, which exclude each other; each unit raises its own enable only in the kinds that write words (HASH; ENCODE; SELECT, MASK, COPY). Role B is zero outside `is_mov`. The read data out is AND-OR on the role's space, delayed to the data: the spaces exclude each other.

**`done`** is an OR of the units' pulses. Only the started unit can pulse.

**Inside the units:**
- `SsMlkemHashIo`: the push word is masked by `t2_q` and its inverse; the slot write by `is_cbd` and `is_sample`, from its own latched kind.
- `SsMlkemCodec`: the shift terms are masked by a one-hot of d; the insert by `enc` and its inverse.
- `SsMlkemCmp`: the write word is masked by `is_copy`, `is_sel` and `is_mask`; the flag select by three values of one field.
- `SsMlkemFrame`: the response word is masked by `w0_2_q`, `w1_2_q` and "neither", which come from two different read indices.
- `rtl/poly`: `f_sel24` selects by a bit and its inverse; basemul's accumulator is masked by `acc`.

**Left as it is, on purpose:** role F's select is the low four bits of `a_addr` whatever space `a` is in, so an idle F can still name D's slot. Decoding the space there would add logic in front of the slot read-address registers, build 929's limiting path. The masks make the overlap harmless, and `ss_mlkem_role_check` checks them on every port, every cycle, in every engine bench.

**One mux depends on state, not on a mask:** the codec ORs new bits into its accumulator above the fill count, so the bits there must already be zero. The codec benches cover that for all four values of d.

### Reading the engine's UVM runs

- **They run untraced.** A traced RyuSim run's memory grows with its length (RyuSimAlt#916). The first NIST shard was evicted at about 9.6 GiB (sim 29459), and we cancelled the other three on the same curve (29460, 29461, 29463). None of the four gives a verdict. With `trace = false` a shard stays at or below 0.5 GiB. If an untraced shard fails, rerun only the failing vectors with `CI_TRACE=on`.
- **Sizes.** Four NIST shards, 190 to 216 s each, of 42, 42, 42 and 41 cases (25 keygen, 50 encaps, 52 decaps, 20 ekcheck and 20 dkcheck in all). `mlkem-uvm-rand` keeps `+kat_rand=8`.
- **Constant latency.** With the public SAMPLE cycles subtracted, every job of a kind takes the same time, end to end: keygen 7,359 cycles, encaps 9,841, decaps 14,557 (tampered included), ekcheck 413, dkcheck 394.


**Merging main (ss 6.A, 6.B), c9bbb1a.** ss 6.A moved the generated host headers to `sw/include/`, so 5.B's references moved with them: the UVM jobs' sources, `ss_mlkem_prog_exec.h`'s include and `ssMlkemPkg.sv`'s header comment. ss 6.B added `SsDmaTop`'s input `i_irq_hw`. No 5.B file elaborates `SsDmaTop` and no 5.B job compiles `rtl/dma`, so nothing needed a tie-off and no DMA job was rerun for 5.B. The Task 17 rows below at c9bbb1a are the reruns.

**The PR #68 review (2026-12-27), rows marked R.** The review found seven things, and all are fixed at 369ec5d:
- The wipe checker now counts the wipes owed (one per reset, job and error response) against the wipes done. A job that begins with a wipe still owed fails, and the test's end check needs done == owed. It is bound on both twins of `ss_mlkem_ni_tb`, and its negative is `neg-mlkem-uvm-nowipe`. The checker and its negative ran with the UVM jobs on 2.4.3 (sim 29498).
- The ROMs accept `RD_LAT` 1 to 4 only. Any other value raises an elaboration `$error`, which `neg-mlkem-rom-badlat` shows.
- Stale comments are fixed.
- A false "sim build 933" row is removed, and the RyuSim versions are given in full.
- Every cited commit is tagged `evidence/ss-5b-<sha>`, with `evidence/ss-5b-red` on b3ce9c3.
- Design 1738's amendment now covers the throughput claim.

### Runs

| Task | Run | Shows | Id | Commit | Tool | Result | Log sha256 |
|------|-----|-------|----|--------|------|--------|------------|
| 1 | `mlkem-prog`, red | `ci/host/mlkem-prog.sh` runs `--selftest` first; the generator doesn't have it yet | host 24668 | d029e24 | host | fail as expected | `49060284670a3b09490c2d567ee5578f2c0052e615db0b9357974ea4fb1b9ce6` |
| 1 | `mlkem-prog` | the generator's self-test (5 cases: each broken program is refused), then every NIST case and the random chains | host 24669 | db9dc35 | host | pass | `9d43f0388aad1cb934273d8c67bfb2202f601bc965c6598e7af222ddeadd6ae8` |
| 1 | `neg-mlkem-prog` | the narrowed `expect_log` (`PROG_CHECK FAILED encaps c equals NIST`) still matches | host 24673 | db9dc35 | host | fail as expected | `bcf4f2fa3b5475b7a9c212ca02561c5ef6e99da94bf2f56b37bb8cd2e23a41ef` |
| 1 | `lint-sv` | package and regenerated ROM lint-clean | lint 24725 | db9dc35 | svlint 0.9.3 | pass | `e225cfbc0623538ab7cbf3c0f6048b35d2b69f23c354c4c5273913563e031883` |
| 2 | `mlkem-prog`, red | the test pins `ekcheck` = 405 and `dkcheck` = 386 cycles; the package has no `LAT_DEC_C` yet | host 24726 | e32a175 | host | fail as expected | `5b7bcd50db12bf63589912bcd0bbfe47b1a5eb4913bc27a60a35405eb1b4b873` |
| 2 | `mlkem-prog` | the cycle model pinned to the RTL's schedule (below) | host 24727 | 2c311b6 | host | pass | `145625496964bb16dab62343392a534130456995cba9d74b462dc9e730ac84b4` |
| 2 | `lint-sv` | | lint 24728 | 2c311b6 | svlint 0.9.3 | pass | `53e96617c6b12eadc0dc639d86b2e0aa05cfcd90c4705c33a7567feac5b4c79a` |
| 3 | `mlkem-smoke`, red | the UVM env elaborates; the only error is the missing `SsMlkemTop` | sim 24758 | b3ce9c3 | RyuSim 2.4.1-44e4a2d | fail as expected | `313183ac1b2d3c5d38be3aadcad348cdbaee2b15a85a8fd6f2851c7585b6d7e6` |
| 5 | `mlkem-codec-encode`, red | `ci/run` refuses before upload: `rtl/mlkem/SsMlkemCodecCtrl.sv` isn't in HEAD | — | d26d056 | — | refused as expected | — |
| 5 | `mlkem-codec-encode` | ByteEncode_d, d = 1, 4, 10, 12, against the golden model, and the encode latency `LAT_ENC_C` | sim 24765 | 8b44d21 | RyuSim 2.4.1-44e4a2d | pass, `checks=963 errors=0` | `3aeb236ada5d7639f09cc118f662394b91859c8b306cf6222fc8182e15d5564f` |
| 5 | `mlkem-codec-decode` | ByteDecode_d and `LAT_DEC_C` | sim 24779 | 8b44d21 | RyuSim 2.4.1-44e4a2d | pass, `checks=963 errors=0` | `9a818a4144486a01b6715b6c9010c50e08107d343fe8b5a5d3d842327b9290f1` |
| 5 | `mlkem-codec-mod12` | every 12-bit value: 0..3328 not flagged, 3329..4095 flagged (FIPS 203 §7.2) | sim 24780 | 8b44d21 | RyuSim 2.4.1-44e4a2d | pass, `checks=3127 errors=0` | `a09ac653a235961e4c0a9268920130237c0b625de8f2e80a8078751a5924b5cc` |
| 5 | `lint-sv` | | lint 24793 | 8b44d21 | svlint 0.9.3 | pass | `7683ddf37b8cf007cccf03e484d8bf2f29c0794416b7c72de14489c589e611c9` |
| 6 | `mlkem-cmp`, red | `ci/run` refuses before upload: `rtl/mlkem/SsMlkemCmp.sv` isn't in HEAD | — | 6f4e3c6 | — | refused as expected | — |
| 6 | `mlkem-cmp` | CMP, SELECT, MASK, COPY and the three check flags, including every single-bit compare | sim 24794 | 144bb68 | RyuSim 2.4.1-44e4a2d | pass, `checks=1786 errors=0` | `8bf8fda177a9811d08e7d5caacf975361b2798b1cce3e5ed817a1fc055ce86ec` |
| 6 | `lint-sv` | | lint 24807 | 144bb68 | svlint 0.9.3 | pass | `505473ca5986504870f056b958ce438f6547fd7e9fc7f824e08367f061eeb05c` |
| 7 | `lint-sv` | `SsMlkemHashIo` | lint 24821 | be391b2 | svlint 0.9.3 | pass | `54045f32363d4396f7eb43fafa9abe65e3baf4ca60cd774faeea532bcebc6731` |
| 8 | `lint-sv` | `SsMlkemPolyFile` (the chain form, since replaced; see below) | lint 24824 | ea6153c | svlint 0.9.3 | pass | `d075d51e77749f155a19ef153d39c9fa4d39e8e6b4b46298a806bfc7d1126548` |
| 9 | `lint-sv` | `SsMlkemSeq` | lint 24829 | d6c0256 | svlint 0.9.3 | pass | `89d3cd003a21fc33f1b16b6256b50bae789381297a6055ebca4dce58480146c0` |
| 10 | `lint-sv` | `SsMlkemFrame` | lint 24830 | 33c0c1e | svlint 0.9.3 | pass | `8b692417bff6457da1267ff5eb94977ca4d418f4750d4cd2da73cbe8da321ce2` |
| 11 | `mlkem-smoke` | **blocked:** the generated C++ doesn't compile (`ryu_cls.p_uvm_pkg.hpp`: member access into incomplete type `TimeSlotScheduler`), RyuSimAlt#921 | sim 24847 | 88dcc8b | RyuSim 2.4.1-44e4a2d | fail (RyuSim) | `420f72406911dd007cbbfb7b7f74a857f7356a53ed60ea36801eb626f25d7770` |
| 13 | `mlkem-uvm-ni`, red | `ci/run` refuses before upload: `verif/mlkem/tb/ss_mlkem_ni_tb.sv` isn't in HEAD | — | bcce10b | — | refused as expected | — |
| 15 | `mlkem-ct-greps`, red | a probe module with a secret before `?:` (commit ba6b05a, reverted in 12fd52f) is caught by grep 2 | host 25200 | ba6b05a | host | fail as expected | `5124ecf08fef4973662aaaae24aae4643297033523b8729672ddf19f537d9380` |
| 15 | `mlkem-ct-greps` | greps 1–3 print nothing; grep 4 prints D1 (`SsMlkemFrame.sv:100`) and D2 (`SsMlkemHashIo.sv:116`) only | host 25204 | f7adcb7 | host | pass | `52b98f3dc676593fa1b2aa30ddbb0b9ab4add5439f7f8354354e62fe9ebb217d` |
| 16 | `libero-mlkem-synth`, red | refused before a build: Apps come from the default branch, and `mlkem-synth` isn't there yet | suite 636 | 7a13ffa | — | refused as expected | — |
| 16 | `libero-mlkem-synth` | App registered (Subaya PRs #67 and #69). **Timing failed at 5.0 ns**: worst slack −2.013 ns, Fmax about 143 MHz, through the role-masked memory fabric (PolyFile read OR and micro-op address routing into the element unit, codec and NTT). 4LUT 24,362 / 25,000, Math 46 / 50, LSRAM 4 / 8, **uSRAM 65 / 64**, DFF 7,948. Raised to the coxswain | build 902 | 28e9c43 | Libero 2026.1 | fail (timing) | `c1d8bcc0f176680fe513f0e863d1e1918361655e58404cf085b76c8c08f50ae8` |
| 14 | `lint-sv` | every 5.B RTL file, with the final `SsMlkemPolyFile` | lint 25224 | 03638fb | svlint 0.9.3 | pass | `0c678a412be3e5f8d7a9bbe3b32c0d1bf61beee0677fe7e939546b13fd653342` |
| 18 | `poly-ntt-lat3`, red | the benches take `XLAT`; the units have no `RD_LAT` parameter yet (`ParameterDoesNotExist`) | sim 25354 | 0be024c | RyuSim 2.4.1-44e4a2d | fail as expected | `777a780043b3f48e8369a1c8307ca01a6b697abeb005fb6eba32d129a9b8390b` |
| 18 | `poly-basemul-lat3`, red | the benches take `XLAT`; the units have no `RD_LAT` parameter yet (`ParameterDoesNotExist`) | sim 25368 | 0be024c | RyuSim 2.4.1-44e4a2d | fail as expected | `bec89f41c21d3763bb60bbae141f4f5c0d75754fdb8077a4827c2bb54dea7228` |
| 18 | `poly-elem-add-lat3`, red | the benches take `XLAT`; the units have no `RD_LAT` parameter yet (`ParameterDoesNotExist`) | sim 25369 | 0be024c | RyuSim 2.4.1-44e4a2d | fail as expected | `5d459760fabc3c3eece13e6d66a18691e8cfb75318941c6e289655b4b1fa9268` |
| 18 | `poly-ntt-lat3` | NTT, cases 0–628, with one extra read register (unit `RD_LAT` 3, 519 cycles) | sim 25383 | 4bbe9cb | RyuSim 2.4.1-44e4a2d | pass | `9cda983e9c0bb49a8387c80e552057a3cd241663ac6ef63150592c715774b155` |
| 18 | `poly-intt-lat3` | INTT, cases 0–628, at `RD_LAT` 3 | sim 25387 | 4bbe9cb | RyuSim 2.4.1-44e4a2d | pass | `5adccf054b3ca56f397c56a87123162569b607d4f4a54e35087c8d01f5e737e3` |
| 18 | `poly-ntt-roundtrip-lat3` | NTT then INTT round trip at `RD_LAT` 3 | sim 25393 | 4bbe9cb | RyuSim 2.4.1-44e4a2d | pass | `3c47d71ecc328f32380d161d5508692b7a11af2b0f4c35f6bcc2d5742733af7c` |
| 18 | `poly-basemul-lat3` | basemul at `RD_LAT` 3 (144 cycles) | sim 25398 | 4bbe9cb | RyuSim 2.4.1-44e4a2d | pass | `8e0cb27591e9cd60a54ddae7e7b83c5713345c268b88a29a5ccd224995760b85` |
| 18 | `poly-basemul-acc-lat3` | basemul-accumulate at `RD_LAT` 3 | sim 25400 | 4bbe9cb | RyuSim 2.4.1-44e4a2d | pass | `ba56fb86f6ce07f6e46d6e9dccd660c6594e7d25a158a7ce5314fc9a318fee82` |
| 18 | `poly-elem-add-lat3` | elem add at `RD_LAT` 3 (136 cycles) | sim 25402 | 4bbe9cb | RyuSim 2.4.1-44e4a2d | pass | `17b51bc50c3faf26ce08e35bac26dbc1db632488d4ecda2609ff0698ba004648` |
| 18 | `poly-elem-sub-lat3` | elem sub at `RD_LAT` 3 | sim 25404 | 4bbe9cb | RyuSim 2.4.1-44e4a2d | pass | `66fd89e1b1bdb2cef677d61d8dcd775570d4ceaca9698ea9956fbdb039a7fbac` |
| 18 | `poly-compress-lat3` | Compress_d at `RD_LAT` 3 | sim 25406 | 4bbe9cb | RyuSim 2.4.1-44e4a2d | pass | `4d37dfe8626c9ae71bb40b8c203bb9ee7a0831633ac3273ca3d7da218fcc6d86` |
| 18 | `poly-decompress-lat3` | Decompress_d at `RD_LAT` 3 | sim 25407 | 4bbe9cb | RyuSim 2.4.1-44e4a2d | pass | `10e98196466b8f22908335a0634f702cf1577eae6928e18e4ea3b297e62f7096` |
| 18 | ss 3's poly jobs at the default `RD_LAT` 2 (31 jobs) | nothing in ss 3 moved: see the list below | sim 25409–25620 | 4bbe9cb | RyuSim 2.4.1-44e4a2d | all pass | below |
| 18 | `lint-sv` | the parameterised units and ROMs | lint 25370 | 4bbe9cb | svlint 0.9.3 | pass | `69f13587b1170fbc5ced7202d5dc62839d38bfd6e713c9187bf74911e94ddaec` |
| 19 | `mlkem-codec-encode`, red | the codec takes each poly word a cycle early: golden mismatch, latency 132 vs 133 | sim 25626 | e130d37 | RyuSim 2.4.1-44e4a2d | fail as expected | `722565038b82b04ca761a4a791d1ac2c851c1c0efcf1b7de85b206497aa9bc1b` |
| 19 | `lint-sv` | lint-clean | lint 25654 | 529938f | svlint 0.9.3 | pass | `698da5930bd4a55a52aaff87de1f9d4a15a3d4ae816c6fe7671c4720b4843fd2` |
| 19 | `mlkem-prog` | the re-pinned cycle model (below); every NIST case and chain | host 25655 | 529938f | host | pass | `c03cc8da73e7131fb23360da8eaf980b2f6ab0e1a5212d5e9eb4b18f42160d6f` |
| 19 | `neg-mlkem-prog` | still fails on `PROG_CHECK FAILED encaps c equals NIST` | host 25668 | 529938f | host | fail as expected | `e0e28d91e6d0ea6b41609b8e35b5a2b346540986c471fc90a0423cfc8034ecd6` |
| 19 | `mlkem-codec-encode` | ByteEncode_d with the poly read through one register, ENCODE 133 cycles | sim 25670 | 529938f | RyuSim 2.4.1-44e4a2d | pass | `436b7de9e15722e9e0b91cea56a433c3a8faeee78788a49c027d3b3a7cf4807a` |
| 19 | `mlkem-codec-decode` | ByteDecode_d, unchanged at 133 | sim 25671 | 529938f | RyuSim 2.4.1-44e4a2d | pass | `cc985339b2dac929be134008331f254750627d8aa1e441466d2becf7e86cd2fc` |
| 19 | `mlkem-codec-mod12` | the §7.2 modulus flag, unchanged | sim 25672 | 529938f | RyuSim 2.4.1-44e4a2d | pass | `66907fbe2b0cd87b37a8f816e74153656cd8764be9725fd7b76a4ce186a1a218` |
| 19 | `mlkem-cmp` | unchanged | sim 25673 | 529938f | RyuSim 2.4.1-44e4a2d | pass | `85d790be603e74becd895d2f699b56e76be3c7888188b44f600a077394d9c03a` |
| 19 | `mlkem-ct-greps` | greps 1–3 empty; grep 4 D1 (`SsMlkemFrame.sv:100`) and D2 (`SsMlkemHashIo.sv:116`) only | host 25674 | 529938f | host | pass | `92f4c37fc92ca96e2227a45f7009e76fd2ebe13aedc489e88a68175d5d62e4c0` |
| 20 | `libero-mlkem-synth` | the PolyFile read register in place. **Timing failed at 5.0 ns: worst slack −0.713 ns** (build 902: −2.013), Fmax about 175 MHz. All 20 worst sign-off paths are now inside the codec: `u_cod/u_ctrl/d_q` (19) or `acc_q` (1) → DECODE's `cnt_after` subtraction → `o_cnt` → the 192-bit shift by `cnt` → `nxt_sec` → `acc_sec_q`. The role-fabric classes of build 902 are gone. 4LUT 24,214 / 25,000, DFF 8,046, Math 46 / 50, LSRAM 4 / 8, **uSRAM 65 / 64** (unchanged, as predicted), IO 11. This path is not one of plan 1746's two contingencies, so the stop rule applies; raised to the coxswain | build 926 | cb0e978 | Libero 2026.1 | fail (timing) | `91f6d893e683817e59b22b97592c4f8a276bd219afc88b7bcdec41a0446f0f0f` |
| 20 | `lint-sv` | lint-clean (contingency C) | lint 25787 | 61bb737 | svlint 0.9.3 | pass | `86b9b3ec0b2960afab75ff32736b9a38d1265fc48ece4b1ebf525efe00e88474` |
| 20 | `mlkem-codec-encode` | ByteEncode_d with the registered insert position (contingency C) | sim 25802 | 61bb737 | RyuSim 2.4.2-9b1369c | pass | `a4024ed29166010ab7a0d9010b397f5973ea30dfa651f5e1153d980370bad9cb` |
| 20 | `mlkem-codec-decode` | ByteDecode_d with it (contingency C) | sim 25804 | 61bb737 | RyuSim 2.4.2-9b1369c | pass | `ab34e6aa88085863008254ab00591ebe74116ea8792906e3bcefc67e03d9ac0e` |
| 20 | `mlkem-codec-mod12` | the §7.2 flag with it (contingency C) | sim 25805 | 61bb737 | RyuSim 2.4.2-9b1369c | pass | `43a41be784612a2f14112209c3bc9c30b45030e1a4442bbb599f929acbf8efbb` |
| 20 | `mlkem-ct-greps` | greps 1–3 empty; grep 4 D1 and D2 only (contingency C) | host 25807 | 61bb737 | host | pass | `fe015748ec3609d08e164ebc58e04fd548f5a2c0386d78f70c52bdad50f8c06b` |
| 20 | `mlkem-prog` | cycle figures unchanged (DECAPS 16525..16621) (contingency C) | host 25809 | 61bb737 | host | pass | `bc46ad92bcfdd19c828425900998b9b4f7830058f81defcf077c45ac0c5877b3` |
| 20 | `libero-mlkem-synth` | contingency C (the codec's insert position `cnt_q` registered, zero cycles). **Timing failed at 5.0 ns: worst slack −0.767 ns.** The subtraction is gone from the path. The worst codec paths now run `d_q` → `dmask = (1 << d) - 1` (a carry chain) → `pbits_sec` → the shift → `acc_sec_q` / `wword_sec_q`. A second class appears at −0.61 ns: `u_ntt/u_ctrl/layer_q` → the NTT's read address → slot 8's RAM. 4LUT 24,516 / 25,000, DFF 8,051, Math 46 / 50, LSRAM 4 / 8, **uSRAM 65 / 64**, IO 11. The stop rule applies; raised to the coxswain | build 928 | 61bb737 | Libero 2026.1 | fail (timing) | `32ee47f556a7ba17bdaa72ce119493fe44731da67526e6047bd3718f83d3d219` |
| 20 | `lint-sv` | lint-clean (contingency D) | lint 25863 | fb7db2e | svlint 0.9.3 | pass | `c08c127baeb98ce692707a974abd551a256976e9723e6fa8f172d8986b8622a8` |
| 20 | `mlkem-codec-encode` | ByteEncode_d with the d-decode latched, checks=963 (contingency D) | sim 25876 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `61a17734a28b44e6a8540782aedd4b75d3358cd7340c11db1c3eec07f2f25c5a` |
| 20 | `mlkem-codec-decode` | ByteDecode_d, checks=963 (contingency D) | sim 25877 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `2ca753b60a80a16b739c27ff8a622eb815df8e37e3e5e3677fd7b2de8bd71d42` |
| 20 | `mlkem-codec-mod12` | the §7.2 flag, checks=3127 (contingency D) | sim 25878 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `16d5953fbf5d51425da29de073ab47eb306d7099ecf38481007ff79294437950` |
| 20 | `poly-ntt-0` | NTT read addresses a cycle ahead: unchanged result and latency (contingency D) | sim 25879 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `e9e57e998e2331b4324ef219628c6d0513159919a1959a99a5170cb18ac7f6b8` |
| 20 | `poly-ntt-1` | NTT read addresses a cycle ahead: unchanged result and latency (contingency D) | sim 25880 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `3330270d8f5446204b8f990bfe99692e3922a6358d5c70ccca8a42d1f85f0534` |
| 20 | `poly-intt-0` | NTT read addresses a cycle ahead: unchanged result and latency (contingency D) | sim 25881 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `4f3cea8c0b049089ce3ed0b9e9002c713ced4868954e524324960c0bc57050e1` |
| 20 | `poly-intt-1` | NTT read addresses a cycle ahead: unchanged result and latency (contingency D) | sim 25882 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `6313bed033435fbd564e58d71bc5fc593db06d1b5e0d67ad5a7d16b90df2145c` |
| 20 | `poly-ntt-roundtrip` | NTT read addresses a cycle ahead: unchanged result and latency (contingency D) | sim 25883 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `c11580fca83d17ba19c44382ad1739ad09535aadb0ae3fc0521695d0bb12baa6` |
| 20 | `poly-trace-ntt` | NTT read addresses a cycle ahead: unchanged result and latency (contingency D) | sim 25884 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `4127ddee85afdc95518c90cecd0bc679473f04138fe73d29c8a23aead5cd4440` |
| 20 | `poly-trace-intt` | NTT read addresses a cycle ahead: unchanged result and latency (contingency D) | sim 25885 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `9612814c8238912a8280528b3515c0cebc7138338e00c74a1331ea393a120f42` |
| 20 | `poly-rom` | NTT read addresses a cycle ahead: unchanged result and latency (contingency D) | sim 25886 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `e95bac190d68a93a14875566393332b0bea082130d4aca60e2a8251114abf040` |
| 20 | `poly-uvm-ntt-nist-s0` | NTT read addresses a cycle ahead: unchanged result and latency (contingency D) | sim 25887 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `c786c159c89a11e626ada65df8b94d3e17469e096fe01418f84c46e9e89b3f85` |
| 20 | `poly-uvm-ntt-nist-s1` | NTT read addresses a cycle ahead: unchanged result and latency (contingency D) | sim 25888 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `370ffbe58ba5ced06d1589b2c5369000142074e8a294403fd865d1e1f71c6b28` |
| 20 | `poly-uvm-intt-nist-s0` | NTT read addresses a cycle ahead: unchanged result and latency (contingency D) | sim 25889 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `8ea798b887981747aadd608552308e1925e276bafabd56fc57a38bbdfedf9b15` |
| 20 | `poly-uvm-intt-nist-s1` | NTT read addresses a cycle ahead: unchanged result and latency (contingency D) | sim 25890 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `5961ac15ddf9b9601eec19f17494aeb00534d7a5050f31769a2954a6c0f6191e` |
| 20 | `poly-ntt-lat3` | NTT read addresses a cycle ahead: unchanged result and latency (contingency D) | sim 25891 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `bc2afbf0d95f710f85b62c9c452499b800f51f9e1aef020ce9f72e062eecb143` |
| 20 | `poly-intt-lat3` | NTT read addresses a cycle ahead: unchanged result and latency (contingency D) | sim 25892 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `f415085f4504570efd4bdbd51ea9449a12f3aa946d1bdfbe416ec7adc86386d5` |
| 20 | `poly-ntt-roundtrip-lat3` | NTT read addresses a cycle ahead: unchanged result and latency (contingency D) | sim 25893 | fb7db2e | RyuSim 2.4.2-9b1369c | pass | `43fe5202bebf2cfe305156e3c8aab18e85eb35dc70530c0b77c60691d9ac37a5` |
| 20 | `mlkem-ct-greps` | greps 1–3 empty; grep 4 D1 and D2 only (contingency D) | host 25894 | fb7db2e | host | pass | `01595a443eeed105e46688d461b0e316eb91a3b29ea4660767d5566849e22d6b` |
| 20 | `mlkem-prog` | cycle figures unchanged (DECAPS 16525..16621) (contingency D) | host 25895 | fb7db2e | host | pass | `a63ac08fe4ec1a2321bce94b56dd40e015154c1f3d714ad25e8255e1971ab2d4` |
| 20 | `libero-mlkem-synth` | contingency D (the codec's d-decode latched at start; the NTT's read addresses computed a cycle ahead; zero cycles). **Timing failed at 5.0 ns: worst slack −0.709 ns.** The codec and NTT classes are gone. All 20 worst sign-off paths are one new class: `u_seq/o_uop.kind` → the engine's unit decode (`is_ntt`, `is_bm`) → the role read-address mux (`pd_ra`) → the PolyFile's slot address OR → the bank's half select (`ra_p`) → a uSRAM's read address and its registered output. 4LUT 23,630 / 25,000, DFF 8,129, Math 46 / 50, LSRAM 4 / 8, **uSRAM 65 / 64**, IO 11. D was the last zero-cycle step, so the stop rule applies; raised to the coxswain | build 929 | fb7db2e | Libero 2026.1 | fail (timing) | `cfb783ab2f9577a5c800a4846973edfef7a9ccf82e415541769fb536215c6e42` |
| 20 | `mlkem-codec-encode`, red | ENCODE takes data a cycle early: golden mismatch, latency 133 vs 134 (E) | sim 25929 | 177a470 | RyuSim 2.4.2-9b1369c | fail as expected | `579d370c4e094c9f5953a7f1a79623806563a869d5578eea0185bcfe10e114f0` |
| 20 | `poly-ntt-lat4`, red | the zeta ROM has no 4-cycle branch yet: NTT results wrong (E) | sim 25955 | 177a470 | RyuSim 2.4.2-9b1369c | fail as expected | `066766fc33511411ad7494b3911eced42e5ab3e1a78baaffdd401db2b2b6e113` |
| 20 | `lint-sv` | two comment lines over 120 columns (`SsMlkemCodecCtrl.sv:7`, `ssMlkemPkg.sv:162`); wrapped in 0532464 (E) | lint 25956 | 3afbba2 | svlint 0.9.3 | fail | `8a459fe2404c591a5b689e15e29ad978843d49e174991e2b7571bc036a0eb4b7` |
| 20 | `lint-sv` | lint-clean (E) | lint 25996 | 0532464 | svlint 0.9.3 | pass | `90389819cf1d0ad0af7a7601e03eb8cda6d120a1bafb911faec9f565e8911c9a` |
| 20 | `mlkem-codec-encode` | ByteEncode_d through two registers, ENCODE 134, checks=963 (E) | sim 26009 | 0532464 | RyuSim 2.4.2-9b1369c | pass | `8de9e624c62836491ed982609725c5a4d70f7b0657e8467e35bd008d9992b1bd` |
| 20 | `mlkem-codec-decode` | ByteDecode_d, checks=963 (E) | sim 26010 | 0532464 | RyuSim 2.4.2-9b1369c | pass | `1a94888c8166100b9a557c35bd082df7daf6b6a24d02aa5b6d6d6e404e945acb` |
| 20 | `mlkem-codec-mod12` | the §7.2 flag, checks=3127 (E) | sim 26011 | 0532464 | RyuSim 2.4.2-9b1369c | pass | `278895e5886de1ef5a443b57d8d671e7c4fd2d8af40d1f88511d28389898938b` |
| 20 | `poly-ntt-lat4` | ntt at unit `RD_LAT` 4 (E) | sim 26012 | 0532464 | RyuSim 2.4.2-9b1369c | pass | `99f0bc7f26ba00e1912cc3818ba18c6271c59e9c5d4e261d654f1bbf652b0b0e` |
| 20 | `poly-intt-lat4` | intt at unit `RD_LAT` 4 (E) | sim 26013 | 0532464 | RyuSim 2.4.2-9b1369c | pass | `a4ac4f51ce874290b7fa4240aa16bc69145d5240595ec57f1e981321887d090e` |
| 20 | `poly-ntt-roundtrip-lat4` | ntt-roundtrip at unit `RD_LAT` 4 (E) | sim 26014 | 0532464 | RyuSim 2.4.2-9b1369c | pass | `969281d47bb6efb28b0386cd4dddfb80d971384cb8d52a7ff483b9c9e416b8d7` |
| 20 | `poly-basemul-lat4`, attempt 1 | the submit timed out on bc2's side (`context deadline exceeded`), and no run was created (Subaya confirmed it never reached them). Retried once below (E) | — | 0532464 | — | not run | — |
| 20 | `poly-basemul-acc-lat4` | basemul-acc at unit `RD_LAT` 4 (E) | sim 26015 | 0532464 | RyuSim 2.4.2-9b1369c | pass | `e42309384548f964f269365952d3f83111210ed305fda97199fd499987d7c6e7` |
| 20 | `poly-elem-add-lat4` | elem-add at unit `RD_LAT` 4 (E) | sim 26016 | 0532464 | RyuSim 2.4.2-9b1369c | pass | `196ef6c7ccad9f2d6f39a80a6df96a8923939508f9ee84c4acac83a6e2ee2a80` |
| 20 | `poly-elem-sub-lat4` | elem-sub at unit `RD_LAT` 4 (E) | sim 26017 | 0532464 | RyuSim 2.4.2-9b1369c | pass | `68d56043ab65526d685025fe3936183206fcdb9aeea38095ce0f9c1883b51329` |
| 20 | `poly-compress-lat4` | compress at unit `RD_LAT` 4 (E) | sim 26018 | 0532464 | RyuSim 2.4.2-9b1369c | pass | `0d7aea553e00dcc3bcd498311607071534d46710eda05ae3249f15f344211167` |
| 20 | `poly-decompress-lat4` | decompress at unit `RD_LAT` 4 (E) | sim 26019 | 0532464 | RyuSim 2.4.2-9b1369c | pass | `2e5efbec2fcb8eb9a0bea2ee92b3d57390f21dc4bf421c310c32f5bee6a2b19c` |
| 20 | `mlkem-cmp` | unchanged (E) | sim 26081 | 0532464 | RyuSim 2.4.2-9b1369c | pass | `f1c912b1fcafab81b24fadc2ecf44a608fe8b993c720c8f3387db79e6ca6b9cb` |
| 20 | `mlkem-ct-greps` | greps 1–3 empty; grep 4 D1 and D2 only (E) | host 26084 | 0532464 | host | pass | `278ae84bf8620eb514599ecf5c4556faf21463646fa6788ace3a6e55d20e68f0` |
| 20 | `neg-mlkem-prog` | still fails on `PROG_CHECK FAILED encaps c equals NIST` (E) | host 26085 | 0532464 | host | fail as expected | `5180b862a78025c606f79125704be19d65122c7369293dffef3a7d02382b3620` |
| 20 | `mlkem-prog` | re-pinned at `ENG_RD_LAT` 4, exactly as predicted (below) (E) | host 26086 | 0532464 | host | pass | `46618850d55ac981226b73bb7ce05ff8a5a63c5fc72bc2180a6a66af6f6699bd` |
| 20 | `poly-basemul-lat4` | basemul at unit `RD_LAT` 4, retry (attempt 2) after the submit timeout (E) | sim 26087 | 0532464 | RyuSim 2.4.2-9b1369c | pass | `4108631bfbc74166fc6d7b1bb50ab15e18a8e7dcff04f7560f079f53dbfa0726` |
| 20 | ss 3's poly jobs at the default `RD_LAT` 2 and the NTT/INTT UVM shards (21 jobs) | nothing in ss 3 moved (E); list below | sim 26020–26075 | 0532464 | RyuSim 2.4.2-9b1369c | all pass | below |
| 20 | `libero-mlkem-synth` | contingency E (each slot's read addresses registered; `ENG_RD_LAT` 4), **the final timing attempt**. **Timing failed at 5.0 ns: worst slack −0.548 ns, Fmax 180.2 MHz.** Build 929's address class is gone. The 20 worst sign-off paths are two classes: (1) 15 paths from an IBUF/OBUF LSRAM read (`u_words`, the DECODE input) → the word role mux → the codec's 64-bit insert at `cnt_q` → `acc_sec_q`, from −0.548 ns; (2) 5 paths from `u_hio/f_cnt_q` (the Keccak client's FIFO count) → the Keccak core's permutation state. 4LUT 23,872 / 25,000, DFF 8,224, Math 46 / 50, LSRAM 4 / 8, **uSRAM 67 / 64**, IO 11. uSRAM rose by 2 because Synplify built the zeta and gamma ROMs' new 3-deep delay chains (`l_lat4`) as uSRAM shift registers, one block each | build 933 | 0532464 | Libero 2026.1 | fail (timing) | `d14341e4c3f2c8bb264abe4b5366678ee5cd781ec5e8487bacbfb76c62ba466b` |
| 17 | `lint-sv` | after merging main (ss 6.A, 6.B) | lint 26143 | c9bbb1a | svlint 0.9.3 | pass, 0 violations in 60 files | `fb61b45f0c37d4be4e43c9609acb967e073cbce156152532e59875da97a0e3e9` |
| 17 | `reuse-lint` | after the merge | host 26151 | c9bbb1a | host | pass | `48d20500e1a4d36b2c06f2ab31f1865188a81e326ad280f668d67c1c280b2301` |
| 17 | `mlkem-prog` | after the merge: the generator writes `sw/include/ssmlkem_job.h`; the same cycle model as 26086 | host 26152 | c9bbb1a | host | pass, `cases=4926 checks=35162 errors=0` | `97c4545ed333c8aaf85a75e1eea9368e04e29e48d2878c6d981e73443ea8426e` |
| 17 | `neg-mlkem-prog` | after the merge | host 26154 | c9bbb1a | host | fails as it must (`PROG_CHECK FAILED encaps c equals NIST`) | `aa301a69346f217ed97069a1215f453fc63d6fe3c6b159bde8cb926935f29c12` |
| 17 | `bench-build` | after the merge: `sw/bench` against the regenerated `sw/include/ssmlkem_job.h` | host 26155 | c9bbb1a | host | pass | `dfee4a4c2f5be19cb84b38b69806dbd010f6fd703437e23495b09430405219d8` |
| 17 | `sw-build` | after the merge: `sw/lib` against the same header | host 26156 | c9bbb1a | host | pass | `adfe8ecf47eb6a973048ed1d88259d143ee54fc87caa4c13cc79d7a62ff84f84` |
| 17 | `mlkem-ct-greps` | after the merge | host 26159 | c9bbb1a | host | pass (D1, D2 only) | `4ca2b3f1decf73ae6f4376fa854211299df9775319c1cf5fe8f1e87be2154541` |
| R | `lint-sv` | lint after the review fixes | lint 26270 | 369ec5d | svlint 0.9.3 | pass | `92e7ac6aadb4825a059db8b9a257b6adaeba61f4aa73a79160ee8cbc855b488e` |
| R | `reuse-lint` |  | host 26284 | 369ec5d | host | pass | `11a08deca8b6e11f1daed10896abda016b7b7bdd404b45286a542e74f1608b6e` |
| R | `mlkem-prog` | the cycle model unchanged (comments only in the units) | host 26285 | 369ec5d | host | pass | `787cd303c962127be636ac96cc5d16cd1ab8d6807a450aeda19e404153b12e5b` |
| R | `neg-mlkem-prog` |  | host 26287 | 369ec5d | host | fails as it must | `76a3bbfe5524e1692854bea5a7fccebb7602961e970e7067132ddbefcf62741c` |
| R | `mlkem-ct-greps` | D1, D2 only | host 26288 | 369ec5d | host | pass | `e4dce1e858c37961d25b8ff26d21790440e15a3f55ddd08cbd73bbe710f0677b` |
| R | `neg-mlkem-rom-badlat` | the ROMs' RD_LAT guard: RD_LAT 5 stops elaboration with both ROMs' `$error` (finding 6) | sim 26289 | 369ec5d | RyuSim 2.4.2-9b1369c | fails as it must | `13a3ae4810b42017a1059ba35c89da554524fd1c474b2a49630688e0d9969e87` |
| R | `poly-rom` | the ROMs at the default RD_LAT | sim 26290 | 369ec5d | RyuSim 2.4.2-9b1369c | pass | `e8eb5a7939ea502deff60a896dfc40305d8c0f158928c9f181401c0fe2d9fffe` |
| R | `poly-ntt-0` |  | sim 26291 | 369ec5d | RyuSim 2.4.2-9b1369c | pass | `33a43cc49576a4bb2f6d6c019fcb3aad0d41687c3308b91dbef101a294163cc2` |
| R | `poly-basemul` |  | sim 26308 | 369ec5d | RyuSim 2.4.2-9b1369c | pass | `a5248efa50e225d39e5394b3aa463815822590195db91f9553f3927a5bc18fbb` |
| R | `poly-ntt-lat3` |  | sim 26310 | 369ec5d | RyuSim 2.4.2-9b1369c | pass | `063f30f3f3bbe629da1ea9d00e71d6c42b66ad8dd2590c7b99b8d28a1a32b1e7` |
| R | `poly-basemul-lat3` |  | sim 26329 | 369ec5d | RyuSim 2.4.2-9b1369c | pass | `ed3d03aa9d9ae58973f8c55de977e49ecb542af0852c59921593b90c606dcf6e` |
| R | `poly-ntt-lat4` | the engine's RD_LAT | sim 26331 | 369ec5d | RyuSim 2.4.2-9b1369c | pass | `714e5765cee1b187090f78b273436e8b90cb6e737c6f61720338deac96e0bcd8` |
| R | `poly-intt-lat4` |  | sim 26346 | 369ec5d | RyuSim 2.4.2-9b1369c | pass | `9369fd3ff868dd62e1837c9d92d4186996d1e433cd6f5c3cbb7d71edb9809367` |
| R | `poly-basemul-lat4` |  | sim 26347 | 369ec5d | RyuSim 2.4.2-9b1369c | pass | `843dade041068905e98fe8dbd615290cd1e7ffce6c0c7c091c15cb71f135fa8f` |
| R | `mlkem-smoke` | RyuSim 2.4.2 still can't build the UVM bench: RyuSimAlt#920 (`good_packet`'s `ref` queue element) and #921 (`TimeSlotScheduler`) | sim 26348 | 369ec5d | RyuSim 2.4.2-9b1369c | fail (RyuSim emitter bugs) | `2e372448b029245c3449ecd276cfbfd2e0d572aa16e28c50a252b500492bee65` |
| 11 | `mlkem-smoke` | the first build and run of the UVM bench. Encaps c2 wrong from byte 960, honest decaps K wrong: **our RTL** (see "The role fault") | sim 28866 | 04d82bb | RyuSim 2.4.3-88c1df4 | **fail** | `dc8113b3c083cfd7720fd4e7aa1fc81572bf399315311f5e43857a93fd7663df` |
| 11 | `mlkem-top` | red: the new role checker and whole-engine bench on the same RTL. Role F's leftover writes named (rule 3), and the same wrong c2 and K | sim 29060 | fba2c02 | RyuSim 2.4.3-88c1df4 | fail as expected, `checks=34 errors=16` | `7a508bdff4cfee5dcb7fb10ab2e93265a83b2a6889488a40b350c24dc9286554` |
| 11 | `lint-sv` | the first fix | lint 29075 | 7ab90ec | svlint 0.9.3 | pass | `08ea72197da37ec1aff85ed256a4fc98aec3bd8fb5f60120934e5097378700aa` |
| 11 | `mlkem-ct-greps` | the first fix | host 29076 | 7ab90ec | host | pass | `84b52b489ab9894c76eb85c0c231c801d1bf306c975c7170bc50cabd038000e0` |
| 11 | `mlkem-smoke` | the first fix: every data check passes; the role checker reports role D driven during ENCODE | sim 29096 | 7ab90ec | RyuSim 2.4.3-88c1df4 | **fail**, `checks=88 errors=4` | `900df3090fa72bb71514e55d93984a2287b839ed8ecffeabef56619529d0c28a` |
| 11 | `mlkem-top` | red: the checker limits its reports per check and kind. ENCODE (4 reports) and HASH (4) both drive idle role D; every output byte is right | sim 29445 | 46d9844 | RyuSim 2.4.3-88c1df4 | fail as expected, `checks=34 errors=8` | `f5f5d6deb64c70a9cdc1bd2c30bfc95bfe396f35bf8bff9695ce4e60439ac6fe` |
| 11 | `lint-sv` | the second fix, the RTL this PR keeps | lint 29449 | 40ba6df | svlint 0.9.3 | pass | `5c7a919638e7eb451dbc9f816c5e4562b702dad509330fd2cfda89934c243819` |
| 11 | `mlkem-ct-greps` | D1 and D2 only | host 29455 | 40ba6df | host | pass | `d7bd52a967d03e939632df7d6dcc0e254747720102395b19dff5bc54434cd67d` |
| 11 | `mlkem-top` | keygen, encaps, decaps and tampered decaps, two rounds, against the golden model, with the role checker | sim 29456 | 40ba6df | RyuSim 2.4.3-88c1df4 | pass, `checks=34 errors=0` | `ae6a03919173cbac1cef5821c8e191bd3555ae9ac36ffaad722e0451c74a2e1f` |
| 11 | `mlkem-smoke` | the UVM smoke, with the role and wipe checkers and the cycle model | sim 29448 | 40ba6df | RyuSim 2.4.3-88c1df4 | pass, `checks=88 errors=0` | `94f15a0683504d5dd8bf4f828d41c06d40eafbe331313fcd3aa80d5fa5131708` |
| 11 | `mlkem-prog` | the program and its cycle model are unchanged | host 29464 | 40ba6df | host | pass | `5accfcd0a7deea38c138994de938d6161282e09372a7878ed3f2c6065b2a7c6d` |
| 11 | `neg-mlkem-prog` |  | host 29465 | 40ba6df | host | fails as it must | `0135aa384de23b7e894da5eff5e1c649f407a84f5d90f3aa314cc338e8f54d4c` |
| 12 | `mlkem-uvm-nist-s0` | traced: memory grew to about 9.6 GiB and the node evicted the run (RyuSim #916). No error in its log up to then | sim 29459 | 40ba6df | RyuSim 2.4.3-88c1df4 | **no verdict** (evicted) | — |
| 12 | `mlkem-uvm-nist-s1` | traced and on the same memory curve (7 to 9 GiB): we cancelled it | sim 29460 | 40ba6df | RyuSim 2.4.3-88c1df4 | **no verdict** (cancelled) | `6172aa23759797d57d8a5759297f0deb9f02402754f3affd5a53c5646db1116e` |
| 12 | `mlkem-uvm-nist-s2` | traced and on the same memory curve (7 to 9 GiB): we cancelled it | sim 29461 | 40ba6df | RyuSim 2.4.3-88c1df4 | **no verdict** (cancelled) | `0699cd8c6dba2353c0a7a0198ae914273b27cf6611c79ec94b85dcef29b68b66` |
| 12 | `mlkem-uvm-nist-s3` | traced and on the same memory curve (7 to 9 GiB): we cancelled it | sim 29463 | 40ba6df | RyuSim 2.4.3-88c1df4 | **no verdict** (cancelled) | `d9cc6b52e51b1b7a9011bd594b9c3a8a2e387e0531e13220a2fcf002f8873c96` |
| 12 | `mlkem-uvm-nist-s0` | 42 of the 167 NIST cases, untraced | sim 29488 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=485 errors=0` | `ffdaa7a5e565d2f584a3f63df4526cf83e7c4865cdef876bb6256be98f331650` |
| 12 | `mlkem-uvm-nist-s1` | 42 of the 167 NIST cases, untraced | sim 29489 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=485 errors=0` | `b63581fd055813d69e27a1a5d450ee64eff171c470eaa5faf3c845e6f303e2a5` |
| 12 | `mlkem-uvm-nist-s2` | 42 of the 167 NIST cases, untraced | sim 29494 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=485 errors=0` | `008c31f1a7bb431492191cabb40981b2a5e889d9bce77725c14e01b84cf421e1` |
| 12 | `mlkem-uvm-nist-s3` | 41 of the 167 NIST cases, untraced | sim 29495 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=472 errors=0` | `280347a58a173eafad80a3e64c109df0da0904300c462611db9948c4836e156a` |
| 12 | `mlkem-uvm-rand` | two random keygen → encaps → decaps → tampered-decaps chains | sim 29503 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=82 errors=0` | `8077fbb4b820afa971f985d1e7a61045e36fdfd3e4b1566e8d10bead8f9490f7` |
| 12 | `mlkem-uvm-errors` | framing errors, soft reset, 90% back-pressure | sim 29505 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=132 errors=0` | `7a46bb463cf28bacc93cb0b0a94b48eb4ce0ac2f36998bfdd4dabf405d9788d4` |
| 13 | `mlkem-uvm-ni` | two engines in lockstep, encaps and decaps with the same public inputs and different secrets: no handshake differed on any cycle | sim 29497 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=57 errors=0` | `f9fe363ff5c5ef96fa340044964ad46be2e1ab7b30c46fbb3e83038886d7012f` |
| 14 | `neg-mlkem-uvm-leak` | a secret-dependent stall: "decaps jobs took 2 different latencies: 14557 … 14558" | sim 29510 | cad2d12 | RyuSim 2.4.3-88c1df4 | fails as it must, `checks=156 errors=11` | `eece301ab5d7ddb9dcda7cf6abb009d7daa3e7d7e74b745e5205f4d629e8d789` |
| 14 | `neg-mlkem-uvm-flip` | a corrupted output bit: `KAT_MISMATCH`, first differing byte 0 | sim 29512 | cad2d12 | RyuSim 2.4.3-88c1df4 | fails as it must, `checks=45 errors=13` | `1ee1f786b33a24bb062a6eca114d0a5468adcc57c45672e761ebf94af6cef977` |
| 14 | `neg-mlkem-uvm-nowipe` | every wipe hidden from the checker: "WIPE: a job began with 0 of 1 owed wipes done" | sim 29498 | cad2d12 | RyuSim 2.4.3-88c1df4 | fails as it must, `checks=45 errors=5` | `61f3fdc0fcb17b3c6c86f0fe7ed0e104ebb220254a64d6b06c41b849f437ab4a` |
| 20 | `libero-mlkem-synth` | the RTL this PR keeps. **Timing failed at 5.0 ns: worst slack −0.709 ns, Fmax 175.2 MHz**, the current figure for ss 7. 4LUT 24,079 / 25,000, DFF 8,203, Math 46 / 50, LSRAM 4 / 8, uSRAM 67 / 64 | build 1018 | 40ba6df | Libero 2026.1 | fail (timing); recorded under the amended gate | `55a7e386f5effeef093e790a279aaa83545fa7c4f685eb8f3910778de5f918b5` |
| 12 | `mlkem-smoke` | the engine's `pr` smoke, untraced | sim 29521 | 7a1661f | RyuSim 2.4.3-88c1df4 | pass, `checks=88 errors=0` | `87efa02dd972195759bd003a2b7931f73090ddba65d766a274f4ea2cb1fd2b40` |
| 17 | `mlkem-codec-encode` | the unit bench again, on 2.4.3 | sim 29507 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=963 errors=0` | `371b44e58711bde1ff771a2be786a2c44b0622f9573607e666ac1e81eec96cf4` |
| 17 | `mlkem-codec-decode` | the unit bench again, on 2.4.3 | sim 29511 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=963 errors=0` | `27ee68f87badffff14008dd8463bdcddf0988213dd058a37e27ade6b1e6d9b01` |
| 17 | `mlkem-codec-mod12` | the unit bench again, on 2.4.3 | sim 29515 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=3127 errors=0` | `fcde5d9d1e0557afb0258511d5eac907325548fc6257402d941cffe6754a73e9` |
| 17 | `mlkem-cmp` | the unit bench again, on 2.4.3 | sim 29518 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=1786 errors=0` | `37ae619c865e76f60d9c536497f16b9392822dc9e9dfb2913c2de67bd1482027` |
| 17 | `poly-ntt-lat4` | the unit bench again, on 2.4.3 | sim 29539 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=3147 errors=0` | `dcf69586f32d6cbfd561a1b9667032da854e9abbb169fe5228f3b103cf413359` |
| 17 | `poly-intt-lat4` | the unit bench again, on 2.4.3 | sim 29546 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=3147 errors=0` | `b2afec817cdd0561582e2b04b9562e97dfc089329a42fd8e15d377a5db0c95e3` |
| 17 | `poly-ntt-roundtrip-lat4` | the unit bench again, on 2.4.3 | sim 29554 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=1402 errors=0` | `fd5b8fa226f3f09b3920bb12c1559785bd324165d4a36d673e0f5f691dc10d80` |
| 17 | `poly-basemul-lat4` | the unit bench again, on 2.4.3 | sim 29550 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=1218 errors=0` | `ca702ea8f61afb14ccc8322d87e1f4fa58b6237547d4b12b89339067e9e8f1a2` |
| 17 | `poly-basemul-acc-lat4` | the unit bench again, on 2.4.3 | sim 29544 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=1218 errors=0` | `bf66d16e678fb2b2309cc4fde8d32d69d83b7a09b89d69a7961c49ad1a2a3bc6` |
| 17 | `poly-elem-add-lat4` | the unit bench again, on 2.4.3 | sim 29543 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=422 errors=0` | `747886e0a144d7a34565733ad24cb3abd25ab31d3065cbb5dbcb038fb12bf11c` |
| 17 | `poly-elem-sub-lat4` | the unit bench again, on 2.4.3 | sim 29541 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=422 errors=0` | `f543d6defaed9dc805d9f4ee8f2e724f9dff09ca7e4823162bda1202717991c8` |
| 17 | `poly-compress-lat4` | the unit bench again, on 2.4.3 | sim 29508 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=170 errors=0` | `323c4308fdbe8f46211b16410356e7479ebf4b6481996613b520ffa4b8225d04` |
| 17 | `poly-decompress-lat4` | the unit bench again, on 2.4.3 | sim 29513 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=26 errors=0` | `cd570a9e6eaf4a5dec1348c64ca425eefa20911dbde1a59aace1c9255d026b60` |
| 17 | `poly-ntt-lat3` | the unit bench again, on 2.4.3 | sim 29516 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=3147 errors=0` | `38779beb29d04a2bb00627a901d74856ea15bfceb8f083d1ad921658ec039d1b` |
| 17 | `poly-intt-lat3` | the unit bench again, on 2.4.3 | sim 29540 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=3147 errors=0` | `877a4573b5affb900813575a4124fdc97492bcaad0f470a184fe7aa0707ed2e5` |
| 17 | `poly-ntt-roundtrip-lat3` | the unit bench again, on 2.4.3 | sim 29551 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=1402 errors=0` | `8f5a3ea995cdc61a251a563012094f87c958914e333af3f678bcff8cfa4211f2` |
| 17 | `poly-basemul-lat3` | the unit bench again, on 2.4.3 | sim 29565 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=1218 errors=0` | `fa181ccc40829878625c4978d7581e65798d1a54d0dcd1e6ffebd875016ccfae` |
| 17 | `poly-basemul-acc-lat3` | the unit bench again, on 2.4.3 | sim 29564 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=1218 errors=0` | `1fa0e24667046718bc746d2420f0501605ad85b192c02afa4edb8f8892c0bc61` |
| 17 | `poly-elem-add-lat3` | the unit bench again, on 2.4.3 | sim 29552 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=422 errors=0` | `ad54a02366d6ac069f2734f2569f25eda8c8be982f44c87b525be707612a21fd` |
| 17 | `poly-elem-sub-lat3` | the unit bench again, on 2.4.3 | sim 29547 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=422 errors=0` | `e2521cfd8c2531859fe14d5280207eaa336e8f282addc9a54e70c2e0c62935a3` |
| 17 | `poly-compress-lat3` | the unit bench again, on 2.4.3 | sim 29545 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=170 errors=0` | `8cd66902a5b9041b3e8fef8983948cda83579c8e279f43d2bd3acfdb0297fdd6` |
| 17 | `poly-decompress-lat3` | the unit bench again, on 2.4.3 | sim 29542 | cad2d12 | RyuSim 2.4.3-88c1df4 | pass, `checks=26 errors=0` | `bb01df923efe61cb4c43260a460d6e058c4a66f75af76b72aec19ffabfe4d8bc` |

**Contingency E: ss 3's jobs rerun at the defaults** (commit 0532464, RyuSim 2.4.2-9b1369c, all pass):

| Job | Run | Log sha256 |
|-----|-----|------------|
| `poly-rom` | 26020 | `de22eeb48689c46a9b1e6f153dab443a403d33012847bf9f6f908e08ed791b05` |
| `poly-bank2` | 26021 | `2ea34b7654e4cb39cf8c13b3cfae533725f824bd94427c040a3f8c45b885be18` |
| `poly-ntt-0` | 26022 | `25a05f42aadcb6b951e40fba8b9e8c9890734e1df81a75bdd536ca6a03068369` |
| `poly-ntt-1` | 26023 | `6411255c562be78bfc40b431812bc4553ec7ffd96eb9ec17051ab53dc975bec7` |
| `poly-intt-0` | 26024 | `e0021871cf0d5b2a1c0123c07e516dcb10a2d5df2f3d2bb157ff5f9f541d5ac5` |
| `poly-intt-1` | 26026 | `d65a98b1b533ad5b20112243cca0e82d96fbf69833cf8730c234374b2ae03f54` |
| `poly-ntt-roundtrip` | 26029 | `ecc8a86d33716a17e1badde2ccf1c9e14cf88d81f6d9f322d585ec76bf0be614` |
| `poly-basemul` | 26034 | `cbdc3bd1e1070ff091a3909354de032bb837aa338d25cb43fd690e1a53178fa0` |
| `poly-basemul-acc` | 26037 | `b83919f725c7b4e075ca1268ad10de83c0df192edebbed86f01b1029933be58f` |
| `poly-elem-add` | 26041 | `a412167d455a8f8c928f41ea70599621267529c40186e1d954b65f3660f666b8` |
| `poly-elem-sub` | 26043 | `ed06576a6c64dcb415080a4cd14f0f2a582b5932706b541a8955bedd5e990de9` |
| `poly-compress` | 26046 | `0f132d768ab7af6719188eb0193de03a040ee39fd54b051e63e123b657eb79d9` |
| `poly-decompress` | 26047 | `dc609a737afeee81949d0b295f748e4e64130a99e620db96fcf7413c62467ebf` |
| `poly-trace-ntt` | 26048 | `689e29ca8e2af59f48231566bfa5722b4f4ce2825e954cc0b8a3f3c793e07879` |
| `poly-trace-intt` | 26051 | `9f1a689852aef82967fd90ed632b25fc29e33972c5e50a1eac1312024fd459a9` |
| `poly-trace-basemul` | 26053 | `4d93c7c5b5b59a5c4dcc9690a11187f67f43c6cf75357db3cc87cb14c49c3d02` |
| `poly-trace-elem` | 26055 | `cae99a82264d127cf70007bc769539d94b9212e528ebc9c2b2a9dd2f403d8125` |
| `poly-uvm-ntt-nist-s0` | 26056 | `87e6dc74f9d1bc14d99bc9b421adc142e0619a7f691a0e282842fa874f2678a3` |
| `poly-uvm-ntt-nist-s1` | 26068 | `67d17410c836b07ac827d8376183b2630c9e8c5416b6f184d9ddfcd57268b758` |
| `poly-uvm-intt-nist-s0` | 26073 | `e8c77cbc8607e730bbf7b03a12ca5f01ed4830b49474fdaccff4a627ef08c423` |
| `poly-uvm-intt-nist-s1` | 26075 | `c3dc5a8ee3653776abd33e2be87ce9be9b5226c097de7069ac08d32d40a228c0` |

**Task 18: ss 3's jobs rerun at the defaults** (commit 4bbe9cb, RyuSim 2.4.1-44e4a2d, all pass):

| Job | Run | Log sha256 |
|-----|-----|------------|
| `poly-rom` | 25409 | `4e3d41e3c47a3f0641759f07f65b34869688db0c0930ebd063441b242c8a7e74` |
| `poly-bank2` | 25410 | `eb01c1b354af20fb45dc6c9ccb97249c4c53c8e4b91aa4c141ccfa24d0e8a953` |
| `poly-ntt-0` | 25412 | `5322dac57ac7e9dac894381ac4580b1291ea87c7121008a3b9554789162f3dfc` |
| `poly-ntt-1` | 25414 | `e56961010169dde4af13a854fac7e95bb0772c700a55d82403768df2887bfac3` |
| `poly-intt-0` | 25421 | `b18eb8075ea322a7aaebb3f857d4ceb4d8810021f39a3ff57b4a7e68c76ff0c0` |
| `poly-intt-1` | 25427 | `94504f19ccf930e82ae38b27cd57fbc8a6146c49a155d18ec20bacfcdab5b3dc` |
| `poly-ntt-roundtrip` | 25432 | `119c59f3490bf06db0107d7be75875997d5fe1d386b8bb95d12df1b4be87b7cb` |
| `poly-basemul` | 25435 | `1893f590cf81edae603b09d5970e621db6b19d05029fc17288afb02fabfe9ddd` |
| `poly-basemul-acc` | 25437 | `f9ebc0e986d5090f8e9d99edaaa6e5707a048ac3d3f5b1aad7ce9fa0d34e4571` |
| `poly-elem-add` | 25439 | `e9e70e96b96db656411d3691d5bd9d89dacb25726caff02d61842960a38c31a4` |
| `poly-elem-sub` | 25440 | `f13f619c3948555a8a27ccf19d20fa0a03bbb605bbbf17057bb0e619e0fb9f42` |
| `poly-compress` | 25441 | `1aff3cc33c8aa5ea78f60c0b8dd589f3b21cc2c10b59d98d8c58549ef3371b39` |
| `poly-decompress` | 25443 | `ff64e818d2aad72d9ad00dc5c988c91ffa9d927dc5fe9a7959ec4364b3f44752` |
| `poly-trace-ntt` | 25444 | `749b227ffb7fe439d8955a22324132fdb0780fe151eca8c4ea9acdd5a6bd298b` |
| `poly-trace-intt` | 25447 | `39abd2b0860775fd1806450da3b8e61043bb3404f665993e3b7326038140ede5` |
| `poly-trace-basemul` | 25449 | `fef61c02e49023d1ec5eadefba652929511a218f0488d550df58323e8ad9b4bb` |
| `poly-trace-elem` | 25452 | `5f2c916fe702ac2c09c97333936086e0d5fa22f14592da50a07403369c755ca0` |
| `poly-uvm-ntt-nist-s0` | 25455 | `b399cc9c4e3838342c99e7004982fb8881a07e3a6173269cc98f37e4d1b7799c` |
| `poly-uvm-ntt-nist-s1` | 25461 | `fbde12d38b80712d6d58d97466677ad298d99ba9689083d07d1df99d2176b42e` |
| `poly-uvm-intt-nist-s0` | 25465 | `4c590af90d1079072b020abe1bc8190306f8b5003360b41a367cd35190b5ffb4` |
| `poly-uvm-intt-nist-s1` | 25466 | `eae9cba8728657035aaba125c8e7862a668304ccdd7f1c1e17c3f8a640486103` |
| `poly-uvm-basemul-nist-s0` | 25469 | `71e59528c9c2edf5d05374d184a44a59351b68138ab2536eceba3e872f0ffa43` |
| `poly-uvm-basemul-nist-s1` | 25475 | `7f4cd5d7e64f472c89bd47d3d633c699cb31be5b66badba96c1b03b8a0f6486b` |
| `poly-uvm-basemul-acc-nist-s0` | 25478 | `167acdf404ff9aa22a1ef477c5c650c12db8d7fc8f9d65d33669d3eef4b1c9e1` |
| `poly-uvm-basemul-acc-nist-s1` | 25483 | `f4636331fe5b831e3fe2ca71a0b884b33ef361f0c4aa9bd88ef057b7f672f775` |
| `poly-uvm-basemul-acc-nist-s2` | 25587 | `3eb54c8055045be4c612aa5881af50b3d4d6820cee41842b171b6e50096f7855` |
| `poly-uvm-elem-add-nist-s0` | 25592 | `a47dc6331c902bd3367aeb89f092f41e09ef8a7d135771782017f70b2f94b610` |
| `poly-uvm-elem-add-nist-s1` | 25600 | `779b374aed909c76210b5cd5353824a2170f6ed195ffd4ceec5a17326b07ec25` |
| `poly-uvm-elem-add-nist-s2` | 25609 | `baf5426462734c3f335e642877ad6764924aba9c7451eafd6a1e708d33dc7f66` |
| `poly-uvm-elem-nist-s0` | 25617 | `9965f272be82d0b2444bce9393e23f2ba6119193cc83c341f745a7f0231b1c6a` |
| `poly-uvm-elem-nist-s1` | 25620 | `bdef2ef8a8da33769cc8f4461f238898f60bbf98b10386c7fbe9036e1617d2c6` |

### The cycle model, pinned (Task 2)

`ssMlkemPkg` now carries `LAT_SEQ` = 2, `LAT_HASH_C` = 4, `LAT_ENC_C` = 4 (encode = 132 cycles), `LAT_DEC_C` = 5 (decode = 133), `LAT_MOVE_C` = 4 (n + 4) and `LAT_E2E_C` = 6 (end to end = `job_cycles` + response words + 6). SAMPLE's time is simulated in C (`sample_unit_cycles`, first beat at 34 cycles), because it depends on how many SHAKE128 blocks the public ρ needs. The codec benches check `LAT_ENC_C` and `LAT_DEC_C` against the RTL, and both agree (Task 5). The end-to-end check against the whole engine is `mlkem-smoke`'s (sim 29448). From host run 24727:

```
PROG_CYCLES kind=keygen jobs=1025 job_cycles=8882..8978 job_minus_sample=6789
PROG_CYCLES kind=encaps jobs=1175 job_cycles=11636..11732 job_minus_sample=9543
PROG_CYCLES kind=decaps jobs=1177 job_cycles=16412..16508 job_minus_sample=14319
PROG_CYCLES kind=decaps-tampered jobs=1000 job_cycles=16412..16508 job_minus_sample=14319
PROG_CYCLES kind=ekcheck jobs=270 job_cycles=405..405 job_minus_sample=405
PROG_CYCLES kind=dkcheck jobs=270 job_cycles=386..386 job_minus_sample=386
```

Every job of a kind leaves the same value once `sample_cycles` is subtracted, and tampered decaps equals decaps. The generator's own fixed-cycle sums are 18 higher (keygen 6,807 and so on), because they count SAMPLE's 2 × 9 `LAT_SEQ` cycles, which the interpreter books under `sample_cycles`. The two accountings differ by that constant only.


### The cycle model, re-pinned after build 902 (Task 19)

Build 902 failed 5.0 ns because every worst path ran a slot RAM's output (or the micro-op's slot number) through the bank half-select, the role mask and the ten-way OR into a unit's first stage in one cycle. `SsMlkemPolyFile` now registers its read data once after the OR. The register is unconditional, with no enable and no reset. Units see read data `ENG_RD_LAT` = 3 edges after their address. ss 3's NTT, basemul and elem take that as a parameter (Task 18; their default stays 2), and ENCODE gains one cycle (`LAT_ENC_C` = 5). The program does not change. Unit cycles in the engine: NTT 519 (was 512), BM 144 (143), ELEM 136 (135), ENCODE 133 (132), DECODE 133. From host run 25655:

```
PROG_CYCLES kind=keygen jobs=1025 job_cycles=8939..9035 job_minus_sample=6846
PROG_CYCLES kind=encaps jobs=1175 job_cycles=11711..11807 job_minus_sample=9618
PROG_CYCLES kind=decaps jobs=1177 job_cycles=16525..16621 job_minus_sample=14432
PROG_CYCLES kind=decaps-tampered jobs=1000 job_cycles=16525..16621 job_minus_sample=14432
PROG_CYCLES kind=ekcheck jobs=270 job_cycles=405..405 job_minus_sample=405
PROG_CYCLES kind=dkcheck jobs=270 job_cycles=386..386 job_minus_sample=386
```

Against run 24727: KEYGEN +57, ENCAPS +75, DECAPS +113 cycles, EKCHECK and DKCHECK unchanged. Those are exactly the counts plan 1746's revision predicted before any RTL changed. DECAPS is 165.3–166.2 µs at 100 MHz (was 164.1–165.1) and 82.6–83.1 µs at 200 MHz. The generator now refuses a package whose `ENG_RD_LAT` isn't `ssPolyPkg::RD_LAT + 1`. Task 20 re-pinned the model before the engine's UVM runs, so they check the later one.


### The cycle model, re-pinned at ENG_RD_LAT 4 (Task 20, contingency E)

Build 929 failed on the read-address side of the role fabric: `o_uop.kind` → the unit decode → the role address mux → the PolyFile's slot OR → the bank's half select → a uSRAM's read address. Contingency E registers each slot's two read addresses after the OR, so units see read data `ENG_RD_LAT` = 4 edges after their address (`ssPolyPkg::RD_LAT` + the PolyFile's address and data registers). ENCODE takes one more cycle (`LAT_ENC_C` = 6). Unit cycles in the engine: NTT 526, BM 145, ELEM 137, ENCODE 134, DECODE 133. From host run 26086:

```
PROG_CYCLES kind=keygen jobs=1025 job_cycles=8996..9092 job_minus_sample=6903
PROG_CYCLES kind=encaps jobs=1175 job_cycles=11786..11882 job_minus_sample=9693
PROG_CYCLES kind=decaps jobs=1177 job_cycles=16638..16734 job_minus_sample=14545
PROG_CYCLES kind=decaps-tampered jobs=1000 job_cycles=16638..16734 job_minus_sample=14545
PROG_CYCLES kind=ekcheck jobs=270 job_cycles=405..405 job_minus_sample=405
PROG_CYCLES kind=dkcheck jobs=270 job_cycles=386..386 job_minus_sample=386
```

Compared with Task 19's model, that is KEYGEN +57, ENCAPS +75 and DECAPS +113 cycles, as plan 1746 predicted. Compared with run 24727 (before either register), it is +114 / +150 / +226. DECAPS takes 166.4–167.3 µs at 100 MHz, 83.2–83.7 µs at 200 MHz, and 92.3–92.9 µs at the measured 180.2 MHz. This is the model the engine's UVM runs check, and they agree with it (`mlkem-smoke` sim 29448, the NIST shards and `mlkem-uvm-rand`). At build 1018's 175.2 MHz, DECAPS takes 95.0–95.5 µs.

### The engine's measured Fmax, for ss 7 (Task 20)

Plan 1746 gave Task 20 five steps, each rebuilt at 5.0 ns. Contingency E was the last timing attempt the coxswain authorised in 5.B. **The engine closed at 180.2 MHz (−0.548 ns at 5.0 ns), not 200 MHz.** On that result the coxswain amended the 5.B gate (design 1738, "Amendment (coxswain, 2026-12-27): the 5.B Libero gate"): the gate is now a build measured and recorded for ss 7, and the 200 MHz target moves to ss 7's engine clock domain. The role masks came after the amendment, on 2026-12-28. With them, **the current figure is 175.2 MHz** (build 1018, below).

| Build | Change | Worst slack | Fmax | Worst-path class |
|------|------|------|------|------|
| 902 | as designed | −2.013 ns | 143 MHz | slot RAM / uop slot select → half select → role mask → 10-way OR → unit first stage |
| 926 | PolyFile read-data register (Task 19, +1 read cycle) | −0.713 ns | 175 MHz | codec: `d_q`/`acc_q` → `cnt_after` → 192-bit shift → `acc_sec_q` |
| 928 | C: codec insert position registered (0 cycles) | −0.767 ns | 174 MHz | codec `d` mask carry chain → `pbits`; NTT `layer_q` → read address → slot RAM |
| 929 | D: codec d-decode latched, NTT addresses a cycle ahead (0 cycles) | −0.709 ns | 176 MHz | `o_uop.kind` → unit decode → role address mux → slot OR → bank half → uSRAM |
| 933 | E: slot read addresses registered (+1 read cycle) | −0.548 ns | 180.2 MHz | IBUF/OBUF LSRAM → word role mux → codec 64-bit insert → `acc_sec_q`; Keccak client FIFO count → Keccak state |
| 1018 | the role masks (7ab90ec, 40ba6df; 0 cycles) | −0.709 ns | **175.2 MHz** | Keccak client `done_q`, FIFO count and read pointer → Keccak state (all 20 worst paths) |

The remaining paths are the word side of the role fabric feeding the codec's insert, and the Keccak client's handshake into the core. Neither was among build 902's classes, and neither goes through the poly side, which is now registered on both address and data. The coxswain amends design 1738's 5.0 ns gate to this measured figure. ss 7's engine-clock design takes 175.2 MHz and this path list as its input (design 1738, "Risk carried to ss 7").

**Build 1018 against 933.** None of 1018's 20 worst paths goes through the logic the masks changed; they are 933's second path class. That is consistent with place-and-route variation, but one build doesn't prove it. For ss 7: eight engines at 175.2 MHz give about 104k ops/s, a margin of about 4% on the portal's 100k (it was 7% at 180.2 MHz), and the cluster's own Fmax is unmeasured.

### RTL changes made while executing (none functional)

svlint failed four constructs in the plan's RTL. Each was fixed in the RTL, with no waiver:
- `for` inside `always_ff`: the FIFO writes in `SsMlkemHashIo` and `SsMlkemFrame` became one indexed write at the public pointer `f_wr_q`, with an explicit `else` hold.
- An operator at the end of a line, and an odd continuation indent: `SsMlkemSeq`, `SsMlkemFrame` and `SsMlkemEngine` now start continuation lines with the operator, at even indent.
- `for` inside `always_comb`: in `SsMlkemPolyFile`. The first fix (ea6153c) chained the OR through the slot generate. RyuSim then warned of a "combinational cycle" through the chain. The warning is a false positive: the chain has no element-level loop, and the simulated value is correct. It is filed as RyuSimAlt#922. Because the trigger was a simulator warning, the second change (cb64c90) went to David as a possible reshaping around a RyuSim issue. **David decided to keep it** (2026-12-26, coxswain task 01MATM1M8W6401EJR3KKRR9MP3). The OR is now a function with a constant-bound loop, as `rtl/dma/SsDmaRegs.sv`'s `f_mask` does it. Each output has one driver. The chain had eleven `always_comb` processes writing elements of one array variable, which IEEE 1800-2017 §9.2.2.2's single-writer rule leaves unclear.

The bench needed one fix of our own (Task 3): `pull_words` declared its offsets without a direction after a `const ref` argument, so by IEEE 1800-2017 §13.5 they inherited `const ref` and literals couldn't be passed. They are now `input`.

### What this does not show

- Power and electromagnetic side channels (design 1738 says the RTL's constant-time construction covers timing only).
- Anything through the DMA (plan 5.C) or on the kit (plan 5.D).
- 200 MHz: build 1018 fails timing at 5.0 ns, and nothing in 5.B met it.

## ss 6.A results

Plan ss 6.A (design 1765, plan document 1768): the driver and libslotshield, off the board.
RyuSim isn't involved (host lane and one script-only bench run). Commits are on
`cox/ss-6-V9PWXKY1`; the header move to `sw/include/` is commit 49cff7f, alone.

| Check | Run | Commit | Log sha256 | Result |
|-------|-----|--------|------------|--------|
| bc2 probe (Task 2) | hw 334 | d742b73 | `e79d2661…1160a` (`out/host.txt`) | kernel 7.0.0-48-generic, lockdown integrity, sig_enforce Y, headers installed, kdump loaded: [hw-334](../docs/hw/runs/hw-334.md) |
| `kmod-probe` (Task 3) | 25786 | 49cff7f | `445135e2…d0ba` | judged fail by `ci/run`: the script printed `result=pass detail=…`, and a pass must end in `result=pass` (fixed in 04b80b7). Its facts stand |
| `kmod-probe`, fixed | 25810 | 8362696 | `0968eecc…f0f1` | pass; `missing: flex bison bc gelf.h libelf.h`, uid 1000: subaya-platform #1207 |
| `bench-build` after the header move (Tasks 5, 9) | 25800 | 570df75 | `521dd216…9713` | pass |
| `mlkem-prog` after the header move (Task 5) | 25801 | abc5ede | `d3e5f3a1…5960` | pass |
| `reuse-lint` (the dual-licensed headers) | 25803 | 04b80b7 | `feef02b1…ef54` | pass |
| `sw-build` (Task 20), seed 1 | 25806 | e931c93 | `47ed0f29…a854` | pass, 12.8 s: `RING_RESULT checks=62 errors=0`, `LIB_RESULT cases=567 checks=2996 errors=0`, every tool mode errors=0, the loopback `kat` red failed |
| `sw-build`, seed 7 | 25808 | 8362696 | `dac9dc9c…1437` | pass, 11.9 s |
| the whole `pr` set at the PR's first head | 25811–25836 | f10ebce | (each in `ci/out/<job>/result.json`) | every job pass, `sw-build` 25835 included |
| `sw-build` after PR #72's review (the per-file cap, layer 1's broken check) | 25837 | da0abad | `e3a47929…2b97` | pass, 10.7 s: `RING_RESULT checks=69 errors=0` (t_cap added), `LIB_RESULT cases=667 checks=3099 errors=0` (100 batched keygens on a ring of 8 added) |
| `drv-build` (Task 21), the module's first compile | 25898 | 3871024 | — | fail: `ss_done` collides with an enum constant in linux/seqlock.h; renamed `ss_cdev_done` (ea4c865) |
| `drv-build` | 25899 | ea4c865 | — | compiles warning-free under `W=1 -Werror`; fail on checkpatch only (`kzalloc_obj` twice, a blank line), fixed in 27f9ea2 |
| `drv-build`, cold | 25900 | 27f9ea2 | `68dbb423…0b2d` | pass, 56 s: `slotshield.ko` 48,536 bytes, `checkpatch.pl --strict: clean over 6 files` |
| `drv-build`, warm | 25901 | 27f9ea2 | `36605f6d…5199` | pass, 60 s: under 5 min, so in `pr` (plan 6.A decision 7) |

`LIB_RESULT cases=567` is the 167 NIST ML-KEM-768 cases (keygen, encaps, decaps, both key
checks), 300 random chains and 100 batched keygens, all through libslotshield, the driver's
ring core and ss 5's engine program in C. Two mutation checks showed the tests can fail: with the
ring core's generation compare disabled, `ss-ring-test` gives errors=3; with decaps' K decoded from
the wrong offset, `ss-lib-test` gives errors=112. After the review: without the fake's per-file
cap, `t_cap` fails 3 checks; without the batch window's reap-before-retry, the small-ring batch
gives errors=101.

Before it could compile (subaya-platform #1207, live 2026-12-27), the kernel module was read
through, and the findings are fixed in ca011aa (DMA freed only after bus mastering is off, a
missing include, REAP losing a completion on EFAULT, and others). Its first compile then found
one more: a name clash with the kernel's own `ss_done`. `drv-build` checks only compiling and
style: with no `vmlinux` there's no kernel `Module.symvers`, so modpost's unresolved-symbol
check (`KBUILD_MODPOST_WARN=1`) is plan 6.C's, built against bc2's own headers.

What isn't proven here: anything on bc2 beyond the probe (6.C), interrupts (6.B), and ML-KEM on
the card (6.D).

## ss 6.B results

Plan ss 6.B (design 1765, plan document 1773): completion interrupts. That covers register map v3
(`IRQ_EN`, `IRQ_PEND`, `o_irq`), `SsPcieIrq` (an MSI through PF_PCIE's bridge over the APB link), the
bench tool's `irq` mode, the driver's interrupt mode and the ring core's interrupt work, plus
rev-6a's modpost nit on `drv-build`. Every sim run is RyuSim **2.4.2-9b1369c** on runner-home1
through `ci/run`, seed 1. Commits are on `cox/ss-6b`. The mutation commits are tagged
`evidence/ss-6b-mut-<x>`.

| Check | Run | Commit | Log sha256 | Result |
|-------|-----|--------|------------|--------|
| `core-probe` (Task 2): PF_PCIE with the APB link and MSI1 | 930 | a25020d | `646cce77d6ff3de1729235037e2ee79b476016537852f02766ce9c211cc9a059` | pass: both read back as configured; `APB_S_*` and `PCIE_1_INTERRUPT[7:0]` present (`fpga/pcie/CORES.md`, build 930) |
| `bench-build` (Task 3), first try | 26027 | 25b643f | `f052c0bfe47b0ce925906f7aedee1ee98ebda1d9ff0446ad71b17d62d4deed7d` | fail: `run-loopback_test.sh` pinned the fake's ID at v2, which the plan missed; fixed in 8ed6f3c |
| `sw-build` (Task 3) | 26028 | 25b643f | `8b5cf4a21e142a0d2aee935dfa1b0270c13f22986aa6eb878d003ae3262fc789` | pass |
| `bench-build` (Task 3) | 26030 | 8ed6f3c | `58d6d2da7e1fd43bd818d98f55e367b29e36b9b7ce9f5ea47209a7016963d950` | pass |
| `lint-sv` (Task 3) | 26031 | 8ed6f3c | `37e25f823b8f1db1844ead67e874f62bb46d86fe51845234b02065a11882ebf3` | pass |
| `dma-irq` red (Task 4) | 26032 | 8ed6f3c | `6569e6e58897b6bd5643b7781e2a5b5ecc9a0b28127ddc21bfc413a96d0c4b99` | fail as predicted: `i_irq_hw`/`o_irq` don't exist yet (PortDoesNotExist) |
| `dma-irq` green (Task 5) | 26033 | 3f83473 | `8a4cefe1de69a6c0ea5a9c50d1d504c8e4de1c6d6258ecad6fbfcb28b1c24e76` | pass, `checks=64376 errors=0`; no `a_irq_edge`/`a_irq_pulse` failure |
| `dma-smoke` (Task 5) | 26060 | 3f83473 | `ccd7e1d97ca91a199b74e3ad9204de10b6b5dd1e97ecc212a536884303e81bd5` | pass, `checks=10693 errors=0` |
| `lint-sv` (Task 5) | 26061 | 3f83473 | `073c43f986aefdca79e0819077884eec80090f784d01c0effc480ef32a8c5f8b` | pass |
| mutation 5a: a set wins over a same-cycle clear | 26063 | 89cf65f | `18b142f7808064e9d7e02b94895959dfce9f2def936bbfed0a41b601396d8505` | **pass (survived)**, as the plan predicted: random traffic never sets and clears `IRQ_PEND` in the same cycle. Not covered by a directed test; the reason a clear must win is in `rtl/dma/README.md` |
| mutation 5b: `o_irq` a level, not a pulse | 26067 | da5f3a1 | `977e1145aac62a5aa91aed5ce230af6655bbf6df87d8f5326faec072c29199ed` | fail as required, `checks=74776 errors=10408` (`a_irq_edge`, `a_irq_pulse`, "makes one pulse") |
| mutation 5c: a halt doesn't set `IRQ_PEND[1]` | 26070 | 655f177 | `bdd3f7d394523a1b81c6042a22ee43121b17dcd9b7d45a035cf8f370574658c9` | fail as required, `checks=64376 errors=2` ("a halt sets IRQ_PEND[1]", "the halt makes one pulse") |
| `dma-regs` on v3 (Task 6) | 26071 | 5b60ed8 | `77b39a8f34a54b862d1e4f2c06f38692bc8602b9a79536fbf25d0bfe06c4cf58` | pass, `checks=290 errors=0` |
| `dma-sg-random` on v3 (Task 6) | 26072 | 5b60ed8 | `7b6a4247fe93e7305cf1f31f7af331906c7bf99d594dd29a3d3bd0b0dc39efe0` | pass, `checks=415867 errors=0` |
| `dma-ring-wrap` on v3 (Task 6) | 26074 | 5b60ed8 | `887a71993f14704aba3230b8803affdfeaa8321e6d3113c8e108f3ce23252180` | pass, `checks=26835 errors=0` |
| `dma-backpressure` on v3 (Task 6) | 26076 | 5b60ed8 | `ac5a593cdff85716ac7739ecf6ca4c5720e3d57eac79713d275ca006d21248c3` | pass, `checks=11048 errors=0` |
| `dma-errors` on v3 (Task 6) | 26077 | 5b60ed8 | `f8715b2b2fc3aef527b73bf2cec25b526fb2aaa9658134a11b95e8df625ef033` | pass, `checks=15255 errors=0` |
| `dma-noninterference` on v3 (Task 6) | 26078 | 5b60ed8 | `aac032e88f351078838a364f6a9c6d508315da90d0820f99865a113f17b50000` | pass, `checks=40003 errors=0` |
| `dma-plain-fifo` on v3 (Task 6) | 26079 | 5b60ed8 | `3fa9a855fc984d92aa4dde946b46abce8fe46c64c26ecb99ab6778044edbab85` | pass, `checks=176340 errors=0` |
| `dma-plain-regs` on v3 (Task 6) | 26080 | 5b60ed8 | `a71190520ba26add2f91afceca1d57bb923d0e70f3f99838a266b73efd04ec7e` | pass, `checks=233 errors=0` |
| `dma-plain-smoke` on v3 (Task 6) | 26082 | 5b60ed8 | `9ccf36dc86e72190a7dc15aba7721bb9958c12ce9549d1b3f7c8e359f40fdd25` | pass, `checks=4138 errors=0` |
| `dma-plain-sg` on v3 (Task 6) | 26083 | 5b60ed8 | `7623279863caa835a878da7fdd6560687017d55479a2746c90c6311d7f65e984` | pass, `checks=160138 errors=0` |
| `dma-plain-wrap` on v3 (Task 6) | 26088 | 5b60ed8 | `514e94c2f84fac0d606ee15bd6b755862aab1871bd0c68d7bc2febe969ae3139` | pass, `checks=10767 errors=0` |
| `dma-plain-backpressure` on v3 (Task 6) | 26089 | 5b60ed8 | `20a314d130bbe514cde3194d0564f7a4cc74d5273809e6736d3bf3f1d2175932` | pass, `checks=4299 errors=0` |
| `dma-plain-errors` on v3 (Task 6) | 26090 | 5b60ed8 | `6245ce2cf72b5b62815eb7cf67b7e5916735f72afe9f1639aaff75daf9dce291` | pass, `checks=6550 errors=0` |
| `dma-plain-reset` on v3 (Task 6) | 26091 | 5b60ed8 | `e24a1f9702d7b1a7908995b39942fc8789469c393982cfc5bedc1060edb35241` | pass, `checks=38297 errors=0` |
| `dma-plain-rollover` on v3 (Task 6) | 26092 | 5b60ed8 | `acdab69c8a99090c530a9c8673af520ca6645b51de30648afb8533dbdd1bea02` | pass, `checks=659834 errors=0` |
| `mlkem-sys-smoke`, `mlkem-sys-nist` (Task 6) | — | — | — | not run: ss 5's system bench isn't on `main` yet (checked at 4aeee89). Settled by the coxswain (question 2514): whichever of ss 5's PR and this one merges second runs both on the v3 DMA and cites them |
| `pcie-irq` red (Task 7) | — | 3f83473 | — | refused by `ci/run`: a listed source (`fpga/pcie/SsPcieIrq.sv`) isn't in HEAD yet. No run id, as the plan allows |
| `pcie-irq` green (Task 8): TL modes 0 (80→125 MHz at `PCIE_INIT_DONE`), 1 (80) and 2 (125), against the 100 MHz AXI clock | 26062 | 5b60ed8 | `1052b675e759d478c6095b3a3560d8d2ed64dbdc8e976d7f4eecea2101f0bc7d` | pass, `checks=93 errors=0` |
| `lint-sv` (Tasks 8, 9) | 26064 | 5b60ed8 | `f1d47cefc79939474ec6e305d59f0f4b4508e4a33396bbae74fdb03b77410cdc` | pass, 47 files |
| mutation 8a: no `ISTATUS_HOST` clear before a pulse | 26065 | 1dc1a17 | `17b3ee5b9f6bb701c66537fab3ba0fd8b0f126ba0551d93235048cbaba43d369` | fail as required, `checks=81 errors=9` ("ISTATUS_HOST is cleared before every pulse", "one MSI per pulse") |
| mutation 8b: a two-TL-cycle pulse | 26066 | 801da2b | `d9dd20e23853a5ba8252ca88e08ece3f47f3afc327fd8d1d088d652b3dc0bed0` | fail as required, `checks=93 errors=6` ("every pulse one TL cycle", in all three modes) |
| mutation 8c: the pending request cleared at `S_MASK` | 26069 | 3777e62 | `f1d4bc7fa3089b54209e74ccf4a3b97871d1cebf874a49e45e19da369e8fca7c` | **pass (benign)**: an `i_irq` that arrives during MASK/CLR is still followed by that round's pulse, so no completion is lost |
| `pcie-regen` (Task 10), first build | 931 | e7d633b | `35c76a05ecea62c47453ca2af4fa70a5e5a6007f8c7ba7cda33c3625ec59752d` | timing **failed**, −8.19 ns, only on `SET clk_tl_125m to clk_tl_80m` (u_irq's TL flops through `u_tlmux`). Fixed in a5414c4: `fpga/pcie/CORES.md`, "Timing of the TL side" |
| `pcie-regen` (Task 10) | 932 | a5414c4 | `9b054ffb6c04fd4f46eb5b488ddabd211c4d865299ffde75e0e02bda506c7dff` | pass, timing **met**: worst setup slack `clk_axi_100m` +3.475, `clk_tl_80m` +10.802, `clk_tl_125m` +6.767 ns; every check constrained; all six inter-clock sets "No Path". 4LUT 3874, DFF 2074 (912: 3713, 1991). `.job` sha256 `bea1e3cea2382862e93b864803eaea21932819ca8b26973a74b5a08f76254470`. `build.tcl` matches the generated flow (`ci/flow check`, by hand: see below) |
| `bench-build` red (Task 11) | 26035 | 1cc01f4 | `2926d872c02848f0a4829030843cd5acb454142e6a0ccfbb4a71342f9e1c41cb` | fail as predicted: doesn't build (`ssdma_id_version` and the fake's interrupt model missing) |
| `bench-build` (Task 11) | 26036 | 07530ff | `807964a736bdd722e7cb35962b4f51888cff2ec47848c109d1909edea93560ff` | pass: `ssdma-test` 97 checks, 0 failed |
| `sw-build` (Task 11) | 26038 | 07530ff | `5e8b757b77e2c9a18e2e96229281194a70d4602126a971e5d8d714bd54177e40` | pass |
| `bench-build` red (Task 12) | 26039 | 07eec79 | `b97b995b7c6a263e6a4816a8efaa35d41c7a0ad01716728e55cacc61383132ff` | fail as predicted: `ssdma-loop --fake --mode irq` is an unknown mode |
| `bench-build` (Task 12) | 26040 | 2b2e641 | `490b9767689f583e19e17f3abf1b0e9ff174dc20e061e0ac9e980a7c4d928ebd` | pass: `SSDMA_RESULT mode=irq … errors=0 msi_bursts=1000 msi=2002 halt_msi=1` on the fake; `run-loopback_test.sh` all pass |
| `sw-build` red (Task 13) | 26042 | d73a325 | `cdcaafa079ece2eef9af93ec7911208e7115b1592672ed237bf688fee4392796` | fail as predicted: `ss_ring_irq*` undeclared |
| `sw-build` (Task 13) | 26044 | a50fd10 | `21add544896711bd00a5f7fe44d3e379c37c74f31a88adde2daa0fd199bb4e9f` | pass |
| mutation 13a: `IRQ_PEND`'s read-back removed | 26058 | 15d6144 | `31569d329d373260c33b213b470852411cafe980627a9840120ab35ddd04ff64` | **pass (survived)**: the fake has no posted writes, so a missing read-back can't show there. The kit (hw 336, the `irq` mode's clear and read-back between 1000 bursts) and 6.C's driver runs are its evidence |
| mutation 13b: the halt rule disabled | 26059 | 5351fc9 | `f32310186163b57a07b69b661bacc068c80684acd9888624452877afe1119ba7` | fail as required (`ss_ring_test.c:335`, "IRQ_PEND[1] with nothing in the rings recovers") |
| `drv-build` (Task 14) | 26045 | 2cbb3ad | `14cf7b4a17fef28db190716455ca4a95cd9493af27a34dd38c7974645bc12612` | fail: label `err_ida` defined but not used, under `-Werror` (a plan bug); fixed in 5b60ed8 |
| `sw-build` (Task 14) | 26049 | 2cbb3ad | `649b0d844be299bdc8572f26bdd1b8fa244a5064ffc19c3316e77134664df4b4` | pass |
| `drv-build` (Task 15) | 26050 | e7d633b | `e696b019d92dfc05d995cf323b2ff64e93e0bc3fc3be3db9a9fa16db96d7e3eb` | fail: the same label |
| `drv-build` (Tasks 14, 15) | 26054 | 5b60ed8 | `80619ee4c8901c670779227dba411c62463ed4b3131099f9c5490b36d137e341` | pass: `W=1 -Werror`, `checkpatch.pl --strict` clean, the modpost filter's self-test passed, and only the 10 `undefined!` lines (no `Module.symvers`) |
| mutation drv: a section mismatch only modpost sees | 26057 | bbd97ae | `496e0c5a5fe1595376a50f4a2b414d32f919e51474bba936dc7014c8c06cf2d4` | fail as required: "modpost warned about more than unresolved symbols". An earlier try failed on Task 14's unused `err_ida` label instead, so it tested nothing; its scratch commit was not kept |
| PROGRAM build 932 with a `remove` pre-script, then `enum` (Task 16) | hw 335 | a5414c4 | see [hw-335-338](../docs/hw/runs/hw-335-338.md) | pass: 5 GT/s x4, ID SSPC v3, `irq_bridge=1 irq_apb_err=0 irq_apb_tmo=0` |
| `irq` (Task 16) | hw 336 | a5414c4 | see [hw-335-338](../docs/hw/runs/hw-335-338.md) | pass: `msi_bursts=1000 msi=2002 halt_msi=1 errors=0`, wake-up p50 13.1 µs, p99 14.7 µs |
| `all 2` (Task 16) | hw 337 | a5414c4 | see [hw-335-338](../docs/hw/runs/hw-335-338.md) | pass: 404.3 MB/s, 119,436 pkt/s, latency p50 9.9 µs, p99 10.1 µs (912: 404.0, 119,582, 9.9, 10.4) |
| `red` (Task 16) | hw 338 | a5414c4 | see [hw-335-338](../docs/hw/runs/hw-335-338.md) | pass: one DMAR fault, ours, then 303,104 bytes clean after a soft reset |

**The flow check on build 932.** Both `pcie-regen` submits timed out on the client
(`context deadline exceeded` on `POST /ci/runs`, subaya-platform #1157, now Subaya's stage ci 18).
Each time the server created the build anyway (931 and 932). `ci/run --follow` judged them, but
`ci/run` never learned their commit, so it skipped `ci/flow check`. `suya build list` gives the
build's `recipe.commit` (a5414c4 for 932). `ci/flow check pcie-regen --log <log> --at a5414c4`, run
by hand, printed "fpga/pcie/flow/build.tcl matches the flow Subaya generated". `ci/run --follow`
could read the commit from the build itself (it does since ss 2W.B). This is a finding for Subaya, not worked around in
the seam.

**What the mutations say.** Each red mutation fails on the check written for it. Three survive,
and each is explained in its row:
- 5a: no same-cycle set and clear in random traffic;
- 8c: benign by construction;
- 13a: the fake can't show a posted write.

**What #1014 means for `pcie-irq` (added in ss 2W.B).** RyuSimAlt #1014 draws a random `repeat` count again before every iteration, so on every RyuSim up to 2.4.3 the random gap between interrupts is shorter than the bench says. Measured: gaps go up to 28 cycles, not 60 (sim 28774). The checks and verdicts of every run cited in this file stand, but longer random gaps weren't exercised; the `basic` part covers a fixed gap of 80 cycles. Rerun the job once a RyuSim with the fix is pinned ("ss 2W.B results").

The plan said these scratch commits "never leave your machine". They had to leave it: `ci/run`
uploads only commits that are the tip of a branch on origin. So each was pushed to a
`cox/ss-6b-mut-<x>` branch, tagged `evidence/ss-6b-mut-<x>` so the cited runs stay reachable on a
public repo, and the branch was deleted.

What isn't proven here: the driver's interrupt mode on bc2 (only built and unit-tested on the
fake: 6.C), and ML-KEM on the card with interrupts (6.D, and `mlkem-sys-*` above).

## ss 6.C results

Plan ss 6.C (design 1765, plan document 1777): the driver on the kit. It covers the ring core's
debug hold and `slotshield-tool recover` (Tasks 2–5), the root helper's `drv-load`, `drv-unload`
and `drv-bind` with their test (Tasks 6–7), the bench script `sw/driver/run-driver.sh` with its
bootstrap and test (Tasks 9–10), the prep PR #74 (merged as ac08569) and David's window (Task 13),
then the bench runs (Tasks 11, 14–20). Host checks run on Subaya's host lane through `ci/run`.
Commits are on `cox/ss-6c` (through PR #74) and `cox/ss-6c-2`. Each mutation commit was pushed to a
scratch branch, tagged `evidence/ss-6c-mut-<x>` so the cited run stays reachable, and the branch
deleted; a suffix (`-2`, `-3`) is the same mutation re-run after a later change, since evidence
tags never move.

| Check | Run | Commit | Log sha256 | Result |
|-------|-----|--------|------------|--------|
| `sw-build` (Task 2, red) | 26133 | 6b2da69 | `5127bcaf572573562753a60491124728b167ae00b2d412f21d035d1456da21cc` | fail, as expected (red): the ring core has no debug hold yet |
| `drv-build` (Task 3) | 26137 | b820ca5 | `0bb47f5a071fee85d02d6e6715398b1310d1ed3dda88868fdecbf8c6fc14e5e4` | fail: checkpatch, a comment in `ss_ring.h` over 100 columns; fixed in 01c42e6 |
| `sw-build` (Task 3) | 26138 | b820ca5 | `77047b89dfb022538076e570422e9defcad05deeee8517ff24f399f60c8e6236` | pass |
| `drv-build` (Task 3) | 26153 | 01c42e6 | `146652f4ab3dc33f4ab07c9e37113b28f7ed5ff54dd96fef24fc92e865aef272` | pass |
| `sw-build` (Task 4) | 26157 | 2791789 | `f88d5f593c6d6034cf5019d023ff572f4db39c982b087ddb46fb1d3831dba374` | pass |
| `drv-build` (Task 4) | 26158 | 2791789 | `ece35cae5053e70778cdf85c33e918d82119269e0b151dcbc9ca3566f1351ece` | pass |
| `sw-build` (Task 5, red) | 26174 | 39a5dc1 | `7ead3e2b22c52140a307c2dd8225af753813c6ab58611019d69b159d966e4d23` | fail, as expected (red) |
| `sw-build` (Task 5) | 26175 | 7d49669 | `f8b6e2b3354f3224c419866bc2cb7048578cb6a2a6b9b4dac907c501f0038ca8` | fail: the plan's `recover` submitted all 512 jobs at once and SUBMIT refused it (EINVAL); fixed in a09dd09 (at most `SS_MAX_BATCH` per call) |
| `sw-build` (Task 5) | 26176 | a09dd09 | `4b60eae76ecff3dcd8db7affc1c1e3d10bf39aee9350717836497ef133af263b` | pass |
| mutation `hold`: the ring core ignores the debug hold (`evidence/ss-6c-mut-hold`) | 26177 | 8855e98 | `7a48780141f775a171679a8ec96233b9864f3ab9a6827bba38fc695485e0c476` | fail, as required |
| `bench-build` (Task 6, red) | 26178 | 88033a7 | `ef5d4f2e01d72bb9bdf90459e970ba4259503900f8e2e901655183dacb4c87da` | fail, as expected (red) |
| `bench-build` (Task 7) | 26179 | 5d468c9 | `6d193399e84d8f952beba076a9ba389fcef2d6c12841717e51d65f5ce79070b9` | pass |
| mutation `reach`: drv-load fetches every ref and skips the branch check (`evidence/ss-6c-mut-reach`) | 26180 | c0888a7 | `123a957cb4c714a0c642ad2502a05ba83a41fbac5909d235b9a93985444cb3dd` | fail, as required |
| mutation `link`: drv-load skips the regular-file and symlink check (`evidence/ss-6c-mut-link`) | 26181 | 718b807 | `3052d1b58fef750bbf0769249fcdd7f4db6ab71da459dc58c20898a8d206c6b1` | fail, as required |
| `reuse-lint` (Task 8) | 26182 | 4de06c3 | `7546183561640a9ca32e25bedbf6ffe1755060a56b2652bb595eea505eccfcf1` | pass |
| `sw-build` (Task 9, red) | 26183 | 3175b29 | `af57e88cab46fbaedc4d9fa3afbb79ec353df67b08d349f6072bf1729ee9686d` | fail, as expected (red) |
| `sw-build` (Task 10) | 26184 | 736e2ba | `c9e1cc6b095890b6b60631f97fc500cfd281cac097926db21e5c0c31db34f2e3` | pass |
| `reuse-lint` (Task 10) | 26185 | 736e2ba | `362f1de5ed5934a714b4d532d7876e25b6ac28d206f6dedbd353da8f89dbcfab` | pass |
| mutation `trap`: run-driver.sh without its unload trap (`evidence/ss-6c-mut-trap`) | 26186 | 4fd990f | `6e592ce4d9ddc2fb118d8553dcf083828f7cf0da3e189ea5bc7392bc71b21de0` | fail, as required |
| `bench-build` (PR #74 review 1) | 26201 | c2181a4 | `e1eb10404ffe8d8db5f1a4a5ff3a86a3243222dcc61397e37952a782b72986ba` | fail: the helper test's fakes needed procps, which the host lane doesn't have; fixed in ee465f5 (they track the lingering process by a pid file) |
| `sw-build` (PR #74 review 1) | 26202 | c2181a4 | `971873da4c10ff55e917cad2da9416c95741a085614fbc76a56ed21009a83957` | pass |
| `bench-build` (PR #74 review 1) | 26217 | ee465f5 | `4fb6ee62adc96d9a6a83dfec90c191c6922393ff94c1d144c478144796113550` | pass |
| mutation `owner`: drv-load skips the check that ss-build wrote the module (`evidence/ss-6c-mut-owner`) | 26232 | 26a4079 | `c1cb5c6ce8104646ad46751817905142052e8a3979efc41cb2adfb59efc3809d` | fail, as required |
| mutation `link-2`: drv-load skips the regular-file and symlink check (`evidence/ss-6c-mut-link-2`) | 26233 | 51397b7 | `cf6d1cd06f76370ac049af6d8c0ae08a0adb2dce6896daa236dd6e2ffacc4e3e` | fail, as required |
| mutation `reach-2`: drv-load fetches every ref and skips the branch check (`evidence/ss-6c-mut-reach-2`) | 26234 | d7ba7c6 | `af2da17104ccb8446b669e53d90c005b2e282e225337727e52eee0b6e1a47732` | fail, as required |
| mutation `trap-2`: run-driver.sh without its unload trap (`evidence/ss-6c-mut-trap-2`) | 26235 | d257636 | `e28931308568e98c9127811efd78cf6ce47a6ecf24068620e3203e554275611b` | fail, as required |
| mutation `probe`: run-driver.sh passes without the probe line (`evidence/ss-6c-mut-probe`) | 26237 | 25d0d73 | `60275844074d235f7c5833dcd348419d254abbe609b43607042988ce87b14c17` | fail, as required |
| mutation `hold-2`: the ring core ignores the debug hold (`evidence/ss-6c-mut-hold-2`) | 26238 | de34f74 | `06864a5accd526115b872f963eb81fd8643c9ae1571b18700ac088dc83c8c14a` | fail, as required |
| mutation `reap`: the helper drops its reap before the build and in its exit trap (`evidence/ss-6c-mut-reap`) | 26241 | 34b19e3 | `9d0bcefcb719f8009c5849f19991e645ca91f60cacb5dd7caa937d417f2e4c21` | fail, as required |
| `bench-build` (PR #74 review 2) | 26244 | 5f9395e | `b795abfa1d04baa3eea049ea28452ddca1ca95a2ae95f337c52638e0e4aa8270` | pass |
| mutation `reap-2`: the helper drops its reap before the build and in its exit trap (`evidence/ss-6c-mut-reap-2`) | 26260 | 28dfba3 | `713116593cf7941764d78f357e7d78dd7514e3685a069ee5a0b9d1a0fdf3415d` | fail, as required |
| mutation `reaponce`: reap kills once and does not confirm (`evidence/ss-6c-mut-reaponce`) | 26262 | f1d27c3 | `5b9eef68266e187e2631d9b340bf9718fddf99a121653c081283bfbdeabdf6b1` | fail, as required |
| mutation `pgrep`: reap takes any pgrep status as "none left" (`evidence/ss-6c-mut-pgrep`) | 26263 | 88e8dc8 | `f4bc350c6e637a7f8c2ab9ffbfb055ff9f06147cfced517c39c51640df1b0423` | fail, as required |
| mutation `sigtrap`: no HUP/INT/TERM trap during the build (`evidence/ss-6c-mut-sigtrap`) | 26264 | 29efe2c | `72c531d6fc2ea5eb22f7ae1ac99132f89e282ef623cb8a78ac51f12b03933a98` | fail, as required |
| mutation `chown`: the tree becomes root's only after the checks (`evidence/ss-6c-mut-chown`) | 26265 | f773a65 | `1e4db61dc2392371a037a9b0cdb1093de71f154def8e771ca7368a691de48d95` | fail, as required |
| mutation `chmod`: no chmod -R go-w on the tree (`evidence/ss-6c-mut-chmod`) | 26266 | 13ae28b | `944ff57aa59e85cbdcb1bbca771bf699549e4535162e7fd3d52b45d372ec737e` | fail, as required |
| mutation `owner-2`: drv-load skips the check that ss-build wrote the module (`evidence/ss-6c-mut-owner-2`) | 26267 | bec0f5e | `47009c19ae0ea1b6a71ad071f4ac5d784218e4046beeca687b5813039a664d28` | fail, as required |
| mutation `link-3`: drv-load skips the regular-file and symlink check (`evidence/ss-6c-mut-link-3`) | 26283 | 00b2a8f | `9f75607823e88fe017cbf819b1719748e5fa661f9f3cbdad79b9c5270f7c79ea` | fail, as required |
| mutation `reach-3`: drv-load fetches every ref and skips the branch check (`evidence/ss-6c-mut-reach-3`) | 26286 | e8ef57d | `95b88e9f9a5ca7b8d37fec3460420732d12e5e813d4505a8d0b7361ed71c2ca0` | fail, as required |
| `bench-build` (PR #74 review 3) | 26292 | a9a5009 | `ed7187e499052ec543a6829815195bfe03a4dc8cf13fdb87091e04a8f219c3e2` | pass |
| mutation `fgmake`: make in the foreground (a signal during it is not handled) (`evidence/ss-6c-mut-fgmake`) | 26307 | e63f057 | `712724e86a19106c2376526b08f4e840be2bb337b84305a95f01a8517f930266` | **pass (survived)**: a false negative of the test's fake, fixed in 2fe629b and re-run as `fgmake-2` |
| mutation `sigtrap-2`: no HUP/INT/TERM trap during the build (`evidence/ss-6c-mut-sigtrap-2`) | 26309 | 7ab2d2f | `77c61c9fda8c1b3865f0d36485e75b4bbe3632d012f4671d5538cc9854eb77b6` | fail, as required |
| `bench-build` (PR #74 review 3, nits) | 26311 | 2fe629b | `594d8e79da5778d99fab997e5607ab267f159b7775a80f1094097af4f40ef7d7` | pass |
| mutation `fgmake-2`: make in the foreground (a signal during it is not handled) (`evidence/ss-6c-mut-fgmake-2`) | 26326 | 4799ec0 | `e32a150b056860ab17fd8f8f29480581f30445b4dcc58bfe8ab1a60fa15e97e2` | fail, as required |
| mutation `sigtrap-3`: no HUP/INT/TERM trap during the build (`evidence/ss-6c-mut-sigtrap-3`) | 26327 | 4294e43 | `4b4a920a9ee0a6d23c66b0d179c238ad9596e27565acdb8f4b90d4489593d90c` | fail, as required |
| mutation `reaponce-2`: reap kills once and does not confirm (`evidence/ss-6c-mut-reaponce-2`) | 26328 | 1383607 | `9d67cf72caff6e6c595d69e0cf8134d6c32002379ff0022ef7a4dc13add788be` | fail, as required |
| mutation `reap-3`: the helper drops its reap before the build and in its exit trap (`evidence/ss-6c-mut-reap-3`) | 26330 | 4a1f9d8 | `9635a400ce91df02b7e574680f7c52be221a07d26235b791640a458b7a2778e6` | fail, as required |
| `sw-build` (Task 20, probe's reset) | 26365 | e64f52c | `187486c5dd0cfb9afd79eea2ab58fa76dcda7e84bf0d62bfcd6129ae0950b68e` | pass |
| `drv-build` (Task 20, probe's reset) | 26366 | e64f52c | `84482d0f6961b86aebbbbc925d28e051c1abe66fdd2a63a270dc744836045b0b` | pass |
| mutation `idreset`: the ID check skips its reset (`evidence/ss-6c-mut-idreset`) | 26367 | 6cc4811 | `2d1bf6baec0e0bbdaa6da8f493fe574d0cdab7384f6e8395433989b70b6f1729` | fail, as required |
| mutation `idgate`: the ID check resets whatever the first read (`evidence/ss-6c-mut-idgate`) | 26386 | 5144828 | `9b5f988fd5b73ef7e97a8d7da7e13ff53d580f9b8611ab5c69b0f5f85f977e62` | fail, as required |
| mutation `idrc`: the ID check ignores the reset's return (`evidence/ss-6c-mut-idrc`) | 26388 | c138dbd | `4467641b6a7451044ba33edceba9339e012e3e1d55bdd994e37a3fbb628bfce9` | fail, as required |
| mutation `idreread`: the ID check does not read again after the reset (`evidence/ss-6c-mut-idreread`) | 26390 | f73d79c | `ea70ac4d4c98bc1bcf74ad098f28dab1ffbb766c67bfb8669df0e6f51ff78c05` | fail, as required |
| `sw-build` (Task 20, `fresh()` reverted) | 26368 | f13b39d | `7150ef2b365ed921d9c0fdf75c7c3d70284f5a0fce0982e81f4df371f8911f66` | pass |
| `sw-build` (Task 20, `id_reset` in the verdict) | 26369 | 20dbeaf | `0a2594b104734d747a908254cc39baa72e72a3a11dc51873236a2ef8374401d2` | pass |

The bench runs (Subaya hardware runs on bc2, build 932, nobody at the bench) are recorded with
every capture's sha256 in `docs/hw/runs/hw-339-356.md`:

| Bench run | Mode | Commit | Result |
|-----------|------|--------|--------|
| 339 | build (Task 11) | 736e2ba | pass: built against bc2's 7.0.0-48-generic, every symbol resolved |
| 344, 345 | info, interrupts and poll (Task 14) | f4f3052 | pass, `drvmode=2` and `drvmode=1` |
| 346 | loop (Task 15) | f4f3052 | pass: 10 GiB, 197.6 MB/s, `errors=0` |
| 347 | procs (Task 16) | f4f3052 | pass: 8 processes, 28.5–28.8 MB/s each |
| 348 | recover, debug build (Task 17) | f4f3052 | pass: 256 ok, 256 timed out, 1 reset, then clean |
| 349 | reload (Task 18) | f4f3052 | pass: ENODEV under removal, 10 cycles, then clean |
| 350 | modes (Task 19) | f4f3052 | pass: 106,337 jobs/s p50 18.0 µs (interrupts); 103,434 jobs/s p50 19.7 µs (poll) |
| 351 | handback (Task 20) | f4f3052 | **fail** `detail=drv_bind`: BAR0 read all ones after vfio-pci's release |
| 352, 353 | diagnostics: read-only state, then `run-loopback.sh enum` | f4f3052 | pass: config space intact; vfio's bus reset on open cures it |
| 354 | handback with a remove and rescan | 917f60c | **fail** `detail=drv_bind`: a rescan doesn't cure it |
| 355 | handback, probe resets an all-ones card once | 20dbeaf | pass, `id_reset=2 id_reset_fail=0` |
| 356 | info, release build (Task 14 again) | 20dbeaf | pass, `id_reset=0` |

**What the mutations say.** Every mutation fails the check written for it, except one false
negative: `fgmake` (run 26307) passed. The test's fake kill-all read its pid file 0.3 s after it
was called, so the pre-build reap's delayed kill also killed the slow build that started after it,
and the SIGTERM-during-the-build case never ran. 2fe629b made the fake read the pids when called, as
`kill -1` does, and `fgmake-2` (run 26326) then failed as required.

**Friction found.** Subaya: `suya hw run --script-source repo` runs the script at the build's
commit, so a bench script newer than the image can't run against it; `fetch-run.sh` works around
that by passing the script text (subaya-platform #1200, commented). Host-lane runs record only the
source hash, not the commit (subaya-platform #1215, filed). One submit (the first `reap` mutation)
got a 502 and was retried as 26241 after the run list showed no run at that commit.

What isn't proven here: ML-KEM through the driver on the card (6.D), and the root cause of the
all-ones BAR0 after vfio-pci's release (a finding for ss 9, `docs/hw/runs/hw-339-356.md`).

## ss 6.D results

Plan 1779 (design 1765): ML-KEM-768 through the Linux driver. **A user program's keygen, encaps and
decaps now go through libslotshield, our driver and the engine on the card, and come back right.** The
bench record, with every capture's sha256, is
[`docs/hw/runs/hw-532-563.md`](../docs/hw/runs/hw-532-563.md).

The bench runs (Subaya hardware runs on bc2, build 1050, nobody at the bench):

| Bench run | What | Commit | Result |
|---|---|---|---|
| 533, 545 | `build` (Task 11) | 752bc01, 7160c6d | pass |
| 543 | `info` (Task 11) | 752bc01 | **fail** `detail=info_fields`: the script expected the loopback image. Fixed by the new mode `einfo`; the card and the driver were right |
| 547, 549, 563 | `einfo`: interrupts, poll, and interrupts again at the end (Tasks 11, 19) | 7160c6d | pass |
| 551 | every NIST case (Task 12) | 7160c6d | pass, `cases=167 checks=295 errors=0`, one interrupt per job |
| 553 | 100,000 random chains in 8 processes (Task 13) | 7160c6d | pass, `errors=0` |
| 555 | every engine status (Task 14) | 7160c6d | pass, `checks=12 errors=0` |
| 557 | rate and latency (Task 15) | 7160c6d | pass, figures below |
| 559, 561 | 100 killed clients and 10,000 resets with jobs in flight, interrupts and poll (Task 19) | 7160c6d | pass, `errors=0` in both; 372 and 382 resets cut an answer in half |

**One engine at 100 MHz, encaps, measured:**

| | Interrupts | Poll |
|---|---|---|
| Rate | 7,819/s | 7,799/s |
| Latency p50, p99 | 139.3 µs, 234.5 µs | 147.7 µs, 149.9 µs |
| Added to the engine's 118.3 µs, one job at a time | 21.0 µs | 29.4 µs |
| Added per job at full load | 9.6 µs | 10.0 µs |

- About 8.2 µs of the full-load figure is the engine's own handling of its words. The driver and PCIe
  add about 1.5 and 1.8 µs.
- **This doesn't meet the contest's targets, and one engine can't.** An equal mix comes to about 7,400
  ops/s (calculated) against 100,000. A decaps needs 167 µs in the engine alone, against 150. ss 7 owns
  both; its inputs, and the unexplained p99 with interrupts, are in the record.

The host checks (`ci/run`, Subaya's host lane). Each mutation is a commit of its own on an
`evidence/ss-6d-mut-*` tag, never merged. The branch's own commits stay reachable from
`evidence/ss-6d`. The runs are in the order of the work, not of their numbers:

| Check | Run | Commit | Log sha256 | Result |
|---|---|---|---|---|
| `sw-build` (Task 1, red) | 26423 | ce65f1f | `2ed4b12c9677963123739c3fb2d0fa0edea881ca94a36d0bafd096aa7e5122f8` | fail, as expected (red) |
| `sw-build` (Task 2) | 26424 | aad164c | `a2aad4513a5b794d68c6fdc83572802943882e2d9b29a11a565f8c04affd01df` | pass |
| `sw-build` (Task 3) | 26425 | df2ee9d | `12cef8885622b4056374394e4b5b0494eda1bbaa351e07b67501460257aa5b31` | pass |
| `sw-build` (Task 4, red) | 26426 | dc5b868 | `0f513cce5a18507e22b651f0d3ed56d06f430e5c417735a162767a04c18128aa` | fail, as expected (red) |
| `sw-build` (Task 5) | 26427 | ac833ab | `aa02cc3c2f0890eae41833bbab707b52af81759653a5593e21dad744f68829f5` | pass |
| mutation `badop`: the fake engine answers a bad op as a bad header (`evidence/ss-6d-mut-badop`) | 26428 | 3f9168d | `b38bb80a6c3c3376ebe61ec9f37697d08ea00bb0f5c2d174b11573f758ece264` | fail, as required |
| mutation `image`: the script no longer checks which image is on the card (`evidence/ss-6d-mut-image`) | 26429 | aa45a4a | `c483c231e885855b1d82115f7a618199ccc39a57470461a058c55c19a7fcd734` | fail, as required |
| `sw-build` (Task 7) | 26430 | ac833ab | `744c829cb6805314f8589354fd09271ef7dc7eb9cfacd76906efebe76da2307c` | pass |
| `reuse-lint` (Task 7) | 26431 | ac833ab | `9c11addcdb86f7e8990f3846ba15b2938e353d2f196090e45822d9bae9e02be6` | pass |
| `drv-build` (Task 7) | 26432 | ac833ab | `32c24d352e064ac0a71e130bba5a1dabf193dfba5bd7281754c0ebdeaf7f846d` | pass |
| `sw-build` (Task 18, red) | 30809 | c701b37 | `9d1ff289fd4b9ebc210e6a506d60935c6779157c9bae99f6d87544fcf6ef197e` | fail, as expected (red) |
| mutation `noreset`: the debug reset does nothing (`evidence/ss-6d-mut-noreset`) | 30807 | 30a2452 | `c7f8be3595e5f88332998ed02f053bdb7e8ba950625631e841a7df691cbb0906` | fail, as required |
| mutation `nogen`: the ring core accepts an answer from before the reset (`evidence/ss-6d-mut-nogen`) | 30808 | 3a5d0bd | `0d36f716bea083da8e7b000fff0930015ec14d03432de6dbc5cd4989d23060d3` | fail, as required |
| `drv-build` (Task 18) | 30805 | 30a2452 | `0457c48c5ba5c8c0d7ccf75ebff1c34196e3af7cc619630d097fce0e78319dde` | fail: a missing include in `ss_cdev.c`, the same file as in c2c041c; fixed in cf8c371 |
| `sw-build` (Task 18) | 30810 | c2c041c | `72a5fa5141d36ea55842b188991652328c6347ad13484b8e478c016b8b5e9ff3` | pass |
| `drv-build` (Task 18) | 30816 | cf8c371 | `b57a2236c0152415b3a76d28a6b8aebec4f3becafcce5241efb0ab8f0309b807` | fail: checkpatch, a long line; fixed in f841c76 |
| `sw-build` (Task 18) | 30817 | cf8c371 | `cfe7547851880accb07b4a5b3a103f2680dd28c846f607553481d79280c03a2c` | pass |
| `bench-build` (Task 18) | 30818 | cf8c371 | `04676ed8144b0e9289344f4ef6361abbe86eae209380b7f327963b0984f5b131` | pass |
| `reuse-lint` (Task 18) | 30819 | cf8c371 | `860f4e2e3e22f8c84385e7703f43d6dd5efde8093e9def12dcad9ad3f5a2e48b` | pass |
| `sw-build` (Task 18) | 30837 | f841c76 | `4032b20862fe174273355b103c7894219875a87a9084234ece29b9255d17976d` | pass |
| `drv-build` (Task 18) | 30838 | f841c76 | `2df52fd47a354e3d65f22847bad1fc4cddd9d3bdd88b1f092219b72063ad76da` | pass |
| `bench-build` (Task 18) | 30835 | f841c76 | `9fadfba798b66c2e6035530d1be20a48c39132f3c82f5fb57081d8df08c0e379` | pass |
| `reuse-lint` (Task 18) | 30836 | f841c76 | `2b61951fc129f0bfb9d82fcd3a877ee50adbe8c301fca4ab132d5234292a064c` | pass |
| `sw-build` (Task 20, red) | 30911 | ff2c856 | `decab928508431ab1c27faa69a41ac8faa7018c9159a1573bfd18a4ca30bf3c1` | fail, as expected (red) |
| mutation `dmalate`: the card's DMA ends after the wipe (`evidence/ss-6d-mut-dmalate`) | 30912 | b449fff | `9e949e28670438d2ea7c040fee33aff56379418901bcd7304dc8a86ed886df29` | fail, as required |
| `sw-build` (Task 20) | 30910 | fc7847e | `7f793b221a2d3c84e2eb3ecf9f2388250468406bd4f4b46bf29391a4fc98b9df` | pass |
| `drv-build` (Task 20) | 30907 | fc7847e | `001aa30f8655dc37e6b0a51ea852c1c5775617bf1b76ec41a19187b534f453d8` | fail: checkpatch, long lines |
| `bench-build` (Task 20) | 30909 | fc7847e | `5f2e189b04ba2f0d53ee885a935ffe5d9018c52764f36dd5f0a2bb2611da1161` | pass |
| `reuse-lint` (Task 20) | 30908 | fc7847e | `cc7f73964944d8e434eb580d87c18d82e381a09375f222db040c3b722857bdbd` | pass |
| `sw-build` (Task 20) | 30919 | f0a26ae | `cbcd525a99d73b64856a39245ccabcb3e634f3ffe53da2e5e1578ac67193a742` | pass |
| `drv-build` (Task 20) | 30918 | f0a26ae | `f961cf58cb47fb068453dd182a36ff7c35e489a9a7c064f00cc40c92fa757697` | fail: checkpatch, long lines; fixed in 6a4e711 |
| `bench-build` (Task 20) | 30916 | f0a26ae | `7e65e49a2f4f77ea6e78f40afbf570e9fae022fd2487a4e8656f8375a9fbbc38` | pass |
| `reuse-lint` (Task 20) | 30917 | f0a26ae | `0fcdbf9fd785d9967a5aba0f0931e14047596dddc377768741628d055b18f3c8` | pass |
| `sw-build` (Task 20) | 30961 | 6a4e711 | `75bf46f7398fc286c32cfdc72d9a9d365056f2dd3f326c275e97a219fb2d7588` | pass |
| `drv-build` (Task 20) | 30960 | 6a4e711 | `f986be415c1aa59756db51f19f9bfcc2f81143b92ffb6bdaed536e9c07d498fd` | pass |
| `bench-build` (Task 20) | 30959 | 6a4e711 | `3171a9b5766b6472dc59b66526f911ec4a5bf6d29afa8192fa63653b35256cf2` | pass |
| `reuse-lint` (Task 20) | 30958 | 6a4e711 | `94ad3bb1c08e7507f2b40b5b2a72841b64dd94881745e3697e5d92b2b2c521c5` | pass |
| `sw-build` (Task 20, the next load, red) | 30978 | 4467be2 | `15e95c38048724092c2d4049ee73c83622ff314df42ec5215a7dc077ef816bd2` | fail, as expected (red) |
| mutation `dmaearly`: bus mastering on before the soft reset (`evidence/ss-6d-mut-dmaearly`) | 30980 | 9e308e2 | `2c1a77d3403e7fe16da939a0c517d1efc246ec40e0e6e3f98ac300d159a50d06` | fail, as required |
| `sw-build` (Task 20, the next load) | 30982 | cb75b33 | `9b552441a8d8f9643f4a6f855858a6fe181abc8a60629fe727573dfbccee2b34` | pass |
| `drv-build` (Task 20, the next load) | 30979 | cb75b33 | `6d2a95ddd9c68c57a398f4f43ac830c429ef6ab8de60618cc7772dc07d30098d` | pass |
| `bench-build` (Task 20, the next load) | 30977 | cb75b33 | `9145ae86a4c5e1b742ed9bbddebfcac2ccca8415cda63312c9bf26e7a63d9bd3` | pass |
| `reuse-lint` (Task 20, the next load) | 30981 | cb75b33 | `d4242d565f9512188ca4c77184e53bbe1d5c6fc6239c446654f84a24d4ff1061` | pass |
| `sw-build` (Task 20, review: the script, red) | 31026 | 8df455a | `327954f2d960921875e52515e8e029add004d33f4f107f6164e2b6171105c087` | fail, as expected (red) |
| `sw-build` (Task 20, review: the ring core, red) | 31027 | e6b839a | `f8dc8e84831c27e8b3efd423c7b87366dcce7415909bbfc180fa59c18c473766` | fail, as expected (red) |
| `sw-build` (Task 20, review) | 31021 | f90bf8e | `2ffb885d7364e90b95d877eb5977c9d256ac73d86fbdbd8c9b17ebe8a963c6f9` | pass |
| `drv-build` (Task 20, review) | 31024 | f90bf8e | `69759b5fc7fa7412a18a7aae303cc51cdd5ce6cbdc0fb6575d20071c611163d6` | fail: the new check for debug handlers counted wrongly; fixed in 8a25498 |
| `bench-build` (Task 20, review) | 31025 | f90bf8e | `9d16dd76c426bddedb681f5aa759b5a528e28104576e6216d3f1626e28d4251a` | pass |
| `reuse-lint` (Task 20, review) | 31022 | f90bf8e | `a61f5b53c0456dac1a7b6b44d36c1ccfe1f3bff1b51667b7d942f660c82292f1` | pass |
| mutation `dbgsym`: a debug handler in the release build (`evidence/ss-6d-mut-dbgsym`) | 31023 | 00b5f46 | `726412bca2ca467c34ea31485c9688d6c15d7fb58aeb3cba033a96e095cf204b` | fail, as required |
| `sw-build` (Task 20, review) | 31030 | 8a25498 | `270cae22f7b2fd961d1ddeeb138e429be516d74da1512a179541a995754d72bb` | pass |
| `drv-build` (Task 20, review) | 31028 | 8a25498 | `71717c62c98b2f4ae9e44de3957cc02062b305f0751c80d12099520ae096e89b` | pass |
| `bench-build` (Task 20, review) | 31031 | 8a25498 | `e55dce07c2b1333fe2ebd845f3d6547b2d15a11123a0b8d1d7d3c879498c5223` | pass |
| `reuse-lint` (Task 20, review) | 31029 | 8a25498 | `d9918dc1e6906cd37e790ee5fa0816177114b9ba564b86c928e5d5ab3be00f25` | pass |
| mutation `dbgsym-2`: the same against the corrected check (`evidence/ss-6d-mut-dbgsym-2`) | 31032 | 8087812 | `f0ea1010ac964235a5d063cef8c577d346657571b00a06fdd304c60b7094aa9a` | fail, as required |
| `sw-build` (Task 20, review) | 31038 | b369355 | `1df2f2100df897c72a4fc72f23a8afa89e32374db62b42e1bd96c58c7903260a` | pass |
| `drv-build` (Task 20, review) | 31039 | b369355 | `d0cc063e9f361cabad5622bcb00b25b21a4b257e05add45c7c8b415689bcf848` | pass |
| `bench-build` (Task 20, review) | 31036 | b369355 | `3b42f696b657954747d07a74803d77d021368e90adba607e8861e48ca132a6ef` | pass |
| `reuse-lint` (Task 20, review) | 31037 | b369355 | `1077cc207985db364419e6ee3e3ec10d574e1e5e7667353b3657e0459b569e5e` | pass |
| `sw-build` (Task 20, a comment) | 31044 | edbb43e | `bf932fad76b45c87b8eb033a4caf0294381149c90d68daf058057442f26749c3` | pass |
| `drv-build` (Task 20, a comment) | 31045 | edbb43e | `baad8965481b5b27b8e658919b6375cc9b68730013edc932ce0cf339dc18ee19` | pass |
| `bench-build` (Task 20, a comment) | 31042 | edbb43e | `71b472cf2bcc241de834d5e5f1ab8219cfc01624548931e99aed339f649681f7` | pass |
| `reuse-lint` (Task 20, a comment) | 31043 | edbb43e | `4366bb195ca4c1fd80a834b4a1f94a209b449375473245024300bd07f38bc395` | pass |
| `sw-build` (Task 20, a probe line per bind, red) | 31050 | 5e9bb90 | `69373872b1c477a4d705c42264ac86f075e185b9e940397c147693acc11c359b` | fail, as expected (red) |
| `sw-build` (Task 20, a probe line per bind) | 31049 | 7f2120a | `e6f1673ae16bd8ae01a3b434a77343059f1010909efd79ed80ed79ee56192acf` | pass |
| `drv-build` (Task 20, a probe line per bind) | 31046 | 7f2120a | `7060e0b6ea1171bcac0ee3f27d8aa9997f36359bfff221b338c7371291188c94` | pass |
| `bench-build` (Task 20, a probe line per bind) | 31048 | 7f2120a | `91b5bf9deb95c1454b165b20e04a37f08f0b29b5868bce3c662eb397b1f83376` | pass |
| `reuse-lint` (Task 20, a probe line per bind) | 31047 | 7f2120a | `fabca72f79ca69ecf09122ad51dfe6f4e24af5bddcf7298fd38975f2ea6c9a0f` | pass |
| `sw-build` (main merged, PR #86) | 31474 | 7ab4067 | `14a9149bf1620be3d3b6c51cd1b50946aedc352dab1414ad22c7af3212c5f481` | pass |
| `drv-build` (main merged, PR #86) | 31471 | 7ab4067 | `473257f38dfed763c13fb9b2a5c4b6b041517e56bf82f1ea537b6d224b8c4a27` | pass |
| `bench-build` (main merged, PR #86) | 31470 | 7ab4067 | `72006cfa810ee7f0c978f3c1176b90954791271456668876b911346284d45fff` | pass |
| `reuse-lint` (main merged, PR #86) | 31469 | 7ab4067 | `7d74b89d9048d8e300ce1f3f5e78145aa3f7609425c319d327af67fbceeb6aa9` | pass |
| `sw-build` (main merged, PR #84) | 32081 | a7daf9b | `05aac43b28e37d79aa78bb021aa7bf063946004651734465d443ac75000c3ed9` | pass |
| `drv-build` (main merged, PR #84) | 32079 | a7daf9b | `0f1fc37e4ab0e5c06098d50011c927588df8b1aacc81e65a461688bd8d371789` | pass |
| `bench-build` (main merged, PR #84) | 32082 | a7daf9b | `38521346f8fea7c328e46b1712f621d92c2103cfa5c01197c1533c0fc0257bf7` | pass |
| `reuse-lint` (main merged, PR #84) | 32080 | a7daf9b | `e617efaa0c75695bf75ced8571a422801c0289e756ce619bb5c8c575980f3f7e` | pass |
| `sw-build` (Task 21, red) | 32704 | 1be2882 | `2fea43dede7f859777a6e7f1006165123a2ba86f7fdc31e202599de11f6bcf1e` | fail, as expected (red) |
| `sw-build` (Task 21, PR #87 merged) | 32723 | 752bc01 | `778a41b0f56a3cdcd1701417be50d5e279104ce2de521e5d5410c5cbc00f1009` | pass |
| `drv-build` (Task 21, PR #87 merged) | 32721 | 752bc01 | `f6952d1c6ceb0c5c249744bfa93a9cc56eeb1da9183070528a449645f7178abe` | pass |
| `bench-build` (Task 21, PR #87 merged) | 32722 | 752bc01 | `ae39bacb43e9e0a7a77ee66bbe86d61afbcab4120c40ab2fa17541298d3e4d46` | pass |
| `reuse-lint` (Task 21, PR #87 merged) | 32720 | 752bc01 | `9ac44cc7aea2205a2bdcb4665438d0ea107ff08351cf31f501fac506d1a6c19c` | pass |
| `sw-build` (Task 11, red) | 33494 | 8a44f95 | `3c2625710f392edb5105f3f4a9bae14ba1863f5372299366e34ab26bddcf1af6` | fail, as expected (red) |
| `sw-build` (Task 11, `einfo`) | 33500 | 7160c6d | `45305bbaf5c9fc8cb6833b8daa8df1f2985ced359aec408b90a5508fc8de2038` | pass |
| `drv-build` (Task 11, `einfo`) | 33498 | 7160c6d | `73d7dca55b2302e7f32b81bd990bf826cea60c51ca0e633a4728eab1819c6c21` | pass |
| `bench-build` (Task 11, `einfo`) | 33497 | 7160c6d | `18a753ff69c01af504fc5408ff353771a6ab3bd261d49d804798a0e15948c532` | pass |
| `reuse-lint` (Task 11, `einfo`) | 33499 | 7160c6d | `3a9c391920b7d2ce0cdd202e88e6e234de646f8b940c65eacfb9ca5511cb50f7` | pass |

**What the mutations say.** All seven fail the check written for them. `dbgsym` ran twice, because the
check it tests was corrected in between. The tag `evidence/ss-6d-mut-dmaearly` doesn't name its run: it
is 30980.

**Friction found.**
- Subaya refuses a script step over 4,096 characters, and the guard and the driver's bootstrap are
  longer together. `fetch-run.sh` therefore takes the guard from the commit it fetches.
- Subaya's console folds repeated lines ("the last 1 line(s) repeated 5 more times"), so counts must
  come from the captures.

**What isn't proven here:** the OpenSSL provider, `getrandom()` seeding and TLS are ss 8's. Final
throughput, power and energy per handshake are ss 9's. A card that doesn't come back from its reset has
never been seen, only modelled: `sw/driver/README.md`, "Known limits".

## ss 7.A results: how full and how fast a cluster gets

**Nine and ten of today's engines, filling 75% and 84% of the device, both meet a 125 MHz constraint, so ss 7 goes on with eight engines at 100 MHz and the 125 MHz option stays open.** The 100,000 ops/s claim still stands, by calculation: this shows room and clock for the cluster, not its throughput.

Design 1828, "The first experiment"; plan 1832. The probe is `fpga/cluster-probe/`: N copies of today's ML-KEM engine behind a throwaway splitter in the real PCIe shell. **No probe is a timing pass, and none is ever programmed.**

**The bench and its negative.** The probe only means something if its engines work, so three of them behind the splitter are checked against the golden model:

| Job | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|
| `cluster-probe-tb` | sim 33861 | 926c18a | pass, `checks=6 errors=0` | `f4b6041ca4815f9de41ee2fc431e3308e3233b72167a3e6947e6f936dbbbff3f` |
| `neg-cluster-probe-flip` | sim 33863 | 926c18a | red as designed: 12 of 1812 answer words are wrong | `78d9d7955833fdd8695a01bf46db882751a5bc1673e5785749660886a75b48e8` |
| `cluster-probe-tb`, untraced (96 s instead of 631 s) | sim 33884 | 0419aba | pass, `checks=6 errors=0` | `bc6223ee9cbbbb9d778fc461585dec954d3714e7d2fd36ed10328fc14243da8d` |

All on RyuSim 2.4.3-88c1df4.

**Libero builds:**

| Build | Job | Commit | Engines | Result | Time | Log sha256 |
|---|---|---|---|---|---|---|
| 1061 | `cluster-probe-synth` | 0419aba | 9 | **none, our mistake:** `timeout` refused the limit "3h30m", so Libero never started | 1 s | none: Subaya's stored log lacks its last line (subaya-platform #1246) |
| 1062 | `cluster-probe-synth` | bced3c8 | 9 | synthesis only: 224,730 4LUT (75.0%), 87,169 flops (29.1%) | 14 min 50 s | `3520660549cd6f7bde9a064ab993979394ad26203d0a14af558f45904a67786a` |
| 1065 (build 1) | `cluster-probe-9` | ef197b7 | 9 | **measured, timing met at 8.0 ns (a lower bound):** worst slack 0.780 ns, Fmax at least 138.5 MHz; the same netlist cells as 1062; no unconstrained path; hold met by 0.020 ns | 1 h 49 min | `f05b9f85ff7b2c8c05fd7fb4e938129700f56b38552f4e43f0f30e25aab8c484` |
| 1069 (build 2) | `cluster-probe-10` | 1f06f1e | 10 | **measured, timing met at 8.0 ns (a lower bound):** worst slack 0.706 ns, Fmax at least 137.1 MHz; 252,265 4LUT (84.2%), 96,233 flops (32.1%); no unconstrained path; hold met by 0.044 ns | 2 h 11 min | `71b1781a2864161adcf914e7a8fb0807faa0b974459a00b44d9fd61d6546650d` |

All on Libero SoC 2026.1, `cox-fpga-1`. Two of the four allowed place-and-route builds were used. The register before Keccak wasn't tried, because no probe needed it (recommendation 6).

**What build 1062 shows:**
- **All nine engines are there and identical:** 21,912 LUT, 6,718 flops, 46 Math, 4 LSRAM and 52 uSRAM each. Everything else (shell, DMA, splitter) is 5,414 LUT and 4,675 flops. In build 1049's image, at 10 ns, the engine had 21,524 LUT.
- **The engine count sets the area.** With the RAM and Math blocks' interface LUTs, one engine is 24,336 4LUT. Scaled from there (calculated): ten engines 249k (83%), eight 200k (67%), seven 176k (59%). The design had estimated 73% for nine and 81% for ten.
- **Synplify aimed at 8.0 ns:** `clk_axi_100m` has a period of 8.000 ns (125.0 MHz) in its clock list and in its timing table. So the Fmax won't come out low just because synthesis aimed at 10 ns.
- **Disk:** 16 GB free throughout; `libero_prj` came to 172 MB. Place and route wasn't part of this run.

**What build 1065 shows:**
- **A device 75% full places and routes, and nine engines meet 125 MHz.** Fmax is a lower bound, because Libero stops improving a path once it meets the constraint. It isn't comparable with the one-engine image's 128 MHz, which was built at 10 ns.
- **Which Fmax we quote:** 138.5 MHz, which is 1 / (8.000 − 0.780 ns). Libero's report gives the same path a "Minimum Period" of 7.085 ns, or 141.1 MHz. The two differ by the 0.135 ns of clock jitter: the slack includes it, and Libero's own note says its frequency estimate doesn't. A real clock has jitter, so we quote the lower figure for every probe.
- **The limit is inside an engine, not in the splitter or the shell.** The worst path runs from the output buffer's LSRAM into the codec (`u_words/u_obuf` to `u_cod/acc_sec_q`). Of the 100 worst register paths (slack 0.780 to 1.231 ns), 24 are of that kind, 4 run from the input buffer into the codec (from 1.208 ns), 52 are within the sequencer, and 6 run from `SsMlkemHashIo` into the Keccak state, the one-engine image's worst path (from 0.858 ns, the fourth worst here). Another 13 are in the DMA's answer length queue (`u_c2h`, from 0.959 ns). They are spread over engines 0, 1, 3, 5, 6 and 8.
- **Time:** synthesis 12 min, place and route 64 min, timing 14 min, the extra reports 19 min.
- **Disk:** `libero_prj` peaked at 522 MB in the step figures, and 15 GB stayed free.
- **Power:** Libero's estimate is 1,501 mW. It isn't a measurement: see recommendation 3.

**What build 1069 shows:**
- **All ten engines are there and identical:** 22,199 LUT, 6,682 flops, 46 Math, 4 LSRAM and 52 uSRAM each. That is 287 LUT more per engine than with nine; Synplify maps each design a little differently.
- **The worst path is in the splitter,** from the input register of engine 4 to the splitter's own input register (0.706 ns). It is a ready signal that crosses the chip, and 7.D's movers will have one like it. The next worst are inside engines (from 0.926 ns) and in the DMA's read side, `u_h2c` (from 1.000 ns, 30 of the 100 worst paths). **So no single unit holds the clock back.**
- **PCIe paths:** full-cycle again; the smallest slack in or out is 1.463 ns.
- **Time and disk:** synthesis 32 min, place and route 68 min, timing 11 min, extra reports 20 min. `libero_prj` peaked at 578 MB, and 14 GB stayed free.
- **Power:** 1,597 mW in Libero's estimate, under the same assumptions as for nine engines.

**Settled: Libero gives paths out of the PCIe block a full cycle.** Synplify has the block's outputs change on the falling clock edge, so it gives them half. Its worst path in build 1062, `S_RID[0]` to `S_RREADY` through the DMA's mux, missed 4.0 ns by 3.115 ns. In build 1065's `pcie.rpt`, Libero starts the same path on the rising edge at 0.000 and ends it at 8.000, with 2.158 ns to spare. The ten worst paths out of the block and the ten worst into it are all full-cycle; the smallest slack is 1.926 ns. So the shell doesn't limit the clock at 125 MHz. Libero's timing decides, because it knows the placed and routed delays; we haven't found out why Synplify's model of the block differs. The cost is only that Synplify may work on paths that don't need it.

**The design's outcome table, filled in:**

| Cluster Fmax at 73–81% full | Measured | Holds |
|---|---|---|
| **125 MHz or more: go on as designed, and the 125 MHz option stays open** | at least 138.5 MHz at 75%, at least 137.1 MHz at 84% | **yes** |
| 105–125 MHz, or the rows with fewer engines | | no |

Both results are far more than the 3 MHz margin above the line (that margin is our judgement, not a measured variation). Each engine count had one build.

**Recommendation for 7.B to 7.E**

**1. Eight engines.** They must fit, and more must be worth having.

*Do they fit?* The overlapped engine will be larger than today's, so ten of today's engines don't mean that ten of the new ones fit. The largest design we have measured is 252,265 4LUT. Less 7,000 for the real shell, dispatcher and DMA changes (estimated), that leaves:

| Engines | Largest 4LUT count per engine | The overlapped engine is estimated at 27,000–29,000 |
|---|---|---|
| **8** | **30,658** | fits, with 1,700 to 3,700 to spare |
| 9 | 27,251 | fits only at the bottom of the estimate |
| 10 | 24,526 | doesn't fit |

**So 30,658 4LUT is 7.B's limit per engine.** Above it, eight engines are outside what 7.A has shown.

*Are more worth having?* Jobs a second for the equal mix. The engine figures are calculated, with the design's 10% allowance (6,721 cycles a job):

| Engines, clock | Engines can do | Driver: 106,337 measured today, at least 150,000 required of 7.C | DMA: 119,582 measured today, about 228,000 calculated after 7.C | PCIe payload: about 253,000, from 404 MB/s measured | Binds first, if 7.C just makes its bar |
|---|---|---|---|---|---|
| **8, 100 MHz** | **119,000** | above, after 7.C | above | above | **the engines** |
| 8, 125 MHz | 148,800 | just above | above | above | the engines, with the driver 1% behind |
| 9, 125 MHz | 167,400 | **below** | above | above | **the driver**, at 150,000 |
| 10, 125 MHz | 186,000 | **below** | above | above | **the driver**, at 150,000 |

- **With today's driver and DMA, the driver binds in every row,** at 106,337. So 7.C matters more than a ninth engine.
- **Eight engines at 125 MHz already use up the 150,000.** Beyond that point, engines add power and no throughput, and joules per handshake is our headline. A ninth engine at 100 MHz (133,900) gives less than the faster clock does.
- **When to look again:** only if 7.C measures well over 150,000 jobs/s **and** 7.B's engine is 27,251 4LUT or less.
- **Not fewer than eight:** seven give 104,000 at 100 MHz, 4% above the claim.

**2. 7.B aims at 125 MHz, and 100 MHz is the fallback.** Aiming high keeps the option real and costs nothing if it is missed: the claim holds at 100 MHz with eight engines. The probes make 125 MHz plausible, not certain, because they have a splitter instead of a scheduler, today's DMA, and today's engine. We fall back to 100 MHz when one of these happens:
- 7.B's engine alone comes out under **144 MHz** (125 plus 15%). A full device closes slower than one engine by itself. The 15% is a judgement: our probes give only lower bounds, so they don't show how much is lost.
- Reaching it would push 7.B's engine past the 10% cycle allowance. Registers that cost cycles give back what the clock wins.
- 7.D's image, with the real dispatcher and DMA, misses 8.0 ns. That image decides, whatever the probes showed.

As in the design, the card runs at 125 MHz only if the kit's measured margin at 100 MHz is under 15%.

**3. Joules: the tool's power report can't settle anything here.**
- **What it is:** an estimate for a typical chip at 25 °C. It had no activity from a simulation. It assumes that every register output toggles on 12.5% of the clock cycles, in every engine alike, at the 125 MHz target.
- **What we can say:** under that same assumption, ten engines come out above nine. That is no surprise.
- **What we can't say:** the power of a working or an idle card, energy per operation or per handshake, or whether eight engines or 125 MHz is the better choice for energy. Real activity depends on the data and on how busy each unit is, and overlapping the units changes exactly that. **No energy figure is derived from it.** ss 9 measures the card.

**4. Twelve slots,** not ten. Ten was the fallback for a shortage of area, and there is none.

**5. One private Keccak core per engine.** The condition for sharing, that 7.A shows we need the area, isn't met.

**6. The register before Keccak: 7.B doesn't add it up front, because neither probe needed it.** The design had it as "do it", to buy timing margin.
- **Where the path limits the clock today:** it is the worst path of an engine alone (build 1018, 175 MHz) and of the one-engine image on the kit (build 1050, 2.209 ns to spare at 10 ns). With nine engines it is the fourth worst, with 0.858 ns to spare at 8.0 ns. With ten it isn't among the 100 worst.
- **When 7.B adds it:** if its own engine build comes out under 144 MHz with this path among the worst. That can happen, because overlap puts new muxes near it.
- **What it would cost:** design 1828 first estimated about 30 cycles a job. The version written out later, in plan 1832's Task 8, is designed to cost none, and a small handshake model agreed. **Neither has been simulated in RTL,** so cost isn't a reason for leaving it out. For Task 8's version `job_cycles` must still equal the C model: a changed count is a bug in it, not a price to accept. It needs the full KAT-green run.

**What this doesn't show:**
- **The scheduler and arbitration.** The probe hands out packets in turn. The real dispatcher picks a free engine, keeps a job table and handles faults and per-engine resets.
- **The wider routing of the real data paths:** the second input and output banks, the overlapped engine's slot muxes, and the DMA's extra reads in flight. Extra engines stand in for that area, not for its wires. 7.B measures the engine's own worst path.
- **A build that is programmed and run.** Neither probe has been on the kit, and neither will be. Only 7.D's image can show that timing is met, and 7.E that it works. **These two builds are not a timing pass and must not be cited as one.**
- **How the result varies.** Place and route gives a different result each time, and we ran each size once.
- **Power and throughput.** ss 9 and 7.E measure those on the card.

## ss 7.B results: the overlapped engine

**The engine now takes a new job every 5,877 cycles on average, for an equal mix of keygen, encaps and decaps, and every answer is still right.** All 167 NIST ML-KEM-768 cases pass with jobs overlapping, in the engine's own bench and through the real DMA. The engine alone reaches 183.9 MHz and takes 28,101 4LUT. All three gates pass, at the first build.

Design 1828, "One engine: overlap"; plan 1846. How it works: `rtl/mlkem/README.md`, "How the overlap works". Everything here is simulation and Libero: **the new engine hasn't been on the kit.** The card still holds build 1050, with the old engine, and `sw/bench/README.md` says which tools fit it.

**The gates:**

| Gate | Limit | Result | Where |
|---|---|---|---|
| Mean cycles from one job to the next, equal mix, back to back | at most 6,721 | **5,877** | `mlkem-uvm-rate`, on the RTL; the generator's model says 5,876 |
| Area, 4LUT with the RAM and Math blocks' interface logic | at most 30,658 | **28,101** (2,736 of them interface) | build 1070 |
| Clock, the engine alone | at least 144 MHz | **183.9 MHz** (worst slack −0.439 ns at 5.0 ns) | build 1070 |

**Cycles of one job** (`job_cycles`; the spread comes from the public ρ, not from secrets):

| Op | Before (build 1050, measured on the kit, run 557) | Now (the program model; the RTL matches it to the cycle) |
|---|---|---|
| keygen | 9,009 to 9,055 | 4,488 to 4,498 |
| encaps | 11,809 to 11,842 | 5,006 to 5,063 |
| decaps | 16,657 to 16,695 | 7,728 to 7,775 |

The ranges come from different sets of jobs, so compare the size, not the spread. A decaps would take 78 µs in the engine at 100 MHz (calculated), instead of 167 µs.

**What it means for the cluster (calculated, not measured):**
- Eight engines at 100 MHz could do 136,000 jobs/s, against the claim of 100,000. That is the engines' limit only. Today's driver (106,337 jobs/s measured) and DMA (119,582) come first until 7.C.
- Eight engines and 7.A's allowance of 7,000 4LUT for the rest come to about 232,000 4LUT, 77% of the device. 7.A placed and routed 84%.
- 183.9 MHz is above the 144 MHz that 7.A set for keeping the 125 MHz option, so 7.D can still aim at it.

**Build 1070's worst paths.** Of the 20 worst, 14 run from the NTT control's `inv_q` to the write address, enable or data of slot 5, and 6 from an input or output bank's LSRAM into the codec (`acc_sec_q`). The Keccak path that limited the old engine isn't among them. So the register before Keccak wasn't needed. If 7.D needs a faster engine, the first step is a register on the slots' write side, for a mean of 5,977 cycles (calculated in the plan).

**Runs.** All on RyuSim 2.4.3-88c1df4. The last RTL or bench change is 48f32d7; 4c68bed adds only a README. The host jobs at 453fc33 and 624ee81 use nothing that changed later.

| Job | What it shows | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|---|
| `mlkem-prog` | the generator's self-test (12 cases) and proof, every NIST case and 1,000 random chains in C, the framing errors, the cycle gate | host 35172 | 48f32d7 | pass | `ca3b48a83d23230bc53f4d77c6a0e6aeb60504ea0b8560b584173a4f949b9f39` |
| `mlkem-seq-model` | the sequencer alone: every start in its predicted cycle | sim 35177 | 48f32d7 | pass, `checks=1442 errors=0` | `431ea09e9f2fc1706a0fcc15bb7d39e19e89950fe96a30dc27cf0399b5bf209a` |
| `mlkem-seq-random` | the same with random unit times: the order holds whatever the times are | sim 35178 | 4c68bed | pass, `checks=1121 errors=0` | `54b14d19fa1a3423a2e4e6c8f8b4c835bc7529235507e10e92dc4d0874cfca2a` |
| `mlkem-top` | whole jobs, one at a time, no UVM | sim 35179 | 4c68bed | pass, `checks=29 errors=0` | `92c5460f8cb2b4d0d68e2d7b7d23d278330a762ae2e4b580393448aa3239da00` |
| `mlkem-top-overlap` | whole jobs, as fast as the engine takes them, no UVM | sim 35180 | 4c68bed | pass, `checks=29 errors=0` | `4aadadd4e167890ac590ff0d26771761252c07530bc38b4373de5b78bdc74746` |
| `mlkem-smoke` | the `pr` smoke | sim 35191 | 4c68bed | pass, `checks=91 errors=0` | `3c12717980b0dc32a1672f27c1ccbc37ab6fd4e39cd2051fd2559d1a7bcb1cc2` |
| `mlkem-uvm-nist-s0` | NIST cases, shard 1 of 4, the five ops interleaved | sim 35193 | 4c68bed | pass, `checks=487 errors=0` | `5b2f306acfecbff4c11fbac336ccb29ee21b46d6bf3f7ff4440e98dbbac6d9e0` |
| `mlkem-uvm-nist-s1` | NIST cases, shard 2 of 4, the five ops interleaved | sim 35192 | 4c68bed | pass, `checks=487 errors=0` | `96fd8477ae18dd687f2acd5ebb4f436d878b8e9ad593706e35a09e7a77c69bc7` |
| `mlkem-uvm-nist-s2` | NIST cases, shard 3 of 4, the five ops interleaved | sim 35194 | 4c68bed | pass, `checks=487 errors=0` | `0e46b7c1e2948d9ad12ffb99c2593721b39cb70c3a32003e09cd4a0fb7c2e0e1` |
| `mlkem-uvm-nist-s3` | NIST cases, shard 4 of 4, the five ops interleaved | sim 35196 | 4c68bed | pass, `checks=474 errors=0` | `22a4f26e4a32fd68a143b98e9135ef8dec3acacaa859ff7e342b0e2377b0ca04` |
| `mlkem-uvm-rand` | random chains with tampered ciphertexts | sim 35198 | 4c68bed | pass, `checks=84 errors=0` | `06ca3971816088c4f0798237aa7e9a96c03af9768f2e78e83b233540b39fede7` |
| `mlkem-uvm-errors` | bad packets among good jobs | sim 35199 | 4c68bed | pass, `checks=173 errors=0` | `0b3438354e8707b04d999ef2e2c1ed27107841da695c09f28c33ccf389d4f3a2` |
| `mlkem-uvm-pairs` | all 25 ordered pairs of ops, 4 rounds | sim 35200 | 4c68bed | pass, `checks=529 errors=0` | `d4be9d4ddf1db6ac8571b6579d4374ccda36f5d36beacec270bfd138c67af4c1` |
| `mlkem-uvm-rate` | **the cycle gate**: 24 jobs, mean 5,877 cycles a job | sim 35201 | 4c68bed | pass, `checks=141 errors=0` | `d8f8ce91e74b3b99bea29a2c648decd59c00392b4da6134033d13a5db3e25eb1` |
| `mlkem-uvm-resets-s0` | 16 soft resets aimed at 8 kinds of moment (what they hit: below) | sim 35144 | 48f32d7 | pass, `checks=205 errors=0` | `fe6f8cedce41b92d58307525f0ce2a13ba1fc08634d1d99ac9decc25c36e07f0` |
| `mlkem-uvm-resets-s1` | the same, another stretch of random jobs | sim 35143 | 48f32d7 | pass, `checks=205 errors=0` | `6d5c36f0a3858e0b6bfa9a05fd9222ae46dd4fc500f4a463a3dc173628cbed27` |
| `mlkem-uvm-ni` | two engines in lockstep, different secrets, overlapping neighbours | sim 35202 | 4c68bed | pass, `checks=111 errors=0` | `0df98f3d23454a56c7ffad4e26b0b7e88c27741f467ff124734b2b4be3ff65f2` |
| `mlkem-sys-smoke` | the engine behind the real DMA | sim 35154 | 48f32d7 | pass, `checks=14408 errors=0` | `ab245699b9fc15b7366cbf93ac1354b100ddd6c9a1c253176d0d9d4ff774a44e` |
| `mlkem-sys-reset` | resets there | sim 35155 | 48f32d7 | pass, `checks=9701 errors=0` | `cfe8f46d9776ee007d8f46360b6a4572a2d07683110c8bf95b9014cdfa62e8a3` |
| `mlkem-sys-nist-s0` | NIST cases through the rings, shard 1 of 4 | sim 35157 | 48f32d7 | pass, `checks=33598 errors=0` | `f5df94c8d74badaf1195e584644a427e1fd977a3155d359279162dfc8e5420fc` |
| `mlkem-sys-nist-s1` | NIST cases through the rings, shard 2 of 4 | sim 35156 | 48f32d7 | pass, `checks=32416 errors=0` | `07d2ce2b764b606332140877f0c424badc9d58ef4a8fc0db0655bd0c206f2fc9` |
| `mlkem-sys-nist-s2` | NIST cases through the rings, shard 3 of 4 | sim 35166 | 48f32d7 | pass, `checks=32416 errors=0` | `937c7798da57f1adc1d3076bd00bbfd0eb18761ae7754349800050288dc3e8b4` |
| `mlkem-sys-nist-s3` | NIST cases through the rings, shard 4 of 4 | sim 35167 | 48f32d7 | pass, `checks=31609 errors=0` | `f63b935cde3da73ce1fdbff90057b59a86f02d13db0f97b36d5936a8d21aa232` |
| `mlkem-ram-collide` | NIST shard with a read on the same edge as a write returning rubbish | sim 35169 | 48f32d7 | pass, `checks=487 errors=0` | `705627fd2403e58ce2627f39bbbb3a152f6e741608dbe2cb9dcbf5e771332211` |
| `mlkem-ram-next` | the same for uSRAM reads one cycle after a write | sim 35170 | 48f32d7 | pass, `checks=487 errors=0` | `18340cc224748850f84a9b7235f332bf6f871e47cd481b442efadc3456315cfc` |
| `mlkem-clr` | a soft reset with the engine's clear arriving late | sim 35185 | 4c68bed | pass, `checks=372 errors=0` | `8000399c1b6fcccd4e20d181056f1c64a8009fa12e9466d4b8ff87f2885323c9` |
| `mlkem-codec-encode` | unit bench | sim 35181 | 4c68bed | pass, `checks=963 errors=0` | `ef072d02700418f6aa582eaaddf323dd1cc0c16480e6ca4454c8f781ba997f9d` |
| `mlkem-codec-decode` | unit bench | sim 35182 | 4c68bed | pass, `checks=963 errors=0` | `f4f17c328bc26e41d6a1b43d6cfb6a7dd2321e4e895cd1e5ce6a4facbc3f462e` |
| `mlkem-codec-mod12` | unit bench | sim 35183 | 4c68bed | pass, `checks=3127 errors=0` | `7cee26b324e7830132df90ff2da74fabbe3a9a1d04fc302fd30fc6b4e4d2b94e` |
| `mlkem-cmp` | unit bench | sim 35184 | 4c68bed | pass, `checks=1786 errors=0` | `8b88f6cc769ab7a713ab3e360eb1a2397c2aa4c9d0d3373f4026cda818c17583` |
| `mlkem-ct-greps` | the four constant-time greps: only D1 and D2 | host 35174 | 48f32d7 | pass | `e7c8d0e2acfc03aeec1a33b52a1c0545f2d11738af9c97c1a32cf49ea9cda6aa` |
| `lint-sv` | svlint | lint 35171 | 48f32d7 | pass | `213f7ed5b0b066a4ddcaae561e1dafc3e673583139a16f014d1de8a20a17dfbb` |
| `bench-build` | the KAT tool on the new cycle counts | host 35123 | 453fc33 | pass | `8caa8e69a4f2ec88f65ff7614600ed8ea35d9638c192993ac78634153be807f2` |
| `sw-build` | the library, and the timing test's cycle prediction | host 35124 | 453fc33 | pass | `3363634b998276faa5cfae69345a19b22c2d6224d1a6bc606faedea23570b836` |
| `ct-harness` | the timing harness on the fake card | host 35122 | 453fc33 | pass | `0a6e62b53ddae08a4221117c39518db0ff56b0d32d6c1ee1b3b275f24b7c9727` |
| `prov-kat` | the OpenSSL provider on the fake card | host 35128 | 624ee81 | pass | `38e071903de941e74356a9c59679fca07f7a9c535cab00632ef24ac1b47c6eac` |
| `cluster-probe-tb` | 7.A's probe bench, with the new engine in it | sim 35175 | 48f32d7 | pass, `checks=6 errors=0` | `471fe612eb1e645f6a177d0b8700b2c1942f890c70d0c3dcbd3ae82db2c0afe6` |

**What the reset jobs hit.** Of the 32 resets, 31 came at the moment they were aimed at. The other, in shard 0, aimed at "computing while an input bank wipes" (place 3) and came after that moment had passed; the test asks for at least one hit per place in each shard. Five of the eight moments (places 1 to 4 and 7) require two or three activities at once, such as computing while an answer leaves: 20 resets were aimed at those, and 19 hit. The other three require only one: a request loading (place 0, never inside an overlap), the slots wiping (5) and computing (6). At places 5 and 6 something else may have been going on too, but the test doesn't record it, so we don't count those resets. After every one of the 32, the next two answers were right and on time.

**What the lockstep bench compares for keygen.** The two engines get the same `d` and a different `z`, because ρ comes from `d` and must be the same for both. So this bench shows that keygen's timing doesn't depend on `z`. That it doesn't depend on `d`, beyond the public ρ, rests on two other things: the RTL's construction (no data input at the sequencer, public addresses) and the exact time line, which predicts every answer's cycle from the op and ρ alone.

**The negatives,** each red for its own reason:

| Job | The fault put in | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|---|
| `neg-mlkem-prog` | a corrupted program | host 35173 | 48f32d7 | red as designed: `PROG_CHECK FAILED encaps c equals NIST` | `f350624fa5787e74bcef19812c21efea0c387ea164e01f9477bc4cfa06c241ef` |
| `neg-mlkem-uvm-mask` | one bit missing from a wait mask | sim 35203 | 4c68bed | red as designed: `OWNER rule 0` | `41dccc50e78d15fae2c7cc5db265b40b032dd09233eacc3a4bd4fb124c864d86` |
| `neg-mlkem-uvm-leaknext` | a secret of one job delays **the next** job | sim 35204 | 4c68bed | red as designed: `MLKEM_TIMELINE` | `aeeae94d53802c948cf507618635a5232059a6de824f438b2eaa20dd5ed3d664` |
| `neg-mlkem-ni-leak` | the same, seen by the lockstep pair | sim 35205 | 4c68bed | red as designed: `NONINTERFERENCE` | `8f659c07ddf0ca8eb20b4881039bf68d3c3509b4b86d1f36b9d1c31a480ef594` |
| `neg-mlkem-uvm-leak` | a secret delays its own job | sim 35151 | 48f32d7 | red as designed: `different latencies` | `808791d2c09406495c36f6d22655b66bf712d5129756bffd9209fcd6cbb92ad3` |
| `neg-mlkem-uvm-flip` | a corrupted answer | sim 35149 | 48f32d7 | red as designed: `KAT_MISMATCH` | `abc45cab5369b3faf839a281b25e608016183ee9510a626a2fcacf6bb2bf16e4` |
| `neg-mlkem-uvm-nowipe` | a missing wipe | sim 35150 | 48f32d7 | red as designed: `a job began with 0 of 1 owed wipes done` | `bd79b18d90d062f97f746924c470631bd630fe779daa4788fcaef11ed03a80ba` |
| `neg-mlkem-uvm-norole` | a blind ownership check | sim 35148 | 48f32d7 | red as designed: `the role checker watched the slot writes: 0 cycles` | `373829a6e2691910e7ec8c29ad31c5b439ea5b2bb3f5e7330b18cfadfab920bd` |
| `neg-mlkem-ni-norole` | a blind ownership check on the second engine | sim 35152 | 48f32d7 | red as designed: `twin B's role checker watched the slot writes: 0 cycles` | `570c538cadd5bcc51c855c9d1c44420399ba6f012c2b370f62cc13658b8d5b86` |
| `neg-mlkem-clr-nogate` | no reset gate | sim 35186 | 4c68bed | red as designed: `late 11: no beat is offered in the cycle after the clear` | `87fbd032b8572dc4f3732831209c3315b4e7044e4c37a0dc797e6052dca70b9e` |
| `neg-mlkem-sys-corrupt` | a request bit flipped in host memory | sim 35168 | 48f32d7 | red as designed: `KAT_WIRE` | `048b87960076a238aa25acc579fcb6d737e0e9bcfe5b10522345c2acb58c3991` |
| `neg-cluster-probe-flip` | a flipped answer bit in the probe | sim 35176 | 48f32d7 | red as designed: `answer words are wrong` | `4575aba5f1862474edc84eb970a99777be78bec9e9b63c930e5e4b03a22e793b` |

**Libero 2026.1, `cox-fpga-1`:**

| Build | Job | Commit | Result | Log sha256 |
|---|---|---|---|---|
| 1070 | `libero-mlkem-synth` | 6740e23 | red at the 5.0 ns target, as expected; both gates pass. 28,101 4LUT, 10,320 DFF, 46 Math, 8 LSRAM, 66 uSRAM (the old engine in the same wrapper: 24,079 4LUT, build 1018) | `c8cd999dccadee60aaa72d1eb49f476808cecc9ae6596bfba2fe76ccf9f60731` |
| 1071 | `mlkem-image-async` | 624ee81 | pass. `clr_trace.py`: `CLR_TRACE pass: 70 pins outside, all payload (2987 cleared flops)`; 66 uSRAMs, all in the seed file and the slots | `439a5e9732b8edbfb68ca6fecbfc59cbf188b59754aa09a07661ad09e70616b5` |
| **1073** | `mlkem-image` | 4c68bed | pass: timing **met** at 10 ns, worst slack 1.994 ns; hold met by 0.026 ns; no unconstrained path; the flow matches `build.tcl`. 31,515 4LUT (10.5%), 12,354 DFF, 46 Math, 14 LSRAM, 66 uSRAM. **Not programmed** | `4a9a21a339d46883ebfca97bb9b49bdfd957e603b55191be90f95ba8faa49077` |

**Build 1071's trace describes build 1073's image:** both have the fabric digest `103c45d122287680b2dd35b223191eb58d13f48ffe2e30ad777dbba0f044e47e`, and their setup reports differ only in the date. 1073's `.job` has the sha256 `0f502cb51e3a5561d05eadc48728907656ed75c183724a4c67378c627a85248f`. In this image the worst path is again from `u_hio/f_rd_q` into the Keccak state, as in build 1050 (2.209 ns to spare). At 10 ns Libero stops improving a path once it meets the constraint, so this says little about the fastest clock.

**Faults found on the way, all in benches and job lists; none in the engine's answers:**
- **The reset jobs failed first** (sims 35134 and 35133): `rsp_if.clr` was never driven in the engine's two UVM benches, so the response monitor joined an answer cut off by a reset to the next one. No earlier test had reset the engine during an answer there. Fixed in 48f32d7. The system bench always had the connection.
- **Plan 1846 names the wrong red run for Task 12:** `ct-harness` passes on the old code. The check of the old cycle counts is in `sw-build`, which failed as it should (host 35121).
- **Two compile errors of ours:** a signal named `inside`, which is a SystemVerilog keyword (sim 35094), and a missing file in the source list of `mlkem-top` (sims 35084 and 35082).

**What this doesn't show:**
- **Nothing ran on the kit.** The cycle counts, the throughput and the resets are simulated. 7.E measures them.
- **Eight engines at once.** 7.D builds the dispatcher and the cluster.
- **Power.** Overlap makes each job shorter and the engine busier at the same time. What that does to joules per handshake is ss 9's to measure.
- **Place and route varies.** There is one build of the engine alone, so 183.9 MHz is one sample.

## ss 7.C results: a faster DMA and driver path

**The path between host and card now carries 180,073 jobs/s, against 106,337 before (kit run 350) and a bar of 150,000.** The table below compares with 106,451 to 109,300 instead: the same old path, measured again in kit runs 619 to 623. These are 1,600-byte loopback jobs on the kit, through the driver, **with no ML-KEM work in them**. A job costs the host 2.5 µs of CPU time at full rate instead of 7.8. Every NIST case still passes through the new DMA in simulation.

Design 1828; plan 1853. How it works: `rtl/dma/README.md`, "Reading ahead" and "Interrupts"; `sw/driver/README.md`, "What a job costs". The kit runs, with every figure and what they don't show: `docs/hw/runs/hw-649-706.md`; the ones before the change: `docs/hw/runs/hw-614-630.md`.

**Tools and driver go together from here:** the driver's interface is UAPI 4, so the tools in this tree need the driver in this tree. The driver still runs the older images (register map v3), such as build 1050.

**The gates:**

| Gate | Limit | Before | Result | Where |
|---|---|---|---|---|
| DMA, simulated, a 1,600-byte job | at most 500 cycles | 838 | **474** | `dma-plain-rate` |
| Clock, loopback image | 100 MHz met, nothing unconstrained | 3.475 ns to spare (build 932) | **met, 3.437 ns to spare** | build 1082 |
| Clock, engine image | the same | 1.994 ns (build 1073) | **met, 2.513 ns to spare** | build 1083 |
| Area, loopback image | at most 8,000 4LUT | 3,874 (build 932) | **6,258** | build 1082 |
| Driver path, loopback, one process | at least 150,000 jobs/s | 106,451 to 109,300 | **180,035 / 180,213 / 180,073** | kit runs 688, 692, 696 |
| CPU time a job, caller plus driver, in each case of `cost` | lower than before | see below | **lower in all four** | the same, and runs 619 to 623 |

474 cycles are 210,970 jobs/s at 100 MHz. **That simulation's read latency was fitted to one kit figure,** so it isn't independent evidence. The kit gave 198,910 packets/s without the driver (run 702).

**CPU time a job,** µs, medians, caller and driver apart, hold-off 20 µs:

| | Before: caller, driver, sum | Now: caller, driver, sum |
|---|---|---|
| Full rate, 1 process | 1.59, 6.26, **7.80** | 1.17, 1.39, **2.54** |
| Full rate, 4 processes | 1.91, 6.36, **8.27** | 1.23, 1.33, **2.54** |
| One job at a time, 1 process | 5.32, 6.42, **11.56** | 2.65, 3.56, **6.20** |
| One job at a time, 4 processes | 8.36, 7.07, **15.43** | 3.27, 1.84, **5.11** |

**Runs.** All sims on RyuSim 2.4.3-88c1df4. The last RTL or bench change is f9a156c, and 2eb9de4 contains it. After 2eb9de4 only one test under `sw/lib/test`, one comment in the driver and documents changed, so the sims stand for the final RTL. dd7b934 merges `main` with ss 8.C, which touches tools and scripts but no RTL and no driver code; the host jobs ran again there.

| Job | What it shows | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|---|
| `lint-sv` | svlint, 68 files | lint 35870 | 2eb9de4 | pass | `9a3674b98d602082c43541231231dcee52db573d6a7bc5683ab5caec68b720fe` |
| `dma-plain-rate` | **the rate gate**: 474 cycles for a 1,600-byte job | sim 36036 | 2eb9de4 | pass, `checks=25947 errors=0` | `9cfe0e84d66d579f109b047d7694902307e6d2b60ea770d84518e4458bb4ee0c` |
| `dma-plain-smoke` | the plain `pr` smoke | sim 35971 | 2eb9de4 | pass, `checks=4136 errors=0` | `82cc3134356e49a16c6776d1e48969572e483cfebd7ba715ddfb4b16dfb49e3f` |
| `dma-plain-errors` | bad descriptors and bus errors | sim 35973 | 2eb9de4 | pass, `checks=6883 errors=0` | `104072ba23be93d3915b35e1d9bb42574ccebbc6366e1f5231d3e18f9df004c5` |
| `dma-plain-regs` | the registers | sim 36027 | 2eb9de4 | pass, `checks=236 errors=0` | `fc33c7b2e5754e99000f02add99689b3b802cd5709c1825e68cea55b8c6626d8` |
| `dma-plain-wrap` | every ring size wraps | sim 36030 | 2eb9de4 | pass, `checks=9408 errors=0` | `09dc3a698aa4b603511349636e973c365653f695c83efec529332de8e09f2501` |
| `dma-plain-rollover` | counters past 65,535 | sim 36031 | 2eb9de4 | pass, `checks=538954 errors=0` | `87be12b5d1eda3d3b906eb8b925ffc65a988c6d9714797655853e7f9b044ef5e` |
| `dma-plain-sg` | scatter-gather | sim 36037 | 2eb9de4 | pass, `checks=157178 errors=0` | `93d0bd2a7b94380a94459e4d4d02e0c374c5523802a191c8653c2ad7b964ff28` |
| `dma-plain-backpressure` | a slow host and a slow stream | sim 36041 | 2eb9de4 | pass, `checks=4299 errors=0` | `6dcc28cc06ec9f7639fc84dea10d65b3c83e7da0e1f52899a765c762b4ab9faf` |
| `dma-plain-reset` | soft resets with reads and writes in flight, seed 1 | sim 35871 | 2eb9de4 | pass, `checks=44728 errors=0` | `b471f7e45304571b2e75960ade21e73de587d55d01ba9c9bf5a35506b98bbbd9` |
| `dma-plain-reset` | soft resets with reads and writes in flight, seed 2 | sim 35880 | 2eb9de4 | pass, `checks=41346 errors=0` | `05ba9312058fb4b2c21d926e4475e5032c70d26a1d6dd6f8ee7b063049441e19` |
| `dma-plain-reset` | soft resets with reads and writes in flight, seed 3 | sim 35872 | 2eb9de4 | pass, `checks=43060 errors=0` | `05befdca88d3a0732fabaca26759c4275b5ac0960d7b270b73e2b39da0238212` |
| `dma-plain-reset` | soft resets with reads and writes in flight, seed 4 | sim 35884 | 2eb9de4 | pass, `checks=41220 errors=0` | `d63a8a8674127467573d4a481341efc0038d52ed0b75c15886c41a6fb1758af9` |
| `dma-plain-reset` | soft resets with reads and writes in flight, seed 5 | sim 35881 | 2eb9de4 | pass, `checks=42990 errors=0` | `d71af01826fc1b2b7c1b7e9dc4b0f535399fa3bfcacf0dc70b542bba01bdb5f7` |
| `dma-plain-reset` | soft resets with reads and writes in flight, seed 6 | sim 35886 | 2eb9de4 | pass, `checks=42058 errors=0` | `dfafd0c036aaf20b19cac38d434167e88ac983b67a34e474eeac7d94ff3b9a2c` |
| `dma-plain-reset` | soft resets with reads and writes in flight, seed 7 | sim 35885 | 2eb9de4 | pass, `checks=45318 errors=0` | `9b3263a999427bd84c6962d99b609bcaa1638917d320d0a030068eb330a941d7` |
| `dma-plain-reset` | soft resets with reads and writes in flight, seed 8 | sim 35889 | 2eb9de4 | pass, `checks=42835 errors=0` | `9b079fb608bf8ac4a4261246de9a158f281d1a618d0980b624f5f663d1ea499a` |
| `dma-plain-reset` | soft resets with reads and writes in flight, seed 9 | sim 35887 | 2eb9de4 | pass, `checks=42192 errors=0` | `aa3c483a2be851d06bea39009a66e45fa9f5107e62f34c8ea35d4c90b22b4a50` |
| `dma-plain-reset` | soft resets with reads and writes in flight, seed 10 | sim 35893 | 2eb9de4 | pass, `checks=44117 errors=0` | `16b33c7374df4751f69a3c94d658deea7421e76a3753a5509f8dcfdaf1f11118` |
| `dma-plain-reset` | soft resets with reads and writes in flight, seed 11 | sim 35891 | 2eb9de4 | pass, `checks=43423 errors=0` | `b1c3066b5ce5e1a98f7caeccdd9cc4e7e5fab0e6223466a0ef8c029cf21cb24f` |
| `dma-smoke` | the UVM `pr` smoke | sim 35896 | 2eb9de4 | pass, `checks=10602 errors=0` | `1b1b18951699781a6e84678e07756574a2a7f6902ef0713eabdc9cbd99ef34fa` |
| `dma-ahead` | reading ahead: batches, order of statuses and errors, the hold-off | sim 35919 | 2eb9de4 | pass, `checks=107257 errors=0` | `d14384695dd550293e573c17e56e97edfebe7ebd9c404c614170c84070781caa` |
| `dma-starve` | **a C2H burst whose data never comes**, comes late, or meets a reset | sim 35878 | 2eb9de4 | pass, `checks=26302 errors=0` | `202d1bb06507905ef5472fed1624218aa9df7cbdfa939075beaa96eacab7243c` |
| `dma-errors` | errors | sim 35972 | 2eb9de4 | pass, `checks=41592 errors=0` | `19eee4b911a04af2bdf07fa2c788485cb65e2db0dd812e119ff93960dbc405f4` |
| `dma-irq` | interrupts | sim 35978 | 2eb9de4 | pass, `checks=62881 errors=0` | `cf85e70e67455d3d4492e5fb0ed1a0eebd39e6e6d69e4ee5e29ffd73da35ceb1` |
| `dma-regs` | the register model | sim 36020 | 2eb9de4 | pass, `checks=292 errors=0` | `b234dd9f94e79db650a15beec988d0b20639969594dd8f9b3faa5fa5903db907` |
| `dma-sg-random` | random scatter-gather, seed 1 | sim 35894 | 2eb9de4 | pass, `checks=417684 errors=0` | `31d32c90848befe1330f001bddebf2e5edd0208ba1e49fb9928556d717fbf035` |
| `dma-sg-random` | the same, seed 2 | sim 35975 | 2eb9de4 | pass, `checks=408545 errors=0` | `3a6926330d5b642b0e1ff40dc226e5de142cb771d61c2eea1e3e121a30e2f08a` |
| `dma-ring-wrap` | ring wrap | sim 36001 | 2eb9de4 | pass, `checks=25171 errors=0` | `1b22540b2e23ce7b50873888f42960d1ed3d198e49e72e5d8664bcce77958fd1` |
| `dma-backpressure` | backpressure, seed 1 | sim 36021 | 2eb9de4 | pass, `checks=10989 errors=0` | `8163a7f4ab3273a9b5de09a8a4d650f16059ed6baddabc28e11cd10b5392aef0` |
| `dma-backpressure` | the same, seed 2 | sim 36023 | 2eb9de4 | pass, `checks=10992 errors=0` | `e09312b6d30412c0bcb517960560aa1c1349f11036fffbbecca8e6f5f8139f3e` |
| `dma-noninterference` | two DMAs in lockstep, different data: same timing | sim 36022 | 2eb9de4 | pass, `checks=41264 errors=0` | `bf95c97a35c9850e67ecc8654ac3d2afdf80691da93fa6e19f081d6907962fea` |
| `mlkem-sys-smoke` | the engine behind the new DMA | sim 36025 | 2eb9de4 | pass, `checks=14292 errors=0` | `54bdfb62dd50c44bc497ec94674e7a8e10c546499ea48e9282a61005ba043455` |
| `mlkem-sys-nist-s0` | NIST cases through the rings, shard 1 of 4 | sim 36024 | 2eb9de4 | pass, `checks=33337 errors=0` | `308015aa90351b6334f18c807d386d2795e2da0e84313bae90aec7876a00d11d` |
| `mlkem-sys-nist-s1` | shard 2 | sim 36045 | 2eb9de4 | pass, `checks=32174 errors=0` | `5a6385319b52f5116bef87f200f740149d7b9a7744fa3157ce65c90b7ea63527` |
| `mlkem-sys-nist-s2` | shard 3 | sim 36043 | 2eb9de4 | pass, `checks=32174 errors=0` | `b97f7f411388472f257d7f392345c4487ca5d4c100b6155a473b422f4dd2c831` |
| `mlkem-sys-nist-s3` | shard 4 | sim 36054 | 2eb9de4 | pass, `checks=31372 errors=0` | `3756efa6288ab8412332ae8103409ac20209c691e80b37401fc2709fe97cecc8` |
| `mlkem-sys-reset` | resets there | sim 36039 | 2eb9de4 | pass, `checks=9627 errors=0` | `1685287bb9afb6233e75d5c78ef908da8731da401875cf5d11244be45a10a593` |
| `mlkem-clr` | a soft reset with the engine's clear arriving late | sim 36042 | 2eb9de4 | pass, `checks=372 errors=0` | `fb3ed8e5a589cf2690a6a1786d5ad4522f4696aa257207744aade84552ccb004` |
| `pcie-irq` | the interrupt bridge | sim 36068 | 2eb9de4 | pass, `checks=93 errors=0` | `b492789978e2ca9ec4cdeb4fe505415bc2f90d7d2e794364029934ab82cd33ff` |
| `mlkem-ct-greps` | the constant-time greps | host 36044 | 2eb9de4 | pass | `21b027e00e90c14bfca690a748899c2a31bf03e3d8e790e3c349b78b6e9573cb` |
| `sw-build` | the library, the ring and every tool mode, on the fake card | host 36083 | dd7b934 | pass | `a777426ae5ea01ec141da1c0d471df410c4c338c4520710c553814e5b565997e` |
| `drv-build` | the driver builds, checkpatch, the bench script's test | host 36080 | dd7b934 | pass | `c0d446844944c445f8dff24b1ce9e685f020291d7c4da4de92ce4d017d0c7f87` |
| `tls-smoke` | TLS through it | host 36081 | dd7b934 | pass | `bc73098caf04ba0e07da8c5b1b55ab495cf1dd781599695eea3bdc556a6a86b7` |
| `prov-kat` | the OpenSSL provider on the fake card | host 36082 | dd7b934 | pass | `d6288d4d8875e025d8ec2213ac4d6e11ed77b3fa9d414537eacf5d0f92288217` |
| `prov-secrets` | secrets wiped there | host 36085 | dd7b934 | pass | `13caf52ccae080a77b953a0730c0fb3bde168a0ec3bb84c431700cbe416a35ef` |
| `ct-harness` | the timing harness on the fake card | host 36086 | dd7b934 | pass | `35ad15414587d18dd89967504ff8b18e24d77aee25e00fc41c28bc561d686b85` |
| `tls-negative` | its reds | host 36087 | dd7b934 | pass | `515d47c9982c43ce2f4ae7db836c830e4e212aec17003a6fa39605a4573aba66` |
| `tls-interop` | with other TLS stacks | host 36088 | dd7b934 | pass | `d4c100888d777c64315d98e0304bf15995d79b0d74793b788d923a52d1d41133` |
| `bench-build` | the bench tools | host 36089 | dd7b934 | pass | `99228c39eeb7036e067471ab5375eddb34404e2ede9563b6639707fdd8abdd98` |

**The negatives,** each red for its own reason:

| Job | The fault put in | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|---|
| `neg-dma-plain-leak` | a secret changes the DMA's timing | sim 36057 | 2eb9de4 | red as designed: `NONINTERFERENCE: control differs` | `f42ff8f221f06ea943a2391a7bdcc04b1fb20bc45c07a6725b5ca71e19f8db70` |
| `neg-dma-uvm-leak` | the same, in UVM | sim 36060 | 2eb9de4 | red as designed: `NONINTERFERENCE: control differs` | `630a06e9b29e2df3ec6f85b1dc1dec5c03f21460d498cd8e1be90403e70d887e` |
| `neg-dma-plain-corrupt` | a flipped data bit | sim 36059 | 2eb9de4 | red as designed: `C2H descriptor 1 word 1` | `1bf572b458bb5eaaba4b4467b9f141cdc4e464a9ec57b98ecc9dc62b6e5a9868` |
| `neg-dma-uvm-corrupt` | the same, in UVM | sim 36062 | 2eb9de4 | red as designed: `DMA_DATA` | `4b4c329d7da29adafa588ef342bfa0bf0a12b152755dbeb6683f34cfb07465f1` |
| `neg-mlkem-clr-nogate` | no reset gate | sim 36064 | 2eb9de4 | red as designed: `late 11: no beat is offered in the cycle after the clear` | `9c18ae26c18a005ac780408326ffe257b9555fd241612f3c0ddc9a1d30578fcd` |
| `neg-mlkem-sys-corrupt` | a flipped request bit, with the engine | sim 36066 | 2eb9de4 | red as designed: `DMA_DATA` | `c2955039c49ee19f77c6968ffa91c45d5b3c85be6224370890e7d45a6c3a307f` |

**New tests seen to fail first,** on scratch commits that aren't in the branch (tags `evidence/ss-7c-red-starve`, `-red-reset` and `-red-idle`):

| Job | What it ran on | Run | Commit | Result | Log sha256 |
|---|---|---|---|---|---|
| `dma-starve` | the new `dma-starve` on the RTL before the fix | sim 35868 | 1689439 | red as it must be: `AXI W changed while waiting`: WDATA goes to zero while WVALID waits for WREADY | `a85470a7dab86443d0101570cd9046170fa1dd91f674afb24f4d25f639d49dcf` |
| `dma-starve` | C2H gives up only after 1,000,000 cycles | sim 35976 | b3a1734 | red as it must be: `reset while starving: it finishes` | `cbe497a18df58abfa44b691595d8d2a6babceec7b42e22e30eb0cdb1680d6684` |
| `sw-build` | the driver's old rule for when its thread may rest | host 35963 | 9b9a4ea | red as it must be: `idle: not while a request waits for its status` | `dd022e93aee1b993ca22c278fcbb73ed53b2c7292ff702b9a33df8b3d1127cac` |

**Libero 2026.1, `cox-fpga-1`:**

| Build | Job | Commit | Result | `.job` sha256 |
|---|---|---|---|---|
| **1082** | `pcie-regen` | 99ea207 | pass: timing met at 10 ns, worst slack 3.437 ns; unconstrained 0 (setup 9,188, recovery 1,626). 6,258 4LUT, 4,803 DFF. **Measured on the kit** | `a0d04fad2de65199b483aa27c37481b272aa757a50e690678af34a406fde9f91` |
| **1083** | `mlkem-image` | 99ea207 | pass: timing met at 10 ns, worst slack 2.513 ns; unconstrained 0 (setup 21,900, recovery 4,580). 33,779 4LUT, 14,688 DFF. **Not programmed** | `5e9d4e0804712bfdfa5f06b05cdd6de48a3b28d13730a9c8c5409d6f0101c4b6` |
| 1084 | `mlkem-image-async` | 99ea207 | pass. `clr_trace.py` on its netlist: `CLR_TRACE pass: 70 pins outside, all payload (2987 cleared flops)`; 66 uSRAMs, all in the seed file and the slots | no `.job`; artifact `84897e4256963e8552b8c3967c09c3bdeb830adabee516f2c0a32a6167b23725` |

**Build 1084's trace describes build 1083's image:** both have the fabric digest `bf429d41a97104ab6f9980ddf314c7534067326f9cad4f0bd0def0a1fc85cb0e`. The trace is run by hand on the netlist; the job's green check doesn't include it.

**What differed from the plan, and why:**
- **The hold-off stays 20 µs,** though the plan's rule picks 50. The rule had no limit on latency. The coxswain decided it on 2026-12-30; the reasons, and the rule for 7.E, are in the run record.
- **A soft reset may take longer than before.** The DMA has more reads in flight, and a reset waits for them. With the same seed the longest wait was 302 cycles, against 213 on `main` (sims 35844 and 35852, in the table below). `dma-plain-reset` allowed about 301, so it failed, on the test's limit and not on the DMA. It now allows 450. The longest wait we calculate is 360.
- **HEAD and TAIL are checked by two named counters, not an array.** That form is a workaround for a simulator bug, [RyuSimAlt #1079](https://github.com/Seiraiyu/RyuSimAlt/issues/1079). David allowed it on 2026-12-30. The check itself is as strong: four mutants, HEAD and TAIL wrong on each channel, each fail first at it (sims 35836, 35837, 35840, 35841, in the table below).
- **The driver's review found a real fault in C2H's give-up.** If the data came back in the very cycle C2H gave up, a beat already offered turned into zeros. That breaks AXI and the packet. Fixed in f9a156c, and `dma-starve` now covers it. The review also found that the driver's thread could rest while a request was still in its buffer, unwiped; fixed in 2eb9de4.

**The runs behind those two points.** The four mutants are scratch commits, kept under tags so that the runs can be repeated.

| Run | Job | Commit | Result | Log sha256 |
|---|---|---|---|---|
| sim 35844 | `dma-plain-reset`, seed 2, 7.C's DMA | fbbd6ca | fail, on the old limit | `e227345fe32938caf84455fdf85d4f9c5fb9d4f8d3457ad0fe83f0965a3a9838` |
| sim 35852 | `dma-plain-reset`, seed 2, 7.B's DMA (then `main`) | 24e24e9 | pass | `5391d5487d4bf2cf64475d950c96c3b3585ba6c7a647227f8d815fe77e7b2a0f` |
| sim 35836 | `dma-plain-smoke`, H2C HEAD jumps by 2 once | 9374814, `evidence/ss-7c-mutant-1` | fail, as it must | `e946bf7d4705294f7fd6adb22ed635a481f09a6558ab9e09d9caadd85ada2438` |
| sim 35837 | `dma-plain-smoke`, C2H HEAD jumps by 2 once | 0e24a5f, `evidence/ss-7c-mutant-2` | fail, as it must | `5ff4639f393730d72f0918213e4dd05fb81157d16b5eb27544e439fa6b0e7e6a` |
| sim 35840 | `dma-plain-sg`, H2C TAIL one too far | 3912923, `evidence/ss-7c-mutant-3` | fail, as it must | `9d3774a926260c0882b4685879955e0d0ba26862aa852122d755add123225f48` |
| sim 35841 | `dma-plain-backpressure`, C2H TAIL one too far | 1d5a821, `evidence/ss-7c-mutant-4` | fail, as it must | `59d1f8539f9fdd50df014ada11cfe3167129125e4eb1756dcca7e9f7f3c1e821` |

**What 7.D and 7.E take from here:**
- the loopback shell with the DMA is 6,258 4LUT;
- the path carries 180,073 jobs/s through the driver and 198,910 without, so for a claim of 100,000 the engines and the dispatcher come first;
- the hold-off is chosen again in 7.E, by the rule in the run record;
- `wd_missed=0` over 3,900,000 jobs;
- registers 0x300 to 0x3FF are reserved for the cluster.

**What this doesn't show:**
- **The engine image with the new DMA hasn't been on the kit.** 7.E brings it there.
- **A slow SUBMIT during a removal of the driver.** An independent Claude session, which reviewed the driver, traced that path by reading; no run holds a SUBMIT in its copy while the removal goes on.
- **ss CT's timing runs are for the old path.** They used build 1050 and the old driver, so ss 9 must repeat them on the final image and driver.
- **Handshakes, and joules.** Those are ss 8's and ss 9's.

## ss 7.E results: the cluster on the kit

**On the kit, eight engines do 136,159 mixed ML-KEM-768 operations a second over PCIe, against a claim of 100,000, and a lone call takes 64 to 102 µs at the median, against a claim of 150 µs.** The two were measured separately and don't hold at the same time. Plan 1883. Every run, with what stopped and why: `docs/hw/runs/hw-748-824.md` (eight engines, build 1086) and `hw-722-746.md` (one engine, build 1083). What we expected was written down first: `docs/hw/ss-7e-expected.md`.

| | Claimed | Simulated | On the kit, medians of three |
|---|---|---|---|
| **equal mix** | at least 100,000/s | 133,000/s | **136,159/s** (runs 768, 776, 782); again 136,160 (790, 794, 798) |
| keygen / encaps / decaps alone | none | 169,100 / 152,100 / 99,400 | 173,113 / 155,662 / 101,699 |
| a lone call, median: keygen / encaps / decaps | under 150 µs | | **63.8 / 70.8 / 101.9 µs** (770, 778, 784); again 64.6 / 70.8 / 101.9 (792, 796, 800) |
| the same, worst p99 of the six runs | none | | 156.5 / 80.1 / 107.7 µs |

- **The engines are the limit:** eight do 8.00 times the work of one (runs 766, 820, 822). That is 734 cycles an answer, 2.4% better than simulated, for a reason we don't know.
- **Decaps alone is 1.7% above 100,000.** Write its number, never "100,000 of any operation".
- **1,082 of 360,000 lone calls took longer than 150 µs,** 348 µs at most. So the claim is about the median. The cause isn't known.
- **The interrupt hold-off stays at 20 µs,** although the plan's rule picks 50 µs: batches from one process lose 4.4% there, and latency with a few calls at once isn't measured.
- **No reset gave a wrong answer:** 48,000 resets of single engines under full load, 16,000 of engines without jobs, and 11,600 of the whole card with jobs on it.
- **Run 808 failed through a mistake in the test,** whose wait was made for one engine. Its repeat, run 816, passes.

**For ss 9:** these aren't the official figures; ss 9 measures those, with power. It also takes up the slow calls, latency at 2 to 16 calls at once (then the hold-off), power per engine, by switching engines off with `ENG_EN`, and a limit for `slotshield-tool nudge`, which prints how many resets met a job but fails on none.

## ss 7.D results: eight engines in one image

**The card's image now holds eight ML-KEM-768 engines behind one DMA, and it meets 100 MHz.** In simulation the eight give one answer every 752 cycles for an equal mix of keygen, encaps and decaps. That is 133,000 answers/s at 100 MHz, against a claim of 100,000. An engine that hangs is reset alone; its jobs come back with a status that the library retries, and the other seven carry on.

**Nothing in this section was measured on the kit.** The rate is simulated at the cluster's streams, without PCIe, driver or host. Plan 7.E measured it: see "ss 7.E results".

Design 1828, phases 6 and 7; plan 1869. How it works: `rtl/cluster/README.md`. The image: `fpga/mlkem-image/README.md`.

**What was tested on how many engines.** Every NIST case ran on two engines behind the DMA. **All five operations ran on each of the eight engines,** against the golden model: keygen, encaps, decaps, and the two key checks, each with a good and a bad key. That is one job, `cluster-ops`, which counts the right answers by engine and kind and fails if one is missing. A bad key's answer is the status in word 1, and the bench compares it as such. `cluster-ni`, two clusters in lockstep, has four engines in each. No run takes all NIST cases through eight engines, because UVM with eight runs at 111 cycles a second (sim 36154). Two is the smallest number where one answer can overtake another.

**The claim: at least 100,000 operations/s for an equal mix** (proposal §5). Only the 752 cycles are measured, in simulation. The "no loss" columns are calculated from the cycles of one engine:

| Work | Cycles for one job in one engine | 8 engines, no loss | 8 engines, with the dispatcher's 2.3% loss | 7 engines, no loss |
|---|---|---|---|---|
| **equal mix (the claim)** | 5,877 (sim 35201) | 136,100/s | **133,000/s** (752 cycles, `cluster-rate`) | 119,100/s |
| encaps only (a TLS server) | 5,141 | 155,600/s | 152,100/s | 136,200/s |
| keygen only | 4,623 | 173,000/s | 169,100/s | 151,400/s |
| decaps only | 7,866 | 101,700/s | 99,400/s | 89,000/s |

**Decaps alone: with the dispatcher's 2.3% loss it comes out just under 100,000/s.** The claim is about the mix, so never write "100,000 of any operation". The last three rows assume that the loss, and the 135 cycles a job spends outside the engine's program, are the same as measured for the mix.

**The gates:**

| Gate | Limit | Result | Where |
|---|---|---|---|
| Cluster rate, equal mix, host always ready | at most 840 cycles an answer | **752** | `cluster-rate` |
| Area | at most 252,265 4LUT, the fullest design we had routed (build 1069) | **231,675** (77.34%) | build 1086 |
| Clock | 10 ns met in every corner, nothing unconstrained | **met, 2.598 ns to spare**; 0 of 143,450 checks unconstrained | build 1086 |

So eight engines stay, and not seven. The coxswain agreed on 2026-12-31.

**The image for 7.E is build 1086** (`mlkem-image`, 977af71): 231,675 4LUT, 89,011 DFF, 528 uSRAM, 70 LSRAM, 368 math blocks. Worst setup slack 2.598 ns (slow_lv_ht), from the PCIe clock's domain into the DMA's descriptor queue and not in the cluster. Worst hold slack 0.029 ns (slow_lv_lt), met. `.job` sha256 `e1468ac01d9a44be0ae329e1e8931424c1dee75fb17a1fe89212b13e25fa7ab5`. **Not programmed.** No RTL has changed since that commit.

**The reset trace** (`clr_trace.py`, run by hand on build 1087's netlist; the job's green check doesn't include it). Build 1087 is `mlkem-image-async`, d00b125, artifact sha256 `d08e502734653f27f34c3aaa7dceda2a99393885993fa403ee86849d3d6a2209`. **It describes build 1086's image:** both have the fabric digest `4e17effdb7d172108d22da76e4912e1bae2c99ba8e93427eb6e4c15741a7f0aa` and the same digest for the entire bitstream.

| Trace | Result |
|---|---|
| the soft reset and each of the eight engines' own resets | **pass**: 64 pins outside the cluster and 1,088 outside the engines, all allowed |
| `--open 3`: engine 3's gate left open | fails, as it must, with 156 pins |
| `--free`: finished answers not protected | fails, as it must, with 32 pins |

Each engine's reset closes its gate in time: the least slack is 4.870 ns (engine 5, slow_lv_ht). One path through a reset pin is negative, by 0.134 ns. It ends at an address pin of engine 7's own answer RAM, which is allowed (`rtl/cluster/README.md`, "What a late address can do"). The build also lists 1,020 violations, all from the power-up reset: this build follows reset edges through the flops. Normal timing is met.

**Runs.** All on 2026-12-31, sims on RyuSim 2.4.3-88c1df4: every `pr` and `nightly` job, seed 2 for six of the cluster's jobs, seeds 3 to 10 for `cluster-resets`, and the negatives of the engine, the DMA and the cluster. They are on two commits:

- **Runs up to 37046 are on 0baf739.** All 216 ran there. After it, the pull request's review asked for better tests. That changed the cluster's plain bench and its reset checker (`verif/cluster/tb/`), the job lists, one test of the library (`sw/lib/test/ss_lib_test.c`) and documents. **No RTL, driver or library code changed.**
- **Runs from 37079 on are on two later commits, which have those changes:** `mlkem-sys-*` and `neg-mlkem-sys-corrupt` on 713890d, all others on b7634f8. Between those two commits only the cluster's plain bench changed (`ss_cluster_tb.sv`), which `mlkem-sys-*` doesn't use, and this file. The 35 runs from 0baf739 that use a changed file were repeated, and `cluster-ops` (two seeds) and seed 2 of `cluster-slow` are new. The other 181 keep counting, since nothing they use has changed.

 `cluster-resets`, `cluster-enable` and `cluster-soft` draw each random wait into a variable first, because of [RyuSimAlt #1014](https://github.com/Seiraiyu/RyuSimAlt/issues/1014); David allowed that for these new benches on 2026-12-31.

| Job | What it shows | Run | Result | Log sha256 |
|---|---|---|---|---|
| `mlkem-sys-smoke` | the cluster behind the DMA, two engines: every operation, errors, an interrupt, a soft reset | sim 37081 | pass, `checks=14341 errors=0` | `66d4ffd0a76d61043ee6326b37baae3dd39f487d96a5abaa5ea7aead1a86a42a` |
| `mlkem-sys-nist-s0` | **NIST cases through the rings**, shard 1 of 4 (167 cases in all) | sim 37100 | pass, `checks=33313 errors=0` | `2152c18ec57583f222682b3f174d08d65438fb4260a3c9c16aaceb015dcdb776` |
| `mlkem-sys-nist-s1` | shard 2 | sim 37104 | pass, `checks=32135 errors=0` | `5291bc03b3e93e0c61a73530b1ab152e7cbf77cc13e99184cda1170db3fd9487` |
| `mlkem-sys-nist-s2` | shard 3 | sim 37110 | pass, `checks=32135 errors=0` | `cb4e4b14c5bea7e2e05143976323635c3669ea52a53eab087984d3b13ef3317e` |
| `mlkem-sys-nist-s3` | shard 4 | sim 37115 | pass, `checks=31300 errors=0` | `047803bc82c269ae8ad64810f9283e46aae47348c75df90d0a6a4afd42f7fb65` |
| `mlkem-sys-reset` | soft resets there, with answers on their way out | sim 37121 | pass, `checks=9667 errors=0` | `1173a504e304164cc1df89c6ebe78f654305905fdd0efbf88b687f774c86f17f` |
| `mlkem-sys-engines`, seed 1 | engines reset and switched under traffic through the rings | sim 37084 | pass, `checks=54937 errors=0` | `948ec5730efafb53ea771f8b36a92cdae54a9573d604ea9dde7fb530f5cf85d7` |
| `mlkem-sys-engines`, seed 2 | engines reset and switched under traffic through the rings | sim 37091 | pass, `checks=59528 errors=0` | `ee7cbe8e88910f3ae254dfef99a7bf3cc69b8e229d1d96eba88b23579db30ff5` |
| `cluster-mix` | eight engines, all five operations in random order against the golden model; it doesn't ask which engine did what | sim 37131 | pass, `checks=118 errors=0` | `71af2037dc444bed3751c7a94bbf67644347b6da71e077627ea6e8dab772a5b1` |
| `cluster-ops`, seed 1 | **all five operations, good and bad keys, on each of the eight engines** | sim 37135 | pass, `checks=456 errors=0` | `f5e61df2f806e30f4a2b88ead24a15725c641ca6228f1fe37d0f7741f132d2af` |
| `cluster-ops`, seed 2 | **all five operations, good and bad keys, on each of the eight engines** | sim 37136 | pass, `checks=439 errors=0` | `c39b8308f3f1e2686c3003d936747904ff8c38116b8ed8e191d52e769e907990` |
| `cluster-rate` | **the rate gate**: 752 cycles an answer | sim 37133 | pass, `checks=216 errors=0` | `54f523bacf4d35150e110446fc4ca59ab86454b406741c06dcc95d6817c7606b` |
| `cluster-errors` | bad requests between good ones | sim 37134 | pass, `checks=189 errors=0` | `3617992bb24ba88eddd82b276deeb37ed0662e65525b8c60e11ba70ff05e7672` |
| `cluster-slow`, seed 1 | deadlines: an engine that takes too long is reset, and off after three in a row. A model says in every cycle which engines must be off | sim 37118 | pass, `checks=183 errors=0` | `443c268557cf3644d255d4b0679bbb27dbdf928d1ebfdb427a9aac4797059105` |
| `cluster-slow`, seed 2 | the same | sim 37122 | pass, `checks=183 errors=0` | `db4f8f4a0846cadc2eca12a81d440f75d09aac35c10a379ccfdb19520a83366d` |
| `cluster-junk` | every bank full of random words after its wipe: no job of any of the five operations reads one | sim 37132 | pass, `checks=118 errors=0` | `5f89e88d42b8f83957a7b6615d57a18ede1bb0a9862401320d8479df9bf47824` |
| `cluster-resets`, seed 1 | engines reset one by one, at random moments and aimed at the rare ones | sim 37142 | pass, `checks=285 errors=0` | `cde80c5c25c3d33633902fa2c455c9461c804f2e18649a4fa86d30467d02962e` |
| `cluster-resets`, seed 2 | the same | sim 37143 | pass, `checks=285 errors=0` | `ad84fde8af6a8ba601928df107dd4a5ea57b9bc4b1fd5cf6aba245db5f2ff703` |
| `cluster-resets`, seed 3 | the same | sim 37144 | pass, `checks=285 errors=0` | `adaeaf4751a3c924d72f3da0faa62df53369b182e82a28c687c291a8f4260d72` |
| `cluster-resets`, seed 4 | the same | sim 37145 | pass, `checks=285 errors=0` | `4ca3ea818bd65dfcc6543aaca5b1e1ec32c24c97441b55835c6f80c933341a19` |
| `cluster-resets`, seed 5 | the same | sim 37146 | pass, `checks=285 errors=0` | `3ff930cba4f77accf20f9f3061a195139a747446b63ca84db0482b81ed8cc184` |
| `cluster-resets`, seed 6 | the same | sim 37147 | pass, `checks=285 errors=0` | `8da4de9fa1677e3c7efd69407e7c688b2f26bed165d5e1b34c7af742181d68cc` |
| `cluster-resets`, seed 7 | the same | sim 37148 | pass, `checks=285 errors=0` | `2510b9b05f8ff721e9f91b49226b98f82da5711eacd9d8d70140c7d548c16a0b` |
| `cluster-resets`, seed 8 | the same | sim 37149 | pass, `checks=285 errors=0` | `ff279f8affdd0ac4675f1b7f3fe6f97dea05747c78c5558f5fd17a7bdc78da39` |
| `cluster-resets`, seed 9 | the same | sim 37150 | pass, `checks=285 errors=0` | `2d89d6a9eeaafb5d7d2693b08d74f64e99becebe6b254dc98cf7822558c4280f` |
| `cluster-resets`, seed 10 | the same | sim 37151 | pass, `checks=285 errors=0` | `f31814f8482187f03c2f1b108581a8a489b5eca0f394d17362435992ed11fb61` |
| `cluster-enable`, seed 1 | engines switched off and on; with all off, every job is answered at once | sim 37137 | pass, `checks=240 errors=0` | `4c2fa18a551c196c364d4659fecadf51c52432879d2598ab7f22c1a632c93e56` |
| `cluster-enable`, seed 2 | engines switched off and on; with all off, every job is answered at once | sim 37138 | pass, `checks=240 errors=0` | `ab01a2ad3119dc80e1d336a592556fdfa4709ebfe2aba6cfce9faf176cf08717` |
| `cluster-soft`, seed 1 | soft resets at random moments | sim 37139 | pass, `checks=333 errors=0` | `5c3a2caf6e6dd3057e01f37eeb51adc7fc1d1d94e5bdbe162da593dc1a2c17d5` |
| `cluster-soft`, seed 2 | soft resets at random moments | sim 37141 | pass, `checks=351 errors=0` | `c7a658adec24bdeb58bdc96d45d47398f0fe170f1444714137f6e7b86ce3d348` |
| `cluster-ni` | two clusters of four engines in lockstep with different secrets: the same on every cycle | sim 37128 | pass, `checks=6 errors=0` | `776bfd491e4f7b47024c4ae9f4c3d30772974c043bfab58974bcaca5a46e22d6` |
| `mlkem-ct-greps` | the constant-time greps, `rtl/cluster` included | host 36517 | pass | `bbbfa6881d05ea0e79983a51b4ff6c98b8a59fdd6446a02783c9177995db8110` |
| `mlkem-clr` | a soft reset with the engine's clear arriving late | sim 36516 | pass, `checks=372 errors=0` | `be9b1e107d0d62d9a14bf8d9ac4bac60a7ede8b18c2a740ff4d59ba58318a107` |
| `dma-noninterference` | two DMAs in lockstep, different data: same timing | sim 36523 | pass, `checks=41264 errors=0` | `b2cc3b56124fd26f830948d0d61adce8607df7175adf0e97b5f9ae2fc531eefd` |
| `mlkem-top-overlap` | one engine, jobs overlapping | sim 36508 | pass, `checks=29 errors=0` | `0f1a895147da1db6bce176e933c90d451a525f419c3555a9b7fe84d7620719df` |
| `mlkem-uvm-rate` | the engine's cycle gate | sim 36913 | pass, `checks=141 errors=0` | `b741582868b65914b2fa316b8ee2ef38a445f5da78c892f53675c63a7d05bb0e` |
| `mlkem-uvm-ni` | one engine in lockstep, different secrets | sim 36917 | pass, `checks=111 errors=0` | `f51bdefefcf9fdcc10b626cd8be428826980d466c869f1fe6e4b033179d54e3e` |
| `lint-sv` | svlint | lint 37127 | pass | `bc4e81386b82051597b8a125ef855ed5fe02ca0f1a2573a9dd4c2b314fb743b2` |
| `sw-build` | the library, the ring and every tool mode on the fake card | host 37123 | pass | `ca2033478cb738b074ce2c6981987c8086ea50e52141046fd69015c93f76950c` |
| `drv-build` | the driver builds; checkpatch | host 36492 | pass | `c9b893054a1e56a367d2d25f7787f95873b18842a1e102037007c10dd0fcfd08` |
| `tls-smoke` | TLS through it | host 37126 | pass | `4310a52106b056c7040a613b6997d91168c0cb8798b9e349452666b21eb2f7da` |
| `prov-kat` | the OpenSSL provider on the fake card | host 37124 | pass | `fd26e19bff7d396f619a8f9bed3aa6bc11eb2ff6b704fa5eaae3d6c2cf1b04ba` |
| `dma-regs` | the register model, ENG_* registers included | sim 36518 | pass, `checks=319 errors=0` | `a9ef043c97d4db570a6b62b7d7a270f1ad5cbab27a352bf6bad8ea99aede91d8` |
| `dma-plain-regs` | the registers, plain bench | sim 36495 | pass, `checks=236 errors=0` | `e2dc61de745b1ad0d3cf5c15bd3948c149995c8c4746226b1da806ec1e75d537` |
| `bench-build` | the bench tools | host 36489 | pass | `29629a34c2b2af53b2959e4afa1f5387355873ea9e8a60e7c154d523061dfd75` |
| `mlkem-prog` | the program and its generated header | host 36504 | pass | `5bda16cd522fea3075991252e05897d4eb91187bbd326e3ead261ddd0e5f36ed` |
| `kat-regen` | the KAT vectors regenerate | host 36488 | pass | `abee1ff93d278543539c3f18e39578ad98905834b5706608bc58e1dbe7f5b68d` |

**How much those runs exercised:**
- The 167 NIST cases split almost evenly: 83 on engine 0 and 84 on engine 1.
- The ten `cluster-resets` runs made 128 engine resets under traffic. Of 1,680 jobs, 1,530 were computed and right, and 150 met a reset and were answered with `ENGINE_FAULT`. What the 128 resets met, one reset often more than one of these: 37 a half-loaded request, 30 a header that was just arriving, 93 a request that waited or was computed, and 38 a finished answer. Each of the ten runs met every case at least twice. That is still few resets; 7.E's kit test makes thousands.
- In the two `cluster-ops` runs, every one of the eight engines gave at least one right answer of each of the seven kinds (241 and 224 jobs).
- In each `mlkem-sys-engines` run, 60 jobs went through the rings: 34 and 35 were computed, 26 and 25 met a reset, and 18 and 19 answers overtook an older job's.

**The rest of the pass,** jobs of earlier stages that this plan could have broken:

| Job | Run | Result | Log sha256 |
|---|---|---|---|
| `apb-probe` | sim 37034 | pass, `checks=89 errors=0` | `d6c734458d821acbace57a545475b1bf6f43b1b9ac7fda285d0478e77d817420` |
| `bringup-banner` | sim 37031 | pass, `checks=1690 errors=0` | `e80ba3919582f63d0a4511c15545d4229290affbb2d4936e65d12561892e8e91` |
| `bringup-echo` | sim 36484 | pass, `checks=492 errors=0` | `2f5fccb378682987c74b92c2ac00ab30888912187395c3f3d475e7e230c740d3` |
| `bringup-echo-during-banner` | sim 37032 | pass, `checks=436 errors=0` | `bd5480bf8a8a802ee4eddf0cd6468e31db736143e964d027296ac4f5385cd609` |
| `ct-harness` | host 37036 | pass | `5811ce1aa41a7620f1dbda8fd5aae092d813cc20bc4784cdf50b31c46df2b075` |
| `dma-ahead` | sim 36525 | pass, `checks=107257 errors=0` | `ca37bcd624faf073611afdbab3a382312ccf03c63873f64d8ac8978bc47ce556` |
| `dma-backpressure` | sim 36521 | pass, `checks=10989 errors=0` | `6b7598abcde5e99153af05abc656723c1fc7c263347a4f64316ea0f6e058e014` |
| `dma-errors` | sim 36522 | pass, `checks=41592 errors=0` | `b092048e488bdb20d06f18ccec7b83fbe9417c39aaa9095c9d9daf792aac4cc3` |
| `dma-irq` | sim 36524 | pass, `checks=62881 errors=0` | `e33980704f0d60ffbba8a69076818029cad7c543e3e99d0ba886129b48ad2458` |
| `dma-plain-backpressure` | sim 36499 | pass, `checks=4299 errors=0` | `dfc61216ac4d543b9844f4d9fee1c433b8877cc5c492098c97be5dc27dfb79c9` |
| `dma-plain-errors` | sim 36500 | pass, `checks=6883 errors=0` | `26ac134a635c2b3a95d3fb6e36659d0667b6ca4ae726e221eff43e603cdb485d` |
| `dma-plain-fifo` | sim 36494 | pass, `checks=176340 errors=0` | `b0bf26f09cf06ad7653061fe3f0aad50b1fa0653d5a8d5a2d5ca35089f043500` |
| `dma-plain-rate` | sim 36502 | pass, `checks=25947 errors=0` | `ef64f85e1c6fff682ac65e60338c91294d83365bfb7d97500ffd2978f26c3d59` |
| `dma-plain-reset` | sim 36501 | pass, `checks=44728 errors=0` | `5314289daacb1b3094285ef59e2a1e1a837b8bf59f87c443ebbc1c6d20481fef` |
| `dma-plain-rollover` | sim 36503 | pass, `checks=538954 errors=0` | `1ac33ec81b158fa89c28cd6470417ca86cbc9f5df1755c7e61a56ba63591633d` |
| `dma-plain-sg` | sim 36497 | pass, `checks=157178 errors=0` | `5732ce58c199d7bdd8a09b676cbe6b0c9e95c012d9d6c4f8329696892cf87e15` |
| `dma-plain-smoke` | sim 36496 | pass, `checks=4136 errors=0` | `5105300728597ae6230e07649d8869382ddce3812502d329f837ce8511d65da2` |
| `dma-plain-wrap` | sim 36498 | pass, `checks=9408 errors=0` | `bf36ebbfc766e127745562ae6af42ae2f4513e4a98529f0b34bfb8f30e21af88` |
| `dma-ring-wrap` | sim 36520 | pass, `checks=25171 errors=0` | `4b05d19c41b528655663228a01c1803532580a61b4d619ea0fecd7748b619d85` |
| `dma-sg-random` | sim 36519 | pass, `checks=417684 errors=0` | `05ba64a07bf0539268a238328b1b089190193b9baaea99f53373bf7788aed5d9` |
| `dma-smoke` | sim 36493 | pass, `checks=10602 errors=0` | `faef8edb46006b701198ec0726291ee19c4aa104335390a1431c0e08b98c327e` |
| `dma-starve` | sim 36526 | pass, `checks=26302 errors=0` | `eb6042d14a6c40ac06bc337e2f6207e7fdad4264f1f34b85c0b160264d1cd7e9` |
| `golden-kat-decaps` | sim 36947 | pass, `checks=70 errors=0` | `536aeadb7097a3f68e3f17030fbd60b1e25de0b3c175e49b985f18295bb23ded` |
| `golden-kat-dkcheck` | sim 36481 | pass, `checks=23 errors=0` | `23f26f664461077a08bc7aa81841ab936beab509405e4603a952f4514cea430d` |
| `golden-kat-ekcheck` | sim 36948 | pass, `checks=23 errors=0` | `f7ec939ba6470372ba4376b78da3d685f54ffa8b3445910e9efb31842d8bd6df` |
| `golden-kat-encaps` | sim 36946 | pass, `checks=103 errors=0` | `44b29cd3ed432d7242e6ef45aee43e2125c45e6e7ac17f10cdf1ccefef238ab3` |
| `golden-kat-f1600` | sim 36993 | pass, `checks=44 errors=0` | `666a8273009194d32cb5ade3c929a11f0cfbe2754194447be8a9b7baa1d31627` |
| `golden-kat-keygen` | sim 36945 | pass, `checks=53 errors=0` | `4c495cb27523cffa38b6ba2d972d6279d94562d19978de957c02e5230b8b94da` |
| `golden-kat-sha3-256` | sim 36989 | pass, `checks=153 errors=0` | `73d544b22c20955e23c022089afed96585fcaa71095bac5ef376fcae9e6112fb` |
| `golden-kat-sha3-512` | sim 36990 | pass, `checks=88 errors=0` | `db8646c730821c52b7c32bd3f8c3dcd12c46a193dd5b23bb4890e7df26d875a2` |
| `golden-kat-shake128` | sim 36991 | pass, `checks=507 errors=0` | `d628856b61fe121878c36ff67e15e61aafdf662a4a3928178259794a22517d64` |
| `golden-kat-shake256` | sim 36992 | pass, `checks=253 errors=0` | `8d6722b18f26e74fa581fd61cfe441680257275e0fe6baee24ee4618fab1feff` |
| `golden-kat-trace` | sim 36994 | pass, `checks=616 errors=0` | `95da1f998f708c960184a31067a260de32f4fdb7ce5d0e1b4b71297cc2d9462a` |
| `golden-poly-cbd` | sim 36952 | pass, `checks=6 errors=0` | `830bec74aa8c18328f0b2c867aa9e01f79edd1b5c84c518d8717c67354619f60` |
| `golden-poly-compress` | sim 36951 | pass, `checks=4 errors=0` | `ec74a31756328e28aa4c0d9fde62cf1584f666f4cae0afe8d57519a34d7c353a` |
| `golden-poly-roundtrip` | sim 36949 | pass, `checks=202 errors=0` | `e323e8817a0690e6d7690aeecefc10fabf654fd4d828304f3d4b64054c4b1de4` |
| `golden-poly-sample` | sim 36953 | pass, `checks=204 errors=0` | `48241f454a0a5467200eaa55b4d3d50ee3c493ddb62639fb163203dd7320e36a` |
| `golden-poly-schoolbook` | sim 36950 | pass, `checks=21 errors=0` | `0dc894b05b49f14450ff5b31a1702a3305ca391fade55eb1511941febeb9e6b2` |
| `golden-poly-trace` | sim 36954 | pass, `checks=9161 errors=0` | `c538bfaf6ae3f5f1e78f2ef491ee030f5c3b5ab4eaa7c7e4f97473b866734f4d` |
| `kat-uvm-lat-unit` | sim 36944 | pass, `checks=4 errors=0` | `5b4072b705865e24a1f3e6d454ff9a887e3bb39d3ee699c64c626f013e8e7da0` |
| `kat-uvm-stub-nist` | sim 36942 | pass, `checks=898 errors=0` | `16cdfa87682338b383a779706821eff00887c24e0e74cc65c6b50d6c7faf1914` |
| `kat-uvm-stub-rand` | sim 36943 | pass, `checks=655 errors=0` | `d295230ab2ec2daf5632cefb697dc9a8422aed71cff4e54097ebcdfbd72fc72b` |
| `keccak-perm` | sim 36482 | pass, `checks=810 errors=0` | `0dab5b71eb3364517959be1dc60f60147b1ea7a30f622aeb6c90448284fd633c` |
| `keccak-rand` | sim 37000 | pass, `checks=733 errors=0` | `031cf4a751658c51457cb877411fa0d8a30d7bd09e9ff216f7b69cbb2e34717d` |
| `keccak-sha3-256` | sim 36995 | pass, `checks=459 errors=0` | `5327524c3d31f6be1fc5ad3e9a2c697c1e6cf44a73bf3c1d71bc665c77f4ab63` |
| `keccak-sha3-512` | sim 36996 | pass, `checks=264 errors=0` | `11617f01f11d9c00dc5c5b20d5e1983a3e8ff6ce3e4cdbbb1a89cded4cd64f6f` |
| `keccak-shake128` | sim 36997 | pass, `checks=1521 errors=0` | `956a553e07a0577e88bddebe59594220d31df6a845fc88138357922ba565fce5` |
| `keccak-shake256` | sim 36998 | pass, `checks=759 errors=0` | `fef4ddcf6bc822b31dab7685743394a84603417f883ac3b6a190e54a5389daaa` |
| `keccak-trace` | sim 36999 | pass, `checks=1756 errors=0` | `1cd8f71f4db8cfd0bc6a2fb65e97cb49f102c59e0cd964cac99e9e9b5ed2e6db` |
| `keccak-uvm-mlkem-decaps` | sim 37053 | pass, `checks=4790 errors=0` | `171fe3dff0c7442d5eb9a40757343e86466c97f1b7b741bf961b6edaab1dcdd3` |
| `keccak-uvm-mlkem-encaps` | sim 37052 | pass, `checks=4656 errors=0` | `7a0b9a42b57bde5541b8e88288b62935589dc52bcfff7dae972965cee63d2a25` |
| `keccak-uvm-mlkem-keygen` | sim 37051 | pass, `checks=2206 errors=0` | `a90b55c7cd29fb5c83d7f2cea64445aeb24245ba537fe941eb58a52987160f51` |
| `keccak-uvm-rand` | sim 37054 | pass, `checks=1433 errors=0` | `bf0e41dafb2383b94fe240f70cd0a7ad3203c0bb88a0a1417386a3d0f00616e6` |
| `keccak-uvm-sha3-256` | sim 37048 | pass, `checks=907 errors=0` | `a9fa434ef336e11ae74aefcbfc5989051cd6abed73c39328a99d03efc2d4ac15` |
| `keccak-uvm-sha3-512` | sim 37047 | pass, `checks=517 errors=0` | `6b914cd606d5c62f93e6deab3e39051bbe5d2854aba679b4658f42120ed92cc9` |
| `keccak-uvm-shake128` | sim 37049 | pass, `checks=3008 errors=0` | `f6a932f9e4c8981bcdf16bb7946bf429f6d0e64efb39c204d6e24f22f06dcffa` |
| `keccak-uvm-shake256` | sim 37050 | pass, `checks=1482 errors=0` | `e3cc49232c0329a508f37e6612df79a52181fa1ecfa1faebc14e6bef9aafda30` |
| `mlkem-cmp` | sim 36513 | pass, `checks=1786 errors=0` | `e591740c3857d3f15946814e58b4c3ae7ebbaa57f03bbea33fa5ac8b7b00c5c4` |
| `mlkem-codec-decode` | sim 36510 | pass, `checks=963 errors=0` | `f808460c996b5fcd5b649ee3b165ca4314c39dfa1b017ae1ced6eb9d75cf716f` |
| `mlkem-codec-encode` | sim 36509 | pass, `checks=963 errors=0` | `0e4e0a97e1255f5ff58a7c510cded1971827d661aedad5bc895ac3325fc84846` |
| `mlkem-codec-mod12` | sim 36512 | pass, `checks=3127 errors=0` | `28d5c8cb02b3e976344853d7a7f1ff882f193e51708c052e676c5d71ba4c0b43` |
| `mlkem-ram-collide` | sim 36514 | pass, `checks=487 errors=0` | `842bb137d5fce65f40e1d718490054a56f370c28371ea15a14746d35b02b6d3d` |
| `mlkem-ram-next` | sim 36515 | pass, `checks=487 errors=0` | `f48ce0ad4a7a1618e14ed4d34076407038b92ff8929afdb59682a0e73e35f590` |
| `mlkem-seq-model` | sim 36505 | pass, `checks=1442 errors=0` | `32d1d179ae7f25767c80b393ca3d7cde60c9f20807c57c821de59ccf3c8cc6aa` |
| `mlkem-seq-random` | sim 36506 | pass, `checks=1121 errors=0` | `3475dc6396c1856f3fddb0f34e319c8c0189baffa071ee77556c4a0e80c5b631` |
| `mlkem-smoke` | sim 36490 | pass, `checks=91 errors=0` | `2f63b9b493a49d9a5fc9ccbd9d798d933897b39dd0ad42304e7483cd2bdbe5fa` |
| `mlkem-top` | sim 36507 | pass, `checks=29 errors=0` | `4526d736733ae1595dacbfdddedb03f815a32e7f1d2c4b0342623f7b59b8b6cb` |
| `mlkem-uvm-errors` | sim 36916 | pass, `checks=173 errors=0` | `9696d6ac44333a4addc53286e674a27e8ae9f47a0958c9dec68f4829ddc16402` |
| `mlkem-uvm-nist-s0` | sim 36907 | pass, `checks=487 errors=0` | `bce08327e7f25f270c272b003339f274c4786153f1fa199d028298e09e0fb8b1` |
| `mlkem-uvm-nist-s1` | sim 36908 | pass, `checks=487 errors=0` | `848fb82341cadc45c5c45b3990b2fb1477d003329560fbee5ceaddc502545333` |
| `mlkem-uvm-nist-s2` | sim 36909 | pass, `checks=487 errors=0` | `957e024ea1e9f0f7791e548a61f6faecaf81c42328310631cece736116712743` |
| `mlkem-uvm-nist-s3` | sim 36910 | pass, `checks=474 errors=0` | `a022baf704e00fa0ebaff6984787292c177447c4cad12cc3c5090d030a219fcf` |
| `mlkem-uvm-pairs` | sim 36912 | pass, `checks=529 errors=0` | `e9845870f8a28f37c8e2c175c47a2074636a85836979e6ce292dc9388823e160` |
| `mlkem-uvm-rand` | sim 36911 | pass, `checks=84 errors=0` | `c4efd68e6d3f53a6eb37920904a14cf609eafb7d88c4fcc4c4d404fc4ecddc30` |
| `mlkem-uvm-resets-s0` | sim 36914 | pass, `checks=205 errors=0` | `d4c9a87bd14842db8c9a85143704c75e7e99b00cd5e3a82c4dd1454c39f1a56d` |
| `mlkem-uvm-resets-s1` | sim 36915 | pass, `checks=205 errors=0` | `98dd665c22942d4eedb955e0eb757943a275efe41092bdef6a7a073ae2a30273` |
| `pcie-irq` | sim 37035 | pass, `checks=93 errors=0` | `da7431be992f53877d16fef93ffe864145cc61c152e73aab91f229f9b69754c2` |
| `pcie-status` | sim 37033 | pass, `checks=10423 errors=0` | `9fc164b34e21bbc2b85bf20272a87fb205506d582ef2be08881d8e71fba423e3` |
| `plain-smoke` | sim 36479 | pass, `checks=310 errors=0` | `80cdb8ba360ebc2f4435c720349bd374c866cf52ea390dace61989507f68937f` |
| `poly-bank2` | sim 37001 | pass, `checks=65 errors=0` | `46bf70d349831a65c0f88db0d1b63f7760b3ac584271d55aca7c39b4c7f3ae44` |
| `poly-basemul` | sim 37009 | pass, `checks=1218 errors=0` | `ce90e73bf0c9b5abfc30b0230b9aa792bae40805e775b8416ed086d3a2883deb` |
| `poly-basemul-acc` | sim 37010 | pass, `checks=1218 errors=0` | `099718befb2801d8d587a04bdc8502cb4e7f148acc6a06a3ae670c4bd9edc9be` |
| `poly-basemul-acc-lat3` | sim 37017 | pass, `checks=1218 errors=0` | `53eb47da6a4e9bf334daf466356d6fb3f083114c746823de28244fa5defa1ee7` |
| `poly-basemul-acc-lat4` | sim 37026 | pass, `checks=1218 errors=0` | `3b5eb5473f30f4d87db19e51d86a80ec8cba4a9d6c97d7779f6c035625a7dfb8` |
| `poly-basemul-lat3` | sim 37016 | pass, `checks=1218 errors=0` | `b1e2f6916e956172daef2dbe778d8c235a9088fac0f9f08d0b96497d6ff4c4bf` |
| `poly-basemul-lat4` | sim 37025 | pass, `checks=1218 errors=0` | `61086aef5df74c39ad0aa229872dafc431d18d447ea265cac41e68d7ac2ea028` |
| `poly-cbd-bytes` | sim 36964 | pass, `checks=1282 errors=0` | `50018cc67dbd9fc9cb37632b81df0145d61f4577111b781bcdf64292fcbeb78c` |
| `poly-cbd-rand` | sim 36965 | pass, `checks=1502 errors=0` | `7a7eff8cb4d5228e87f3cd3a854243860a71f921a62f82213476639afd26a99f` |
| `poly-compress` | sim 36962 | pass, `checks=170 errors=0` | `f6fc155851434ac540e1df93d430ebe366669213d1e21e7cf9995b8b75ff2b2d` |
| `poly-compress-lat3` | sim 37020 | pass, `checks=170 errors=0` | `66e44e64ca0a0c22fdd6cdc90b35badd3535ca377061327444f066391ad45b88` |
| `poly-compress-lat4` | sim 37029 | pass, `checks=170 errors=0` | `16fab767fe3923099a454572ea4677a150fa311e24f16fcca920aab7a62d212a` |
| `poly-decompress` | sim 36963 | pass, `checks=26 errors=0` | `171ff0e9eb04496f1db06013dccf394197ab8823e4551b8602da73b1c3616a10` |
| `poly-decompress-lat3` | sim 37021 | pass, `checks=26 errors=0` | `bf9f230fd630c8415f538ae0453842290a9eeebb635e24faa156a3eb2b495599` |
| `poly-decompress-lat4` | sim 37030 | pass, `checks=26 errors=0` | `1fd1d10a862ae3c5c8b135f23afbc3925cf7ad5bce7ec1254075f487fc91704d` |
| `poly-elem-add` | sim 36960 | pass, `checks=422 errors=0` | `2aa54b9d42762853dbddc2510f6b6e3b7ba9c16195b1348a3653aa7e91c4ef38` |
| `poly-elem-add-lat3` | sim 37018 | pass, `checks=422 errors=0` | `2762b63556ea5c771ddf217ef8d7af83505b59b5544e5e4d05c31c4f8a335d96` |
| `poly-elem-add-lat4` | sim 37027 | pass, `checks=422 errors=0` | `b895818af0c009abaf1c29cdf301dd87e0a1a088a8eb78f600878ef32bb8b464` |
| `poly-elem-sub` | sim 36961 | pass, `checks=422 errors=0` | `c9203797143526c5398bb413f48ae8740c98b6ede53f3e470904d1ff05526770` |
| `poly-elem-sub-lat3` | sim 37019 | pass, `checks=422 errors=0` | `2949134e26e9477b9e3d340313b54faab08d0689498fcaf02f64c622823a54e2` |
| `poly-elem-sub-lat4` | sim 37028 | pass, `checks=422 errors=0` | `e61c8300571e9eb0d22d3ace10dd4f7f33799c029559bc62bb2d9680b2a93ec0` |
| `poly-intt-0` | sim 37004 | pass, `checks=3147 errors=0` | `e36f16ed645d4b5525105c7113c6e2d99b789f8b3ec8062ea420bd987171f4b2` |
| `poly-intt-1` | sim 37005 | pass, `checks=3147 errors=0` | `4a844f228eceafda26bae21f71f4401d7bb58ce3a01c060f65b02f9c54e1395d` |
| `poly-intt-lat3` | sim 37014 | pass, `checks=3147 errors=0` | `366917797ec40911ff2f87e8c3a4d1435d8bbf66299de7bafb362a2d9103271d` |
| `poly-intt-lat4` | sim 37023 | pass, `checks=3147 errors=0` | `32d81633cefd12df49e6f4e8921fa8da98bc7a6644f50f3e7b124428456320d9` |
| `poly-modaddsub` | sim 36955 | pass, `checks=4 errors=0` | `8e481545939f5817be25af6da740a71ccde21697d7864d21f511230524f47c9e` |
| `poly-modmul-0` | sim 36956 | pass, `checks=3 errors=0` | `6bb89614139b4e34d3efc55332357ebb262f9efcb8349f8b0cb2b90376fbb9df` |
| `poly-modmul-1` | sim 36957 | pass, `checks=3 errors=0` | `8b6e09dd7631c9a75048f603c153e90fe7270a02bd8d1cd17e1b2a200cfd787b` |
| `poly-modmul-2` | sim 36958 | pass, `checks=3 errors=0` | `b39ace3e744994cca551b98089d723ec0bfe9955d9e56e39184f7021fc1762c7` |
| `poly-modmul-3` | sim 36959 | pass, `checks=3 errors=0` | `df2f283a01cd33fdfe987a06c2a5c812ef0a7f50969fdcaf88e0d0698c65bc8a` |
| `poly-ntt-0` | sim 37002 | pass, `checks=3147 errors=0` | `76bd625dec2e61b97d55533a42f47a0608623e9d8c4594f7060a292e1f0ec39e` |
| `poly-ntt-1` | sim 37003 | pass, `checks=3147 errors=0` | `de29bd0677e762c36900487f5318f47c10e407d3bf16ce42e502a6683734f090` |
| `poly-ntt-lat3` | sim 37013 | pass, `checks=3147 errors=0` | `e4142da5927b625381ba8fd052d9653906b5227e9503dc1881dfbbc78a22ea17` |
| `poly-ntt-lat4` | sim 37022 | pass, `checks=3147 errors=0` | `8522d4f2432ba0b5e92e6984b91ab79a6d38df247f0c24a7ad560d7cbc7ed468` |
| `poly-ntt-roundtrip` | sim 37006 | pass, `checks=1402 errors=0` | `7d3783fe97722b3ed6c6e2b7f264d6195ca820f3cd6361443452b8737d459917` |
| `poly-ntt-roundtrip-lat3` | sim 37015 | pass, `checks=1402 errors=0` | `aa63c62ac6bcfcdc6f22d9a30556ba0e485769e86f98924a4fd5b202bf4bd1d9` |
| `poly-ntt-roundtrip-lat4` | sim 37024 | pass, `checks=1402 errors=0` | `104125398725c72055a56ee08e5bb99614768d4717613445ba0e6921ddc3db9f` |
| `poly-rom` | sim 36483 | pass, `checks=511 errors=0` | `99ea235bbfbf867cdc2edd9cc217ffbbed828016bcbbc7282f310ba33ade08e5` |
| `poly-sample-ntt-reject` | sim 36969 | pass, `checks=620 errors=0` | `05d20665d42d3af95940ab778c2dd93bfd046f10104a9c1c559af18872c9c113` |
| `poly-sample-ntt-seed` | sim 36967 | pass, `checks=1802 errors=0` | `1448a1e95b0e49912d778737706cc52dd83998a68e6b2e60f88517eee97fe472` |
| `poly-sample-ntt-stall` | sim 36968 | pass, `checks=502 errors=0` | `eee91b34d16b4141b8b1e79afc0b028247ac1675f8656b6c5a479237b9fc95e2` |
| `poly-trace-basemul` | sim 37011 | pass, `checks=3275 errors=0` | `6d06955b8c77878fbaac9762d8d4bad3c6acc29d9afabcfc1bf6a6390d53d9f3` |
| `poly-trace-cbd` | sim 36966 | pass, `checks=1091 errors=0` | `e53219d27ddd33eb688e8cb8a2575c8a5be4dbfb75dd0bbde9af6139645908b8` |
| `poly-trace-elem` | sim 37012 | pass, `checks=2987 errors=0` | `bde1edcbb857288d4aede929347089cabc71165afbe1fd6fb820b431629988e7` |
| `poly-trace-intt` | sim 37008 | pass, `checks=571 errors=0` | `565445b443566903a6532aa3ff2e52b8c387598f9784b0d6b31c3bf083a6cc6d` |
| `poly-trace-ntt` | sim 37007 | pass, `checks=851 errors=0` | `e2efae7fa5d3b590f635cad96e51f96ba325f7b6f2350dca9c58e7557bec99ae` |
| `poly-trace-sample-ntt` | sim 36970 | pass, `checks=2027 errors=0` | `610a610827f2eb5d7bee8eabb1365827dd9730fe629ce763496a85825e7d5c54` |
| `poly-uvm-basemul-acc-nist-s0` | sim 36977 | pass, `checks=4944 errors=0` | `e5fa9dce37470952a832ed49c748970cc377b6ae840cabc2ef7a632799c1bd50` |
| `poly-uvm-basemul-acc-nist-s1` | sim 36978 | pass, `checks=4780 errors=0` | `edeec8a25798df7ac951ad529242af7de81378a17ecc87fee8247999ad51b249` |
| `poly-uvm-basemul-acc-nist-s2` | sim 36980 | pass, `checks=4780 errors=0` | `92a777ca9af8696bf1f3b4c60fdda9709dfddee31b452c55b98045a8c3663f2f` |
| `poly-uvm-basemul-nist-s0` | sim 36975 | pass, `checks=7277 errors=0` | `e3dfed2b1a94a64b11e9c62c48a02ff5732d9573a156ebb41fc7856ca145ef19` |
| `poly-uvm-basemul-nist-s1` | sim 36976 | pass, `checks=7222 errors=0` | `6dd44222560132d91d072f4f586908f14746a107ef5d9838c4751f6080262f78` |
| `poly-uvm-cbd-nist` | sim 36986 | pass, `checks=7552 errors=0` | `d67d7676fbe8e4442cdb9a939ee8ec2a43c781e1f04e5d196a27d0a9fd3db79b` |
| `poly-uvm-elem-add-nist-s0` | sim 36981 | pass, `checks=6504 errors=0` | `6f0f1521589d86a3a61835685b9a6ff89066a84e391368aafa996b88cc9e48b8` |
| `poly-uvm-elem-add-nist-s1` | sim 36982 | pass, `checks=6310 errors=0` | `8ea79a0b492b56423b449c2ffd2cee53e89a16152df85a6721329c504db4c1ba` |
| `poly-uvm-elem-add-nist-s2` | sim 36983 | pass, `checks=6310 errors=0` | `be1ea4a032fa69b2f453b36e30222450d19b579224b7365193a553d02ffbc4b1` |
| `poly-uvm-elem-nist-s0` | sim 36984 | pass, `checks=4283 errors=0` | `08794de6ea6281e145eeb16381830573a0ac7dbcf168eb628325749739a054e7` |
| `poly-uvm-elem-nist-s1` | sim 36985 | pass, `checks=4282 errors=0` | `f66ef9d1e0ad886900751a1e996d6421b8cceb69e43f7a93dd0b6a16821c9f5b` |
| `poly-uvm-intt-nist-s0` | sim 36973 | pass, `checks=2255 errors=0` | `d80abb396d0f27127c79a5cafaf21436575f87f05b8296378dbfaf815c2a191a` |
| `poly-uvm-intt-nist-s1` | sim 36974 | pass, `checks=2254 errors=0` | `1e645eca7092e1731141eae7a11ee2a4d9c48716b86682694b39a9cf278d02e7` |
| `poly-uvm-ntt-nist-s0` | sim 36971 | pass, `checks=2885 errors=0` | `698d9ed48cbbf9d605a7b012fb3edcac50cad0c124a106b2da3ab73d5fcf50ee` |
| `poly-uvm-ntt-nist-s1` | sim 36972 | pass, `checks=2848 errors=0` | `a64058353c0e34c7f3eb1f182ce935784bf811d3aac35e9b936c98dcd673e6ff` |
| `poly-uvm-rand` | sim 36988 | pass, `checks=3532 errors=0` | `f60b883a3b1ec9556789968f61dd548660ca949ada9e5fba7638ec46932f3a40` |
| `poly-uvm-sample-ntt-nist` | sim 36987 | pass, `checks=9850 errors=0` | `f2cb97648b89e7379ce1754f9c925a0051af2c78c803c23db20b627c62f2ef0b` |
| `prov-secrets` | host 37038 | pass | `52e8fd7c9756c3092ebe5fb7aa7de0f4f2175350d8f3ac6c3c2680fcd758587e` |
| `reuse-lint` | host 36486 | pass | `013ca50c270554ef29e7ac028fb719571b3c63f96f813837cf462d2ddd1dd423` |
| `secret-scan` | host 36487 | pass | `e2ff53f2d74c0cdb24e8f30add77ef248aac1f57736a47b4edae41d2f75ade87` |
| `tls-apps` | host 37042 | pass | `b0fe37df739447664d09d82a7f7493bbaebfd1c4c4282452856beee77e28f71b` |
| `tls-interop` | host 37043 | pass | `a6df997050feb2a6021ed1b62aa7c2201e022c9e675d11ced14e8ed5cc93c48c` |
| `tls-kit` | host 37040 | pass | `562089fc0275a8d0fbfa929a3adab6d478dbb289598314940b77db0172148c71` |
| `tls-kit-apps` | host 37041 | pass | `7b29d1bd0a9a82f8785c2df64718cf5365e993075ff2d27d84d344086d9d9129` |
| `tls-negative` | host 37044 | pass | `cf250e68001f23d69c93b90690275e14219a6218eaec74bb41c1b5ca58c97183` |
| `tls-stack` | host 37039 | pass | `602ed166f93c8ed339dcb58dab443aef7a797b9d8816f9d911214f2a4447b99d` |
| `uart-check-test` | host 37046 | pass | `5bfb40215d958dca6a4341cef1ebfb90f4bc5fd164f4381201004993fe362032` |
| `uvm-smoke` | sim 36480 | pass, `checks=64 errors=0` | `0a581f0298a4c4eafba64fbc7192c6bdc50dddec67b6dae8508ed87cedb49d99` |

**The negatives,** each red for its own reason:

| Job | Run | Result | Log sha256 |
|---|---|---|---|
| `neg-cluster-junk-live` | sim 37130 | red as designed: `answer word` | `a08d6ec77816aa1089bd74ea0fe3c27c2d3778a1c31119281803e193f49b8cc4` |
| `neg-cluster-ni-leak` | sim 37129 | red as designed: `NONINTERFERENCE` | `ffa561a0f4dce94584ffa664ba0b9acbbc261fa798d1f856ea6eb775c00ccdcc` |
| `neg-dma-plain-corrupt` | sim 36922 | red as designed: `CHECK FAILED` | `2edb0fa44dca81bfdb5d9952972c9ccc6dbc1c880cba70e9cbe03b281a798e71` |
| `neg-dma-plain-leak` | sim 36921 | red as designed: `NONINTERFERENCE` | `abd1756ba037dbddd87dee953a4a781ab434089abef26b147432332fccb9c719` |
| `neg-dma-uvm-corrupt` | sim 36924 | red as designed: `DMA_DATA` | `65a386f4fa290910ff71386ad23d497775f3df5800e11f387474808d998c94b3` |
| `neg-dma-uvm-leak` | sim 36923 | red as designed: `NONINTERFERENCE` | `1e0ac699321dca6f3be553b02f2cf44567bb71896354e0a4698a07595ec912e5` |
| `neg-mlkem-clr-nogate` | sim 36936 | red as designed: `late 11: no beat is offered in the cycle after the clear` | `bdfe34ca3ed1c5e01282a39002fc81674a8f4f679153031343d049ee1c20d97d` |
| `neg-mlkem-ni-leak` | sim 36933 | red as designed: `NONINTERFERENCE` | `4aaba9c5fe7cd45e6f5386bb7868857307b0508bd8a822b4f404571b4b4a7d59` |
| `neg-mlkem-ni-norole` | sim 36930 | red as designed: `twin B's role checker watched the slot writes: 0 cycles` | `4d8e97995e42c2b0f6a09bee365edcf4dcbf7513c372db54dfe691a6c72e542a` |
| `neg-mlkem-prog` | host 36925 | red as designed: `PROG_CHECK FAILED encaps c equals NIST` | `691922b1b3bb5fb9d1c6291c6e8c2c528739520e50053a5f3822ea0c10a37eaa` |
| `neg-mlkem-rom-badlat` | sim 36935 | red as designed: `RD_LAT 5 is not supported` | `6220e005f5813fe9f25701e2eb9e3c1c50d130f490e72064f56a4c3d81281103` |
| `neg-mlkem-sys-corrupt` | sim 37125 | red as designed: `KAT_WIRE` | `a331b68bfb9419f0b7c1ed9da0d03faa33b248f03b57ac7ad88603dc91109ce4` |
| `neg-mlkem-uvm-flip` | sim 36927 | red as designed: `KAT_MISMATCH` | `940843bfa83845140eb5ec7b3e45a35e774c867d0bcf4abc5d2c0b8725559872` |
| `neg-mlkem-uvm-leak` | sim 36926 | red as designed: `different latencies` | `3ced68e0d370562833f4aeac944478cf86f8b42f336731392053a19d9e2a2443` |
| `neg-mlkem-uvm-leaknext` | sim 36932 | red as designed: `MLKEM_TIMELINE` | `769ba76bfb643194091a6c856aaf1078f659435800c86b02521df4c42fb433ad` |
| `neg-mlkem-uvm-mask` | sim 36931 | red as designed: `OWNER rule 0` | `9c4305cf154e7817c5400d7f3fb310b6e278f28f19f2ce5c17b56e892267f74e` |
| `neg-mlkem-uvm-norole` | sim 36929 | red as designed: `the role checker watched the slot writes: 0 cycles` | `76ea2a4a0bef1f2b70dcc6399edc35626c6a496dbc45e26844a05382f65a5eba` |
| `neg-mlkem-uvm-nowipe` | sim 36928 | red as designed: `a job began with 0 of 1 owed wipes done` | `c2a3128a0bc66a76c6ed5128c87adfb0c73619e550689d87f99498abb2ef365e` |

**New tests seen to fail first,** on scratch commits that aren't in the branch (tags `evidence/ss-7d-red-1` to `-16`):

| Job | What was wrong there | Run | Commit | Failed with | Log sha256 |
|---|---|---|---|---|---|
| `mlkem-prog` | the new status added, the generated header not regenerated | 36336 | 471f655, `-red-1` | `mlkem_prog.py --check` finds the old header | `91fef482e79efc5aea086b86584005f4b714768c4cc6468c85642dd1db0ba3ec` |
| `cluster-rate` | the cluster's data registers not cleared between words | 36324 | afe0c68, `-red-2` | `at the end: … stayed in the data registers` | `999d1a99fa7533262dc148e48b429bcd0a4407a73be23d47d88679e68c4b3efe` |
| `dma-regs` | the new register test on the DMA without ENG_* ports | 36332 | 0dbedf1, `-red-3` | doesn't elaborate: `PortDoesNotExist` | `c866fa6667ce80c03a10f143718e757e8c0774109b5acde3d329703d1cf782f0` |
| `mlkem-sys-smoke` | the new system bench on the image with one engine | 36334 | fa625f2, `-red-4` | doesn't elaborate: no cluster to look into | `e0264b2f7384d29b6c01f8fedda434112bdf9aa20471430ed52b9272508139f2` |
| `mlkem-sys-engines` | the scoreboard told that no job may be faulted | 36335 | 175cb6d, `-red-5` | `ENGINE_FAULT, but no engine was reset`, 26 times | `715762e85c302b2bb3e56d584ef8b50a5dc5348a6064c1af27d7bb36fe0cb55f` |
| `sw-build` | the retry's tests on the old library | 36327 | fcc20b3, `-red-6` | `a retried op's output is right` | `937b73b12d40a415b46ef9f4fac31724342a845036befad7c2291cd95910a5f2` |
| `sw-build` | the engine registers' tests on the old library | 36331 | 6fa5d0e, `-red-7` | doesn't build: `ss_ring_dbg_eng` is missing | `1ede7c56fc47f1b6e6515d9323f69bf82b128811bcf04537fbd36f58fe43b458` |
| `sw-build` | the review's tests of the retry, on the library before the fix | 36373 | c10bb9d, `-red-8` | `the retried answer is for the input as it was` | `d878db4885624aec94a76ad96ce40cee6052ff2fa24bbfdb463412a643c438b1` |
| `sw-build` | the driver before it switched every engine on | 36374 | 7b6ec2c, `-red-9` | `eng start: a new driver switches every engine on` | `d23dcebfa9704b445240aec24a1537d0f87f5d278e781ef9cd9768969c2e93ed` |
| `cluster-resets` | an engine's reset marks none of its jobs | 36454 | 50bc242, `-red-10` | `resets hit only 0 of 96 jobs`, and 8 reports from `ss_cluster_rst_check` | `d6b4a1cc5b3ce68000ee4afc0e28d91121217ca998d9f1b120cfd4ad1ee65e26` |
| `mlkem-sys-smoke` | only engine 0 is used | 36458 | e1cbf99, `-red-11` | `engine 1 answered 0 of the last 7 jobs` | `b97416211a9381032f54c6a6168d6bc5910cd87cfa63cf71cbe1c7eec0223a52` |
| `cluster-resets` | a reset doesn't poison a half-loaded request (the checker's rule 2) | 37080 | ba1882b, `-red-12` | `a half-loaded request isn't poisoned`, at all 6 such resets | `fc40adb8c423ffdbf32ca0f848d51015cab6fa99ef6c52e5ea01002ca0c424c6` |
| `cluster-resets` | a request's first word is stored as word 1 (rule 3) | 37082 | 9692fb7, `-red-13` | `the first word to arrive is word 1`, 3 times | `118371b4b61d90d1f28869f421827fe42972d34863c24d93096eff73736ab223` |
| `cluster-resets` | a finished answer's bank keeps its write port selected (rule 4) | 37087 | 65449d1, `-red-14` | `output banks … hold an answer and are written`, 3 times | `8aa6f76a7e4cf6e511b10d0de5c81351a452ead2efc9ea18b551a7e2b3f62e3b` |
| `cluster-ops` | every key check says "good" | 37089 | e0ba194, `-red-15` | `status 00, expected 01` and `02`, for all 64 bad keys | `85a067efef0232d3431d64b0d1429254292b728d057868088ffdd7116a567a4f` |
| `cluster-slow` | an answer doesn't end a row of deadlines | 37119 | 8d39b10, `-red-16` | `engines off: 00000001, and by their deadlines 00000000` | `8dd8bbea685c72847c9e1ac862b1ba65a8df29deb9d1b316267f47922ef735d9` |

Rule 1, that a reset marks the engine's jobs, is `-red-10`. In `-12`, `-13` and `-14` every answer was still right, so only the checker sees these faults.

**Five more red runs were mistakes in the bench, not in the design:**

| Job | Run | Commit | Failed with | Cause, and fix | Log sha256 |
|---|---|---|---|---|---|
| `cluster-resets` | 37074 | b3700c9 | no reset met an arriving header | the bench aimed by a signal that was still high from the request before; it now waits for the next free bank (5e8818c) | `b09cf1f63ec479429e4951d5c238e1a5194953051f7c413aed221ef88b1230c8` |
| `cluster-ops` | 37076 | b3700c9 | engine 5 was never given an encaps; all 224 answers were right | which engine gets a job is up to the dispatcher; the bench now sends more of a kind until every engine has done it, with a limit (713890d) | `0ad940db11bf2f0ecfa436280ff38ca3e67d7bb92f8aa9489812ce93c1ce94c0` |
| `cluster-slow` | 37105 | 713890d | `no engine has three deadlines in a row yet`: engine 0 was off | the bench ruled out what chance allows. 37111 has the same traffic and shows it: engine 0 gave one answer and then passed three deadlines with no answer between them, so it had to go off. The bench now predicts which engines are off (b7634f8) | `6408253a1c65d6dce2c1ac652c123914269b2a30177874ebfb3dcc174a3e0fb2` |
| `cluster-slow` | 37111 | 7531164, `evidence/ss-7d-diag-1` | the check above, and `engines off`, once | the diagnosis run. Prediction and design agreed in every cycle of the traffic; at the bench's own engine reset the prediction was one cycle early | `f94e4c05034e1245dcd0dcbb0835c15f11e7bba6e536effebc94262da03ee90e` |
| `cluster-slow` | 37114 | f6ab464, `evidence/ss-7d-diag-2` | `7 deadlines answered 16 jobs, and each answers one or two` | a new check counted wrongly. With every engine off, a job is refused at once, and the bench took those answers for a deadline's. They are now left out | `1a12477f356f4e04faf98c62bdf0c5374b3e70e69070dee89d9abb2fdee1ecf0` |

Four more runs of `cluster-slow` are on earlier versions of that bench, and show nothing new. 37112 (e3efb79) and 37116 (4c4bf85) are red for the reasons of 37111 and 37114. 37113 (8ca58ea, on e3efb79) and 37117 (dd14baf, on 4c4bf85) are `-red-16`'s fault, caught there too. Tags `evidence/ss-7d-diag-3` (8ca58ea) and `-4` (dd14baf); log sha256 in that order: `6e7fbe11e1b28595c5e3974048e0f5f27bef6d0a03150ba85de7be92626c7e4a`, `69ce666a998b7bf1221df675048e36ce22a950ba2f1c5b9621dd3d90bba565b7`, `628f77c1773971208adf2f81f91dbea1375d306bd8288a5812f9abfbfc93c765`, `7cf80c46f47c05b667da0e7833af0851024b7004ca8b7cc72a95db6fd07a9631`.

**What this doesn't show:**
- **The claim on the card.** PCIe, driver and host are not in the 752 cycles. The driver path alone carried 180,073 jobs/s on loopback (7.C), so the engines should set the limit; 7.E checks that.
- **An engine reset on silicon.** Libero doesn't time what leaves a flop through its reset pin. `clr_trace.py` shows where such a change can go. That a late address can't harm an answer already finished rests partly on **an assumption** about how the fabric's LUTs switch, which we found in no Microchip document: `rtl/cluster/README.md`, "What a late address can do".
- **Soft resets 61 to 400 cycles into DMA traffic, in the DMA's plain bench.** On RyuSim 2.4.3 the wait before each reset in `verif/dma/tb/ss_dma_tb.sv` ends too early (#1014). Two more older waits are cut short in the same way, but they only space out interrupts (`verif/pcie/tb/ss_pcie_irq_tb.sv`) and register accesses (`verif/dma/uvm/ss_axi_mst_driver.svh`). All three run again when RyuSim 2.4.4 is pinned, in a PR of its own.
- **Power.** Every request's words go to all eight engines, and one keeps them. ss 9 measures what that costs.
- **A card on which all engines have failed.** It doesn't come back by itself: every operation returns `EIO` until software resets the engines (`rtl/cluster/README.md`, "When an engine fails"). No kit run has shown that yet.

**What 7.E and ss 9 take from here:**
- 7.E starts with image 1083 (one engine, 7.C's DMA), so that a fault there is the DMA's and not the dispatcher's. Then build 1086.
- The driver's interface is UAPI 5: tools and driver must come from the same tree.
- If every operation returns `-EIO`, read `ENG_STATUS` first.
- **A kit test for the engine reset:** thousands of resets over all eight engines under full traffic, every answer compared with the expected bytes, and no wrong answer with a good status. It can find a fault but can't prove there is none.
- ss 9 can switch engines off with `ENG_EN` to measure power for each engine.

## ss 5.C results

Plan 1785, the engine behind the DMA. Nothing in this section ran on a card. Plan 5.D did that: "ss 5.D results".

### Tasks 1-5: the KAT tool, its bench script and the shell's seam

None of these needs the engine's RTL, so they ran before 5.B merged.

| Job | Run | Commit | Log sha256 | Result |
|---|---|---|---|---|
| `bench-build` red (Task 1) | 26555 | dec0878 | `e043d18bd8cb33184772c4771117fcc8bea89e85994d1d41a362cb6deabbe4b5` | fail as planned: no `mlkem_kat.c` |
| `bench-build` (Task 2) | 26556 | 63b10c5 | `7f87252745bebe9e1b81ee199ff5a3e966138e564a0a0a625395a177e883ed1c` | pass, `MLKEM_KAT_TEST tests=16 failed=0` |
| `bench-build` red (Task 3) | 26557 | 588804e | `1252e51b4d30f9d6a62575501c31037b06275aac77b7f08bbd59ec4d9376f522` | fail as planned: `ssmlkem-kat` is a stub |
| `bench-build` (Task 3) | 26558 | 724023d | `5cfa3757d81735b1ba98b65881cb2c4e3fdf4ef4d53ab5892552fa5c9cb62873` | pass: every mode `errors=0` on the fake engine (`nist` 167 cases, 1,630 checks), and a loopback card fails |
| `bench-build` red (Task 4) | 26559 | 8049ee0 | `0f68906260a0cde2437c1df3c334e91d9965317f9ecb625e12066c70b3e76699` | fail as planned: no `run-mlkem-kat.sh` |
| `bench-build` (Task 4) | 26560 | 9ba16d4 | `5b1be6302f55d85740cbd32bcca43f2051d55526bfb334e8187f4f01e9ebea1c` | pass in 21.9 s: `run-mlkem-kat_test.sh`, and `run-loopback_test.sh` unchanged |
| `lint-sv` (Task 5, `SsPcieUser`) | 26561 | a102c9a | `83f8fcd83f2a9397ed0f5804e9ca96970f3a2fd6696cc118070a8e99f3799e26` | pass, 0 violations in 48 files |
| `pcie-regen` (Task 5) | build 939 | a102c9a | `572ece99b47acbf78d69882ba6742dc3b4d8c4a58cba43d21d4f1da636a86ddc` | timing **met**. `ci/run` judged it fail, as planned, only because the committed flow lacked `SsPcieUser.sv`; after `ci/flow write`, `ci/flow check pcie-regen --build 939` matches. `.job` sha256 `a144ba298ff18b604dcec569582ddcfb48546f92528a85720c699e1b7a550855` |
| `lint-sv` (Task 5, `pcie-diag` header) | 26562 | 397314f | `54b25eb54ab3435926ebcbc4d89119050d3cfb252cb9a5489f6d2e80ebad60dd` | pass, 0 violations in 48 files |
| `secret-scan` at f745f53 | 26564 | f745f53 | `a8d70f922ceba7f718e8c1b54fd1d1cf6850d327c34255903b915a1199e338eb` | fail, a false positive: `generic-api-key` read `mlkem_kat.c`'s list of NIST vector file names (`keygen.hex", "...`) as a key and its value. No secret was there |
| `secret-scan` after 6c6a351 builds the names instead | 26566 | 6c6a351 | `4062a885c7c805c18bb0656e085fbfe1b575b376749aa936ad868ede4d4fe286` | pass, rules unchanged |
| `bench-build` with that change | 26567 | 6c6a351 | `a50f8c2de3b0fe0f241b6983d7a0a42b1fa1def2a469095ed4d8a06b8a50d3f4` | pass, the same cases and checks as 26560 |
| `reuse-lint` | 26568 | 6c6a351 | `18c8cb1d925e26ac32306c722ea4648cd7f846c7196b858e1313ee210006fd62` | pass |

The fake engine is ss 5.A's program model, not the RTL: these runs test the tool. No card has run it yet.

**Build 939 against 932.** The seam adds only wires, so the two should match:

| | 932 | 939 |
|---|---|---|
| Worst setup slack `clk_axi_100m` / `clk_tl_80m` / `clk_tl_125m` (ns) | 3.475 / 10.802 / 6.767 | 2.816 / 11.220 / 7.185 |
| Worst hold slack, same clocks (ns) | 0.074 / 0.077 / 0.077 | 0.072 / 0.078 / 0.078 |
| Setup and hold checks, constrained / unconstrained | 5,333 / 0 each | 5,333 / 0 each |
| DFF, LSRAM, uSRAM, carry cells | 2,074, 10, 11, 1,301 | the same |
| 4LUT | 3,874 | 3,759 |

The 115 fewer 4LUTs, more than the plan's "few cells", come from the synthesis mapper. The
compiler's log differs only by the new `SsPcieUser` module and the order it reads the files in. The
mapper then holds the same 1,581 registers at every pass, but its timing-driven passes take another
route: 10 iterations in 932 and 7 in 939, duplicating different register-block and H2C logic. The
0.66 ns less setup slack is on the same 100 MHz clock and leaves 2.8 ns. PF_PCIE's initialisation
data (`Design_Initialization_Data_Report`) is identical. Build 939 is evidence only and was not
programmed: the kit's loopback image stays 932.

### Tasks 6-10 and 12: the engine behind the DMA in simulation

The system bench (`verif/mlkem/sys/`, described in `verif/mlkem/README.md`) puts `fpga/mlkem-image/SsPcieUser.sv`, the file the bitstream is built from, behind the real `SsDmaTop`. Jobs go in and answers come out through host memory. All sims ran RyuSim 2.4.3-88c1df4.

| Task | Job | Run | Commit | Log sha256 | Result |
|---|---|---|---|---|---|
| 6 | `mlkem-smoke` | 30217 | b267840 | `08605c4a3a67eb30d118d801677a4b0a74a60066b6d1b4c96875e3cef5b84918` | pass, `checks=89 errors=0`; the role checker watched 45,504 cycles with a slot write |
| 6 | `neg-mlkem-uvm-norole` | 30219 | b267840 | `83613b5513c39dfc40c28286ad8580995117d424ca8217ed4b32424b59f184c3` | fails as it must, `checks=89 errors=1`: with the role checker blinded, "the role checker watched the slot writes: 0 cycles" is the only error |
| 6 | `dma-smoke` | 30220 | b267840 | `f8165b36cbfe816b79f0bcce57e0ee0506a4d5a0ba555bba45b96d0a5c272989` | pass, `checks=10693 errors=0` |
| 6 | `neg-mlkem-ni-norole` | 30221 | b267840 | `9bdd9cdb2b022bc0b40d75328f7e055b4bc6b647350b42737203217cf9e99a30` | fails as it must, `checks=59 errors=1`: the same for twin B's checker alone (twin A's saw 66,432 cycles) |
| 6 | `mlkem-uvm-ni` | 30309 | b267840 | `e5eaaf8f0c0675dca01d66738da7eb13a9390ade6e24fd4f02f31c8f773ba1a8` | pass, `checks=59 errors=0`; 66,432 on each twin |
| 6 | `mlkem-uvm-errors` | 30315 | b267840 | `1efe77e160205e00cb8ed7694890fefdf6feeda9c137af3b5da776c75ba66e7c` | pass, `checks=133 errors=0`; 63,598 |
| 6 | `mlkem-uvm-nist-s0` | 30316 | b267840 | `35c55ec1666f257ef94dd3d518c2f0f8d36e46ceade5ddc9e7bfa71b3e3c9574` | pass, `checks=486 errors=0` |
| 6 | `dma-sg-random` | 30318 | b267840 | `1f1fd27e3ce89c5d34d83f15bd656ad47ee5991115b0d0cc0a8c52ea1f3e44af` | pass, `checks=415867 errors=0` |
| 6 | `dma-ring-wrap` | 30387 | b267840 | `6ed7398c02d7588f634497368ffdfaaec0bc2123bfb269c784c702ef0bc59815` | pass, `checks=26835 errors=0` |
| 6 | `dma-backpressure` | 30487 | b267840 | `7a6cb934e51a50a7d9e9926cdade94189626501551ac2c97f3efb9c6785c53ad` | pass, `checks=11048 errors=0` |
| 6 | `dma-errors` | 30510 | b267840 | `d0270850bffc5516aebdb47c3053405a7b0e0f905acc4462d9a9b907195a847f` | pass, `checks=15255 errors=0` |
| 6 | `dma-noninterference` | 30511 | b267840 | `44ce53528698b1d69ca38707e8472f2456a4cf12ecf898b1c54a72b5f9bf7b7f` | pass, `checks=40003 errors=0` |
| 6 | `dma-irq` | 30513 | b267840 | `3c6fd81e465c8aef5c2087f61ededb4fec793740b1a5770a0b668bc49649a1e1` | pass, `checks=64376 errors=0` |
| 7 | `mlkem-sys-smoke`, red | 30225 | cd8001c | `27d64109237bd3b292468c96d23c194cabddb2d28f5502f8e006fd7e5b1dca10` | fail as planned: the only error is the unknown module `SsPcieUser` |
| 7 | `lint-sv` | 30235 | 886f6aa | `d69382043bc4f17075640d7e7753b9ff1276709644b8b612097f8824ec76aca1` | pass, 0 violations in 62 files |
| 7 | `mlkem-sys-smoke` | 30308 | fd4f133 | `ac59417485bd2253d731eb4e98785ebee974f54a92d9dfb3bb2cfa84ff60b6c0` | pass, `checks=14407 errors=0`; traced; 105,660 watched write cycles; `decaps` and `decaps-tampered` both 14,557 cycles, before and after the soft reset |
| 8 | `mlkem-sys-nist-s0` | 30517 | 650c598 | `4c23aefe977c49b692a39f673c87b34ed04dc17e39730ec99a75bb0f2de36506` | pass, `checks=33504 errors=0`: 42 of the 167 NIST cases |
| 8 | `mlkem-sys-nist-s1` | 30518 | 650c598 | `81ca69ad3888bdad5a39b649efe97e10ce904a995261209e950eac86093d26ed` | pass, `checks=32385 errors=0` |
| 8 | `mlkem-sys-nist-s2` | 30523 | 650c598 | `419fe3c6c602f8c39fdfdefc75b8eec71321e182193f4a021eb11cdd19af9022` | pass, `checks=32385 errors=0` |
| 8 | `mlkem-sys-nist-s3` | 30552 | 650c598 | `04cb7ba3f82d905261e76ce45911934318d06213af298d8ae6d02b58f91e452e` | pass, `checks=31606 errors=0`: 41 of the 167 |
| 9 | `neg-mlkem-sys-corrupt` | 30514 | 650c598 | `57d86430bf95f141040ec67b112dd02f6cf68aa33d8f9ec8ee006c4e795c4488` | fails as it must, `checks=14407 errors=892`: one `KAT_WIRE` ("the request on the wire (keygen) is not the one sent") and 891 `DMA_DATA`, the flipped bit and the different answer it led to. Traced |
| 10 | `bench-build`, red | 30237 | 5dda691 | `344560852c64e7ae677a82ad21e286ede4f592d432df4ceb099bf85e2f00b2f2` | fail as planned: `fpga/mlkem-image/components differs …`, no copies yet |
| 10 | `lint-sv` | 30238 | 650c598 | `a8999e77d56693644e4b3fb63f6604c6fef4b0c6189a861f719659f04b71ed47` | pass, 0 violations in 62 files |
| 10 | `reuse-lint` | 30239 | 650c598 | `3b01633bde247077f0eb4e433fe33090de6cfbb0c32b3df9e8c32e9a8458036a` | pass |
| 10 | `disclosure-check` | 30240 | 650c598 | `0f1349b2c8d58b2644b82b355de7eac908e26fc6629396b1d49272f2799f0268` | pass |
| 10 | `mlkem-ct-greps` | 30241 | 650c598 | `f2cbf4badf3799207d6648535b488db16d172bddccf98ab161d3d233300494f1` | pass |
| 10 | `bench-build` | 30242 | 650c598 | `807eba194ed3400cbe133bc9360c0fb65113a0afd36b5be083191310878f732f` | pass |
| 12 | `mlkem-sys-smoke` | 30675 | 13566c7 | `fda302cb774bcb5f68ad9ffa5e6f2dd7214d7258ea69edaca7f7bf7b755d9bc0` | pass, `checks=14407 errors=0`, untraced: 133 s of simulation and 0.4 GiB, against 500 s and 4.4 GiB traced |
| 12 | `neg-mlkem-sys-corrupt` | 30674 | 13566c7 | `c5c6e8cde09fa46b73e73d3f7cf7823ba6f8fb9e0ddaed6b0e069c889e8396a1` | fails as it must, untraced: `KAT_WIRE` again |
| 12 | `mlkem-ct-greps` | 30673 | 13566c7 | `a01ad37393cea33c8df75b4ff7846330b75d28060f3b286f9d83751bd4808c91` | pass: only D1 and D2, with the engine image's `SsPcieUser.sv` included |
| 12 | `disclosure-check` | 30672 | 13566c7 | `5cc1cb6e00b06e34c5101cb0bd174d1f499e79196d34cc16e818e8ec203e5a71` | pass |

**Every NIST case passes through the rings**: the four shards check all 167. Each operation took one latency across all of them, the same as in the engine's own bench: keygen 7,359 cycles, encaps 9,841, decaps 14,557, ekcheck 413, dkcheck 394 (without SampleNTT's public cycles). A warm shard takes 7 to 7.6 min, so four stay inside the 8-minute rule; s0's run was longer because it compiled cold.

Task 6 moved code that existing benches use, so its reruns show that nothing changed for them. It also closes PR #68's review finding 2: every engine test now requires that the role checker watched more than 10,000 cycles with a slot write, and the two `norole` negatives show that check fail.

### Task 11: the engine image, `mlkem-image`

`fpga/pcie`'s shell with one ML-KEM-768 engine behind the DMA, both on the 100 MHz AXI clock. **Timing is met.** Two builds, both Libero 2026.1, **both superseded by build 1050** (next section):

| Build | Commit | What it is for | Verdict | Log sha256 | `.job` sha256 |
|---|---|---|---|---|---|
| 1032 | b0344f1 | generates the flow, committed as `fpga/mlkem-image/flow/build.tcl`. Don't program it | met, worst slack 2.455 ns | `d8bb9ac7224b9641ae7e1bc8361d7a52b8201875ea09a4369d1a98e412c0aa25` | `7f26c7b0f947c12972899cebb8600f99476805c84038cf8f85b3ed6dfce2dc47` |
| 1035 | 13566c7 | **superseded, never program it**: it has the soft-reset fault PR #84's review found (below). Built with its flow committed, and the flow didn't drift | met, worst slack 2.455 ns | `d5395be350d4aab68d308e5e2e39a6c539fd12666fbd5a7638d09123dad52fc6` | `fa8ef61d6f6318562f00297ab6859f63005fdbf73c70c38aa32cd62e87a5d8ba` |

The two builds' timing reports, pin reports and utilisation are identical; only the `.job` hashes differ. Build 1035's figures, kept for comparison:

| Figure | Value |
|---|---|
| Worst setup slack `clk_axi_100m` / `clk_tl_80m` / `clk_tl_125m` | 2.455 / 10.814 / 6.779 ns |
| Worst hold slack, same clocks | 0.042 / 0.071 / 0.071 ns |
| Setup and hold checks, constrained / unconstrained | 16,723 / 0 each |
| SDC errors (synthesis, placer, timing), combinational loops, violating paths | none |
| 4LUT, DFF, Math, LSRAM, uSRAM | 26,902 (9.0%), 9,802 (3.3%), 46 (5.0%), 6 (0.6%), 78 (2.8%) |
| BAR0 ID | `0x5353504300000003` (SSPC v3) from `rtl/dma/ssDmaPkg.sv`, read in the system bench, and on the kit in run 518 ("ss 5.D results") |

**The size adds up.** The engine alone (build 1018) is 24,079 4LUTs and 67 uSRAMs, and the loopback shell (build 939) is 3,759 and 11. The image has 26,902 4LUTs in build 1032, a little less than the sum, and exactly 78 uSRAMs. Its 6 LSRAMs are the engine's 4 and the DMA's 2, because the loopback FIFO's 8 are gone.

**For ss 7:** the worst `clk_axi_100m` paths run from the Keccak client's FIFO read pointer (`u_hio/f_rd_q`) to the Keccak state (`u_perm/o_state_sec`): 7.28 ns, a minimum period of 7.41 ns. It is the path class that limited the engine alone in build 1018. Libero's report lists five paths per clock, not the ten plan 1785 asked for. At 100 MHz a DECAPS takes 166 to 167 µs by the cycle model, above the portal's 150 µs; ss 7's faster engine clock carries that claim (design 1738). This build makes no speed claim.

### PR #84's review: the soft reset and the DMA

The review found that a soft reset could leave the DMA waiting for ever (finding 1): the engine's `o_tvalid` fell through a reset pin, a path Libero doesn't time. `SsMlkemClrGate` fixes it. `rtl/mlkem/README.md`, "The soft reset and the DMA" explains the fault, the fix and what the evidence below shows; "Reading a word just written" covers the RAM question the same review raised.

**The runs that count for the merge are at fa2bea0**, the last commit that changes RTL (attributes only); they are in "Queues out of uSRAM" below. The table here is the evidence of how the fix was made. f6b2fba was the last commit that changed logic. All sims are on RyuSim 2.4.3-88c1df4.

| Job | Run | Commit | Log sha256 | Result |
|---|---|---|---|---|
| `neg-mlkem-clr-nogate` | 30823 | bac054a | `1d96fd139effc7d2b02f52dd3b1d6addf5e27deedda16b94e10438c55ead5050` | fails as it must, on the first commit, before the gate was in the RTL: the DMA took 8 bytes of a dropped answer (status word `a0000e18` instead of `a0000e10`) |
| `mlkem-clr` | 30825 | bac054a | `a24d916db5c25c1916cf6d07ac645913d1ba3fa8567e05d8d3a6b2785fb03c8d` | pass, `checks=372 errors=0` |
| `mlkem-clr` | 30860 | f6b2fba | `9a0f0ffa313a399448c6ba59b0fc30081493bddcc22bef66f5ea489f4fcb66d6` | pass, `checks=372 errors=0` |
| `neg-mlkem-clr-nogate` | 30887 | f6b2fba | `6f33ff84b9b26d1aeb05a125fb266e62b009c2861b38479a4616e3c482a0dd83` | fails as it must: without the gate a beat is offered in the cycle after the clear |
| `mlkem-top` | 30905 | f6b2fba | `ca47d3336e2a431bedcdb4ef679c0c2226423415af347f5594c62942712814f6` | pass, `checks=34 errors=0` |
| `mlkem-smoke` | 30906 | f6b2fba | `e8afc90eeb5fae9e6ac41ad5fb464f8dd0ecdbaa86d903ffdca77634fa514ff8` | pass, `checks=89 errors=0` |
| `mlkem-uvm-ni` | 30914 | f6b2fba | `bcc0d5d37cebcb0101efda02d926821f1e782997f7ea3a1a6936f6496323ea49` | pass, `checks=59 errors=0` |
| `mlkem-sys-smoke` | 30913 | f6b2fba | `99051edd0787101ff33bfb779942398faa55a56c627cec3035604ab4db20775d` | pass, `checks=14407 errors=0` |
| `neg-mlkem-sys-corrupt` | 30915 | f6b2fba | `15c5edf15b2cd28c52a019fceec331a20bc9a63747a53bfd91a2b11d996fc235` | fails as it must, `errors=892`: one `KAT_WIRE` and 891 `DMA_DATA`, as in run 30514 |
| `mlkem-sys-nist-s0` | 30968 | f6b2fba | `a4b46ece2694a4b76ea3c7c7f4e88f00a7ab5dc12d419b15e9fcc5e7f1cfb778` | pass, `checks=33504 errors=0` |
| `mlkem-sys-nist-s1` | 30992 | f6b2fba | `8ad75e45b031da0c0698ce2f0459a48e3a8aed2c83a4bd725ed86d247c09a1fb` | pass, `checks=32385 errors=0` |
| `mlkem-sys-nist-s2` | 30993 | f6b2fba | `483cd81e10a45cf74e93472fa28abb550118ca3a6121d641bdcd74b37f8909a6` | pass, `checks=32385 errors=0` |
| `mlkem-sys-nist-s3` | 30996 | f6b2fba | `e77764db8a90ed5a4ad0c8eb99f9e835feb79f9c0b2342b5ceef992675ce34a2` | pass, `checks=31606 errors=0` |
| `mlkem-sys-reset` | 31035 | 5636c90 | `b140ecd409b666eae9b11980cbb7ba23f722f8ed971595a9f08eb7232d11fe9e` | pass, `checks=9701 errors=0`: a soft reset at each of five points of an answer, and a good decaps after each |
| `mlkem-ram-collide` | 31033 | 5636c90 | `1a5622405e3ffa93d6ee59176a56892869f949b9a88d8bb8173fb984de47c440` | pass, `checks=486 errors=0`, with every read on the write's own edge corrupted: 43 to 377 such reads per memory |
| `mlkem-ram-next` | 31020 | 5636c90 | `664e6f822fcfbc46bd111d177720c4d1af728cb6ed9b7a0418ab9a1dc8db9518` | pass, `checks=486 errors=0`, with every read one cycle after a write corrupted. The seed file had 78 and 53 such reads and the slot halves 43 to 498; no answer changed |
| `lint-sv` | 30920 | 5636c90 | `754dc339e7e218faf8dffba76bf3b724badc51ae214f189d42b8e8c69cff2fd5` | pass |
| `mlkem-ct-greps` | 30921 | 5636c90 | `47e46ffdb64199a0c0c7220d9d2dd7769fce2f17c79c4bff7110b386a4b9d2ee` | pass |
| `reuse-lint` | 30922 | 5636c90 | `cd1ddd162ab5b8c3de44ca33addf2a643dd7db82f5417a98a7c16f944f59c892` | pass |
| `bench-build` | 30923 | 5636c90 | `4159f31fa5143142ee8028dedbd18d60632c7647da3b4779781190b638913230` | pass |
| `disclosure-check` | 30865 | f6b2fba | `a8ea043f7feefb625da2e9a71e148d67656938dfe3ce654da29b45fe8e319e5c` | pass |

**`mlkem-ram-next` stays in the nightly set**, because it is green: the engine does read words of the seed file and the slots one cycle after writing them, but no answer uses that data in these 42 NIST cases.

**Neither `mlkem-ram-collide` nor `mlkem-ram-next` has a red run.** They test the claim that no answer uses such a read, and it held the first time, so there was never a failure to show. A green run alone would then look the same if the corruption did nothing. The evidence that it acts is in the logs: each memory prints a `RAM_HIT` line with its hit counts, and those are counted by the same signal that corrupts the word (`hit` and `next` in `verif/mlkem/ram/`). The `next` count also rises without the switch, so `mlkem-ram-next` needs one more thing: its log shows `+ram_next=1` on the simulator's command line. What this doesn't show is that the bench would notice a wrong answer; `neg-mlkem-uvm-flip`, on the same bench, shows that (run 29512).

| Build | Job | Commit | What it is for | Verdict | Log sha256 |
|---|---|---|---|---|---|
| 1040 | `mlkem-image-async` | 05dc048 | first try | **failed**: the image met timing, then SmartTime crashed (segmentation fault) in the extra report `constraints_coverage` as text. The flow no longer asks for it | `b0bd9164f10bbd96786db29dfdea4626413253ce69233587003a62e32eef1071` |
| 1041 | `mlkem-image-async` | 369d57b | timing through reset pins, and the netlist after place and route | pass; no SmartTime command failed | `32a041fbf052d0fb67c78b3c1771a79b347d91a85f7e80b8c6c7ecb7287e1c1c` |
| 1042 | `mlkem-image` | 369d57b | **superseded by build 1050, never program it**: its queues are uSRAMs, and nothing says how soon a word just written can be read from one | timing met, worst slack 1.613 ns; the flow matches `build.tcl` | `e5b24d4762d19e2e908f470ca619233ae7a5fbe5c87dfd37cce485744702f873` |

**Build 1041's report describes build 1042's image.** The two have the same fabric digest (`fce79654bb69e39fee08e8128977ede37498432dd2aa546339927d3397350e8d`) and entire bitstream digest (`a3c3b1e43e1e146de9131f67d5f76e93e42ca297ae24262bced916b2e4fac4b6`), and their setup, hold and violation reports don't differ in any line but the date.

How to read build 1041's artifact: its log's summary line for the worst corner is below, one entry per group of paths. `async_control` has paths in at a reset pin (`ALn`), so the option worked. `usram_write` is **not** evidence: none of its paths starts at a write clock.

```
ASYNC_LINES paths_slow_lv_ht.rpt c2h_read:lines=1285,ALn=0,W_CLK=0,R_DATA=451 seed_read:lines=2895,ALn=0,W_CLK=0,R_DATA=2061 fr_read:lines=2847,ALn=0,W_CLK=11,R_DATA=69 slot_read:lines=2855,ALn=0,W_CLK=0,R_DATA=2061 hio_read:lines=3415,ALn=0,W_CLK=0,R_DATA=10 reset_to_dma:lines=3063,ALn=10,W_CLK=11,R_DATA=87 h2c_read:lines=851,ALn=0,W_CLK=0,R_DATA=73 async_control:lines=3535,ALn=10,W_CLK=0,R_DATA=114 lq_read:lines=3367,ALn=0,W_CLK=0,R_DATA=10 usram_write:lines=2451,ALn=0,W_CLK=77,R_DATA=573 engine_to_dma:lines=3063,ALn=10,W_CLK=0,R_DATA=39
```

#### Queues out of uSRAM (fa2bea0)

A queue's word is read one cycle after it is written. In a uSRAM that depends on a time that neither Libero, its documentation nor Microchip's datasheet gives. So every queue is now flops or LSRAM, by synthesis attributes: `rtl/mlkem/README.md`, "Reading a word just written" has the reasoning. `SsDmaFifo` is shared, so the loopback image's next build has its attributes too.

An attribute can't change what a simulation does, and the counts below equal those of the earlier runs. All are at fa2bea0, the commit the builds were made from, on RyuSim 2.4.3-88c1df4: every engine and system job of PR #84's fix, and all of the DMA's own jobs.

| Job | Run | Log sha256 | Result |
|---|---|---|---|
| `neg-mlkem-clr-nogate` | 31885 | `917b894b4784a5f014c8f717efafcb0674353b54ff24c744118d3b36d00ba24f` | fails as it must: without the gate the status word is `a0000e18` instead of `a0000e10` |
| `mlkem-clr` | 31886 | `2f27435a19a9a7a771780e41f61a6a61da42ba7635dd39b34491565ecb760384` | pass, `checks=372 errors=0` |
| `lint-sv` | 31887 | `23eed6300fd99eacd466f78982d290d828fe1f7bc2560d4bac8c1cc8f3c604b0` | pass |
| `mlkem-sys-reset` | 31888 | `e1c8c58b110dfeb7428baea5ae21226a73e862c390f2b66b790335867d01267d` | pass, `checks=9701 errors=0` |
| `mlkem-sys-smoke` | 31889 | `4f87e804bced1122d57a0ece4b931371e80096b6ffbd24c0d29bb9b48a19a41f` | pass, `checks=14407 errors=0` |
| `bench-build` | 31890 | `cb8605d8a769405d7b0a5024948b3e0ca57a6312960ca9ddb09657ac73196042` | pass |
| `reuse-lint` | 31891 | `e368488fa1c4fef4342908bb8b1d4a57fb30c7518cd1cdd06befe422d3772ecf` | pass |
| `mlkem-ct-greps` | 31892 | `91862407398e18793372c6ae6f9aa26b0241503756f4ffb17be36971ae4892b1` | pass |
| `dma-plain-fifo` | 31893 | `48c31d8cf3fe2bb24e805a82ff354397364ca14e82ffdd0d70a95e54106a5b57` | pass, `checks=176340 errors=0` |
| `mlkem-top` | 31894 | `214dcda3980bf7f796f5d75bd7910e7c6247885fcbf3bf3c35583855699a55e5` | pass, `checks=34 errors=0` |
| `mlkem-smoke` | 31910 | `342f40baac3fcf1539f16459105d8b964ef3d99b0541e952ff3a1846c856a859` | pass, `checks=89 errors=0` |
| `mlkem-uvm-ni` | 31912 | `632fa607b1440d915415bf45875247d3998f148b7cad011363320ff9f6ca1a08` | pass, `checks=59 errors=0` |
| `mlkem-sys-nist-s0` | 31913 | `2d8a729a2f625d557f8d64fbdb83a810cf4a3b936baba836194bcb609efd2990` | pass, `checks=33504 errors=0` |
| `mlkem-sys-nist-s1` | 31914 | `0569dea58520b7a1327108ed6fd7b8700b81e761e02479c4d0db814d9d124365` | pass, `checks=32385 errors=0` |
| `mlkem-sys-nist-s2` | 31915 | `e073796da856c604914ca2e303dd5cc94eab5cc750b199e3076bdf3851e6fdb9` | pass, `checks=32385 errors=0` |
| `mlkem-sys-nist-s3` | 31916 | `6a0358b207b0df765a40881b2ecf629370491853178f48ce0edfc5358ba0e259` | pass, `checks=31606 errors=0` |
| `dma-smoke` | 31918 | `3810dfa589e99321258dc26c9acb811e4b8c7dc4dbeaa521d331f6430e8e6e7c` | pass, `checks=10693 errors=0` |
| `dma-sg-random` | 31919 | `bb849fd68b7958e34bbcea85b1cbd8d5460bae85bf0573d5b872ba039eba30b5` | pass, `checks=415867 errors=0` |
| `dma-ring-wrap` | 31920 | `2fe08f615a16333853b0ebe7400b713126b59b24993fa0fd2aaf7adec6d9ab38` | pass, `checks=26835 errors=0` |
| `dma-backpressure` | 31921 | `0774d5223c67df79a735160d6cdfd7fbaed32f9a192324f9a7ca0c7153bab0ce` | pass, `checks=11048 errors=0` |
| `dma-errors` | 31922 | `d281bb514ce518b03de1b0b448ea77182d9db68a67929f263b11dbb2915a5967` | pass, `checks=15255 errors=0` |
| `dma-noninterference` | 31923 | `183d238deb342d85d77a88f751249ab9e3df2f8d433d0f0851f943f97668d405` | pass, `checks=40003 errors=0` |
| `dma-irq` | 31924 | `8119ff07e4885326c5cfa585bbe4ab7c367e63a920fc776b48d5b47d013d7068` | pass, `checks=64376 errors=0` |
| `dma-regs` | 31925 | `3fcf503beb16adc670c4239b86f215119907e4a3cc0fa7658ebda41478a6b672` | pass, `checks=290 errors=0` |
| `dma-plain-smoke` | 31926 | `4dfd61641ec685a3b0c3ec8814dbfff635f62d830fb99dafa63e13d5d4a26ebf` | pass, `checks=4138 errors=0` |
| `dma-plain-sg` | 31927 | `95e3c463512964afe4b7c42a748e5b88342168b4d79fe3aae61934fc32949b85` | pass, `checks=160138 errors=0` |
| `dma-plain-wrap` | 31928 | `98e80faf4a9254b71dfd467097aa7e7ab26655bb368ce30593842d08f2368a54` | pass, `checks=10767 errors=0` |
| `dma-plain-backpressure` | 31929 | `77c791e78fd81ee2e3277babd2787e159968999dadf20e13052a2f4b9244b6e5` | pass, `checks=4299 errors=0` |
| `dma-plain-errors` | 31930 | `45bd8611ce697607c230ae9d242081a2be8356b25fadf0546fa56e7bb7e15f27` | pass, `checks=6550 errors=0` |
| `dma-plain-reset` | 31931 | `097bfd23483c8e648dea1fb3211448ca7bb59781996379a122046e229346e6a3` | pass, `checks=38297 errors=0` |
| `dma-plain-rollover` | 31932 | `f2a5b62dc1d59735316f7e93b623453327714adb75709850450285d673766bb8` | pass, `checks=659834 errors=0` |
| `dma-plain-regs` | 31933 | `4e6a1bb4acf26084b6bea91eab831eafd631ccdfdcc55b070a1e1ae0c2b2fd68` | pass, `checks=233 errors=0` |

| Build | Job | What it is for | Verdict | Log sha256 |
|---|---|---|---|---|
| 1049 | `mlkem-image-async` | timing through reset pins, and the netlist after place and route | pass; no SmartTime command failed | `134c6b93c6ee897d7da3c1c891e2b31c0635df701bef72cc542139de74b73679` |
| **1050** | `mlkem-image` | **the image on the kit** since run 518 (plan 5.D) | timing **met**, worst slack 2.209 ns; the flow matches `build.tcl` | `152ea85f27bebcb0486e5d0189bc1227a588a19cd405874f0016a64a717fb0df` |

**Build 1049's report describes build 1050's image.** The two have the same fabric digest (`a58721b6bb01dcf2c0a299fdefc923b5ba6a47883be476b97d48a40f67094ce3`) and entire bitstream digest (`7b2815058a12f537f8519f59bf09ca6f05707702d4d7ec837f0961881376bf9a`), and their setup, hold and violation reports don't differ in any line but the date.

What 5.D and 6.D take from build 1050, in place of the 1035 figures above:

| Figure | Build 1050 | Build 1042, for comparison |
|---|---|---|
| `.job` sha256 | `3c59da3d92a12f539de67d4dc860160ce2f94ce442ef8e0cab730f6e107736c6` | never program it |
| Worst setup slack `clk_axi_100m` / `clk_tl_80m` / `clk_tl_125m` | 2.209 / 10.835 / 6.800 ns | 1.613 / 10.812 / 6.777 ns |
| Worst hold slack, same clocks | 0.069 / 0.078 / 0.078 ns | 0.069 / 0.072 / 0.072 ns |
| Setup and hold checks, constrained / unconstrained | 19,368 / 0 each, 3,774 of them recovery and removal checks | 16,766 / 0 each |
| 4LUT, DFF, Math, LSRAM, uSRAM | 27,619 (9.2%), 11,171 (3.7%), 46 (5.0%), 10 (1.1%), 52 (1.9%) | 26,829, 9,872, 46, 6, 76 |

The change costs 1,299 flops, 790 4LUTs and 4 LSRAMs, and frees 24 uSRAMs. The worst path is still from `u_hio/f_rd_q` to the Keccak state, and it got 0.6 ns faster. One build of each can't separate the change from placement.

**The netlist trace** on 1049's `SsPcieTop_ba.v` (`python3 fpga/mlkem-image/flow/clr_trace.py <file>`, under 30 s) prints `52 uSRAMs, all in the seed file and the slots; 10 LSRAMs` and ends with `CLR_TRACE pass: 70 pins outside, all payload (2427 cleared flops)`. It must fail on these, and does:

| Netlist | Result |
|---|---|
| 1041's, from before this change | `uSRAMs outside the seed file and the slots`: the 24 that had to go |
| 1049's with `tvalid_g`'s table `4'h8` → `4'hA`: the gate ignores `rst_e_n_q` | `u_gate/tvalid_g is not an AND with rst_e_n_q in this netlist` |
| 1049's with `lq_mem_awe1_0_a2_2`'s table `16'h4000` → `16'h4400`: a write enable of the length queue ignores `o_tvalid` | `not payload`: enables of `lq_mem`'s flops |
| the same, and the cell's type `CFG4` → `ZZZ4` | `lq_mem_awe1_0_a2_2 is a ZZZ4 with a table this script can read`. The script as of e91a42a evaluated cells of unknown types |

The script follows paths through multipliers, since some of ours have no register between inputs and output. What it lists inside the engine is all named in `rtl/mlkem/README.md`, "The soft reset and the DMA".

### What the simulations don't cover

The system bench joins the real `SsDmaTop` and the image's own `SsPcieUser`. Everything outside those two is only built, never simulated:

- **PF_PCIE**, Microchip's PCIe core. ss 4's BAR0 agent and host memory model stand in for it.
- **`SsPcieTop`'s wiring**: which DMA port goes to which core port, the address and ID widths, the clocks and resets. The bench has its own copy of the DMA-to-engine connections.
- **`SsPcieIrq` and the MSI.** The bench counts `o_irq` pulses, not interrupts at a host.
- **The crossing between the 100 MHz AXI clock and the PCIe core's TL clock.** The bench has one clock.
- **PERST#**, and any reset of the link or the device while jobs run.
- **Any delay.** A signal that arrives late looks the same as one that arrives in time. That is how PR #84's finding 1 got past every run above; `mlkem-clr` models it for the one path where it mattered.

The loopback image has the same shell and has run on the kit (build 932). For the engine image, plan 5.D was the first test of these ("ss 5.D results").

## ss 5.D results

Plan 1813: build 1050 on the Splash Kit. **The ML-KEM-768 engine gives the right answers in silicon**, through the real PCIe core and DMA rings. The record, with every command and every capture's sha256, is [`docs/hw/runs/hw-505-528.md`](../docs/hw/runs/hw-505-528.md).

| Bench run | What | Result |
|---|---|---|
| 518 | the `.job`'s hash checked, build 1050 programmed and verified, the card enumerated | pass: 5 GT/s x4 with no reboot, BAR0 ID `0x5353504300000003` |
| 520 | every NIST case | pass, `cases=167 checks=1630 errors=0` |
| 522 | a `dk` with a flipped hash bit, a request with a bad magic | pass, `cases=4 checks=37 errors=0`: both refused, the next job right |
| 524 | 1,000 random chains (keygen, encaps, decaps, tampered decaps) | pass, `cases=4000 checks=41000 errors=0` |
| 526 | 100,000 random chains | pass, `cases=400000 checks=4100000 errors=0`, 151 s |
| 528 | 8,000 soft resets with a job in the card, four good jobs after each | pass, `cases=32000 checks=321000 errors=0 resets=8000 hits=8000` |

- **One cycle count per operation, as simulated:** keygen 6,903, encaps 9,693, decaps 14,545 (tampered ciphertexts included), ek check 405, dk check 386, with the public sampling left out. That is evidence of constant time, not a proof; the argument is the RTL's construction.
- **No DMAR fault, uncorrectable PCIe error or kernel fault** in any run. Each run's guard reads the kernel log only while its script runs, so run 529 read it again for the whole time, programming included. It has two bursts of correctable link errors during programming, and no fault.
- **The resets limit how often a hang can happen; they don't prove it never does.** 0 failures in 8,000 is a rate below about 1 in 2,700 (95% confidence), if the resets were independent, and only for this card at this temperature. For the 5,000 that hit a stuck answer, the case PR #84's review was about, it is 1 in 1,700. The argument for every card is the timing report and the netlist (`rtl/mlkem/README.md`, "The soft reset and the DMA").
- **Not measured here:** throughput and latency. The 151 s include the host checking every answer twice. ss 6.D's `emodes` measure both.

**The guard around the runs** (`sw/bench/kit-run.sh`, `kit-text.sh` and `kit-ready.sh`; `sw/bench/README.md` says what each does) is tested by `bench-build`:

| Run | Commit | Result | Log sha256 |
|---|---|---|---|
| 32088 | 90924ff | **red**: 25 cases fail, because `kit-run.sh` does not exist yet | `6e19f212cbf52c79a9938e46d7337128f2c0943a1fc937f647c0146e147ac6e9` |
| 32095 | 7ebcbb5 | pass: the guard | `6c689832b4380cc36729db0da82f4d84e761a6b3a7a3a6381a0b92b1d85efd3c` |
| 32100 | 9f33c52 | pass: the text as sent, without its comments, fits a Subaya step | `c5402a093905d8f925149a00cbd5b642fae865fe1d877a27b13eda76d3df151e` |
| 32106 | 84b63b4 | pass | `9da61a63a3789710b87bd4577d62215d9691104a50ca9a9c506b3253988a2fc8` |
| 32109 | 51e3fa6 | pass | `f2b17780dfe282ad295d8b3b2e88c605331590c066a66ca00f3cafb46df5e14b` |
| 32120 | fd7499e | pass: `kit-ready.sh` refuses a starved host. **The kit runs from 509 on used this version** | `c594c83b9ca3a0cc1930fa9ab36b1c51ad68a40ea121b777c39626ec094bcd73` |
| 32558 | ad4ee54 | **red**, PR #87's review: the old guard counts an empty, cut or shortened kernel log as clean and misses a lost card, and `kit-ready.sh` takes a line with a figure twice. One failure is only the new case's doing: the fake log has no times, so the old guard blames an old line on the run | `7f029f7ae40dbd0102956ee25cc57ca8dd6f1fdb27fe1a46a1696c025df1be1e` |
| 32572 | 765d6f5 | **red**: the new checks pass, but the longest step is 4,106 of 4,096 characters | `e27ad43d42293d01d8b5756a67d81aec386a5a7c0c496e05cc654137da1b0afc` |
| 32574 | c20a036, tag `evidence/ss-5d-mutant`, never merged | **red**: the guard without the preflight's `tool_running` and link-width checks fails exactly their two cases | `f50aba3c866e219f23c0a08c7c0a5e1f79695e7622962cf6526ab2326bff4a78` |
| 32601 | 991e729 | pass, 68 cases: the longest step is 3,730 characters, and each fault pattern in the guard's list has a case | `ebc79201cc9d92e7e9bfda38775bbd4abcc79d89ae02ead458f227b03cf6831d` |

**The programmed file's hash.** Subaya now records the sha256 of the `.job` it programs (`suya hw show 518`: build 1050's), which it didn't for run 335. That shows afterwards what was programmed. `kit_gate` checks it before, so a wrong file never reaches the kit.

## ss 2W results (RyuSim 2.4.2, the #898 revert)

Design 1748, plan 2W.A (doc 1749). This stage moves SlotShield from RyuSim 2.4.1-44e4a2d to **2.4.2-9b1369c**, takes out the one bench workaround David allowed for RyuSimAlt #898, and re-proves every cited job on the new version. Every run below is RyuSim 2.4.2-9b1369c (`ran_digest` `sha256:737a5234b13457e05440f947e78fbfee4fce78076a74686e9f9295108ea792f3`, the catalogue's and the lock's) on runner-home1 through `ci/run`, one job at a time, at **commit 7597292** (`evidence/ss-2w-sweep`). All 140 sim runs report that version and digest, checked from their `result.json` files.

**What 2.4.2 changes.** It fixes four bugs that gave silent wrong values (#898, #894, #895, #896) and #901. It compiles with NBA elision off by default: the 2.4.1 runs' logs show Subaya passing `--opt=-nba-elision` (for #901, PR #44), and the 2.4.2 runs carry no such flag. A fix to a silent wrong value can turn a green bench red, so every run was compared with the job's 2.4.1 result.

**Baseline.** The pr and nightly jobs are compared with Subaya's nightly on `main` at dfdb01b (2026-12-25, 108 checks, all success; every sim on 2.4.1-44e4a2d). The negatives, `uvm-backdoor-probe` and `mlkem-prog` aren't in that nightly, so they are compared with their last row in this file, which may be on an older RyuSim (that row's section names it).

**Result: no differences.** All 12 `pr` jobs, all 97 `nightly` jobs, all 39 negatives and `uvm-backdoor-probe` pass. Every sim job's `TB_RESULT` has exactly the checks and errors its 2.4.1 run had, and every negative is red as designed, with the counts recorded for it where there are any (for example `neg-keccak-leak` `errors=69` as sim 23280, `neg-golden-poly-trace` `checks=459 errors=1` as sim 23964, `neg-dma-uvm-corrupt` 3 of 10691 as sim 23827). So none of the 2.4.2 value fixes changed a SlotShield result. Nothing needed reducing, fixing or filing, and no RTL changed.

**The #898 revert.** Three bench lines carried #898 reasoning:
- `verif/kat/tb/ss_golden_fips202_tb.sv` was the workaround David approved (8bb5d95). It is back to its original `ct_bad[$urandom_range(8*SS_CT_BYTES - 1)] ^= 1'b1;`, the line that was red on 2.4.0 (sim 12802, `errors=4`). On 2.4.2 `golden-kat-trace` is **green as sim 25395** (`checks=616 errors=0`), and its 32 `TRACE` lines are byte-identical to those of sim 13545 (the workaround on 2.4.0-8545bd4) and of sim 24219 (the workaround on 2.4.1-44e4a2d, the nightly at dfdb01b). That shows RyuSim now evaluates the index once (IEEE 1800-2017 11.4.1), draws the same random numbers, and that the revert changed nothing else. This run is our regression test for #898.
- `verif/poly/tb/ss_poly_tb_pkg.sv` (ss 3.C) used the same dodge. It now reads `ct[$urandom_range(8 * SS_CT_BYTES - 1, 0)] ^= 1'b1;`: `golden-poly-trace` sim 25228 has `checks=9161`, as on 2.4.1, and `neg-golden-poly-trace` sim 25598 is red as designed.
- `verif/keccak/tb/ss_keccak_core_tb.sv` keeps its local `flip`, because the replay label prints it. Only the stale #898 comment changed. `keccak-trace` sim 25403 has `checks=1756`, as on 2.4.1.

**`trace = false` (RyuSim #916).** A traced run's memory grows with its length, because of the FST trace (#916). This is not something new in 2.4.2, and it's why a long job should run untraced. Subaya already has a boolean job key, `trace = false` (sim 8.C), which its checks honour. `ci/run` doesn't go through Subaya's dispatch, so it now passes the key as `--no-trace`, skips the wave fetch, and records `trace` and `ran_digest` in `result.json`. `CI_TRACE=on` traces one run anyway. `ci/run` refuses the forms Subaya refuses for the whole file (a quoted value, `trace` on a non-sim job, `trace = false` with `trace_depth`), so a typo can't break every PR check. `sh ci/lib/sim_test.sh` has 19 cases against a stub suya: 12 of them failed against the old `ci/run`, and all 19 pass now. The libero, toml and flow tests still pass.
- Proof on Subaya, `plain-smoke` at a207e8d (`evidence/ss-2w-trace-proof`, a scratch commit giving it `trace = false`, reverted by 0430a4d):
  - sim 24724 ran with trace off, and Subaya says it "ran with trace off … so it has no waveform" (`1ce248c0f137182b8c1a5b44e7708554b8ecf903257e3f74bf9b6a471230ad05`);
  - sim 24729 ran with `CI_TRACE=on` and has a wave (`4b3bdc3180c73cb8bcc0c9f65dce333899f9fa00ed5b3da4b7d8cec8c33aafe7`);
  - sim 24731 repeated the trace-off case, by mistake, with no wave;
  - at 0430a4d, with no key, sim 24744 has a wave (`91d0fbb117be6eb88075a8bb59fbc56eeacf4629f18afc0b157e66c391458ddb`).

  All four have `checks=310 errors=0`.
- Long jobs: `dma-plain-rollover` is the only sim job over 10 minutes (1600 s on 2.4.1, nightly sim 24248). With `trace = false` it ran in **620 s with a 77 MB peak** (sim 25460, untraced, on 2.4.2), against 1600 s and **12.6 GB** for sim 24248 (traced, on 2.4.1). The comparison is traced against untraced: it measures what the trace costs, and it doesn't say that 2.4.2 itself uses more or less memory. `neg-dma-uvm-leak`'s 932 s (sim 23826) was a cold compile (86 object-cache misses; the simulation itself took 236 ms), so it isn't a trace case.

**Friction (Subaya):** `suya tools set ryusim 2.4.2-9b1369c --mode exact` wrote the lock but warned that it skipped the project mirror sync for lack of project context. Re-run with `SUBAYA_PROJECT=360`, it said "already pinned" and didn't sync either. Afterwards `SUBAYA_PROJECT=360 suya tools list` still reports the project's pin as 2.4.1-44e4a2d. It reports `latest_supported` as 2.4.1-44e4a2d too, though the catalogue lists 2.4.2-9b1369c as supported. Runs submitted from the checkout and Subaya's PR checks read the committed lock (PR #70's checks ran 2.4.2-9b1369c, for example sim 25656), so our evidence is unaffected. A submit from outside a checkout would run the stale mirror's pin (sims 12803/12804). Filed as [subaya-platform #1205](https://github.com/Seiraiyu/subaya-platform/issues/1205).

**Commits.** The roadmap merge squashes the branch, so the cited commits are tagged: `evidence/ss-2w-sweep` (7597292, every run in the tables; 0430a4d, sim 24744, is in its history) and `evidence/ss-2w-trace-proof` (a207e8d). The branch's head after the results was `evidence/ss-2w-final`. Later docs-only heads get `-2`, `-3` and so on (tags never move). Every head differs from 7597292 only in this file and the two `rtl/` READMEs.

**Runs.** Times: the `pr` set took 40 min, the nightly set 5 h 31 min (many cold compiles, #1175), and the negatives 37 min.

`pr` set:

| Job | 2.4.1 (last cited run, result) | 2.4.2 sim | Result | Log sha256 |
|---|---|---|---|---|
| `plain-smoke` | sim 24058, checks=310 errors=0 | 24759 | checks=310 errors=0 | `905965dcb4ca193e1dd4a7cff92d1b12caf30a985faecc09b021f745b94c562a` |
| `uvm-smoke` | sim 24059, checks=64 errors=0 | 24762 | checks=64 errors=0 | `98f48c7ef43a0cb69ff91c6677b96d0933a41e31c6e864df619dfd1708e5436e` |
| `golden-kat-dkcheck` | sim 24060, checks=23 errors=0 | 24826 | checks=23 errors=0 | `d1649a6e63ac5d07b27de13741942c29ff78e764dbbde232500c13d0ba6b66d2` |
| `keccak-perm` | sim 24061, checks=810 errors=0 | 24828 | checks=810 errors=0 | `b70bacad576b0fad66c5b0b11b3cfbcf3a604903a91f2d5354bc365ce8904e43` |
| `poly-rom` | sim 24062, checks=511 errors=0 | 24831 | checks=511 errors=0 | `e4248006d1995340fd90bd4c8e411a1ab390a7a7df454abfabf10af42d69ff29` |
| `bringup-echo` | sim 24063, checks=492 errors=0 | 24845 | checks=492 errors=0 | `bdc366a5ecfe8060af792b6c64ea3d22163fd784b8612c1aeb3de759ade4a091` |
| `lint-sv` | run 24064, success | 24848 | svlint 0.9.3-cd4e620: 0 violations in 41 file(s) | `8bac846617cd378713ff4eec57aaf2b0f8fb049ca1ddb87e60f36dd253006aa9` |
| `reuse-lint` | run 24065, success | 24849 | REPO_CHECK name=reuse-lint result=pass | `587b402063f87075bfb77c6a213a844a15c64aa61c3fd132566bbf0ad7980960` |
| `secret-scan` | run 24066, success | 24850 | REPO_CHECK name=secret-scan result=pass | `6bd25980cf00d964fa2e0082315afddebf6cfdd5ea750c9b8109a557a1c65be3` |
| `kat-regen` | run 24067, success | 24851 | REPO_CHECK name=kat-regen result=pass | `8333fcc9221240574f6f322501b3a7c4a85cfbbb19fa6d30705e61d4cdb7b22a` |
| `bench-build` | run 24068, success | 24852 | REPO_CHECK name=bench-build result=pass | `ed7e0337b988620a6a743a009485711dc325dc2085bc83b60563e0c2e5e8f89b` |
| `dma-smoke` | sim 24069, checks=10691 errors=0 | 24857 | checks=10691 errors=0 | `d6882944038e0c2f08e3e3a1a6aa849ebda19ae9235ec344a65a7f30811cdbb0` |

`nightly` set:

| Job | 2.4.1 (last cited run, result) | 2.4.2 sim | Result | Log sha256 |
|---|---|---|---|---|
| `kat-uvm-stub-nist` | sim 24168, checks=898 errors=0 | 25181 | checks=898 errors=0 | `b403b7ce1a9bfb808f7760d5c3016a5a3fb6a181519ad281486253dd72eeb500` |
| `kat-uvm-stub-rand` | sim 24169, checks=655 errors=0 | 25191 | checks=655 errors=0 | `b70a3e2891a5ad02e20336f28e2d8ee63756ede53b3d8f2864bccd260a23e738` |
| `kat-uvm-lat-unit` | sim 24170, checks=4 errors=0 | 25197 | checks=4 errors=0 | `a8b308a4e59bb7584fdab3e002b09b5947c4174b11ca0257120389068b36c654` |
| `golden-kat-keygen` | sim 24171, checks=53 errors=0 | 25198 | checks=53 errors=0 | `682b0324aab00f59adec5f2ed17a037ea0fe51a7ef32375b9de3c3cf58a4d9d3` |
| `golden-kat-encaps` | sim 24172, checks=103 errors=0 | 25199 | checks=103 errors=0 | `662243a78923b689ad2c13d136cd225e7a7aaa6196a7f1921daf0873e711d723` |
| `golden-kat-decaps` | sim 24173, checks=70 errors=0 | 25201 | checks=70 errors=0 | `6521fb519120e1c42f4099c6c5ec1e54f3138b48103095cb66303052108d248a` |
| `golden-kat-ekcheck` | sim 24174, checks=23 errors=0 | 25205 | checks=23 errors=0 | `2756e7cc4ca5f9543bb1a7e93eea1f63bc9616a846c5e1939062cbcb9f11f595` |
| `golden-poly-roundtrip` | sim 24175, checks=202 errors=0 | 25208 | checks=202 errors=0 | `87efc97de46001acd6f8857712b6a4b72f8dccc040555dfda18e134f3f6104b1` |
| `golden-poly-schoolbook` | sim 24176, checks=21 errors=0 | 25210 | checks=21 errors=0 | `9b56f1b1b2e92417a77d6d972aabf981535b090b6436c509f7b697766ac46cc4` |
| `golden-poly-compress` | sim 24177, checks=4 errors=0 | 25211 | checks=4 errors=0 | `9816616a3f417a62aada12adebaae8dc64c0a26777b6c47be2e94a43dd3c3c5d` |
| `golden-poly-cbd` | sim 24178, checks=6 errors=0 | 25225 | checks=6 errors=0 | `962503cdb721e5819dc8fd956f6704d24b75da26bda667d26b837f29f9ba7620` |
| `golden-poly-sample` | sim 24179, checks=204 errors=0 | 25226 | checks=204 errors=0 | `db398035ba2a35e4afdc3055e873f17e5e480a4d9e970c06003222e358eaf8b3` |
| `golden-poly-trace` | sim 24180, checks=9161 errors=0 | 25228 | checks=9161 errors=0 | `51d090cebbf5d804970af4d7750c111cbb127f8af5f35e0826551a3aa52497c1` |
| `poly-modaddsub` | sim 24181, checks=4 errors=0 | 25231 | checks=4 errors=0 | `811b768c12066cd54cdae7f48ce8513a76c25b5614cd0626d12cdbf730d1b48a` |
| `poly-modmul-0` | sim 24182, checks=3 errors=0 | 25232 | checks=3 errors=0 | `66868d17751fde7fbe6b6b06ed57214f4426615c43cd76a90abd499bd899423f` |
| `poly-modmul-1` | sim 24183, checks=3 errors=0 | 25269 | checks=3 errors=0 | `b4b524c02bb36203dbd7c2fba36a934f73a82e839b2e6bfa9eadd9f3e9227d40` |
| `poly-modmul-2` | sim 24184, checks=3 errors=0 | 25270 | checks=3 errors=0 | `ad38238ac639ead24b92fd59b06a1ab6955cfab13aafefc81c99f9571ccf3472` |
| `poly-modmul-3` | sim 24185, checks=3 errors=0 | 25280 | checks=3 errors=0 | `323e73fead650e691be5a5b66c61f4bf236d2d18a2a4826eaab082bee6a26875` |
| `poly-elem-add` | sim 24186, checks=422 errors=0 | 25296 | checks=422 errors=0 | `9fff6c17644bd05e08e9df531bfe4de37f9c0864f8977a1f420681489ef6c719` |
| `poly-elem-sub` | sim 24187, checks=422 errors=0 | 25297 | checks=422 errors=0 | `b9f8d9c8c3faf126c3abb76ddcde54810b34fe101be44689933a2ad35247b100` |
| `poly-compress` | sim 24188, checks=170 errors=0 | 25298 | checks=170 errors=0 | `3454cbbc5710410e888b76f2b128eb6f871a9decbaa4045276973191f9e5dd6d` |
| `poly-decompress` | sim 24189, checks=26 errors=0 | 25299 | checks=26 errors=0 | `86919a975dee93905b31a87ced9c3c59282827533284902a4d7e75a709ac8d56` |
| `poly-cbd-bytes` | sim 24190, checks=1282 errors=0 | 25300 | checks=1282 errors=0 | `caabc244b69cf0cbee29561c7c7e04ae7320614faf09bac3025a41c33b1ddd28` |
| `poly-cbd-rand` | sim 24191, checks=1502 errors=0 | 25301 | checks=1502 errors=0 | `bd8aaa1bc4276b73a99fb37c7cb6f486d9e54653cc3759cd216712851288006e` |
| `poly-trace-cbd` | sim 24192, checks=1091 errors=0 | 25302 | checks=1091 errors=0 | `ceb642299ebb9a05e44d8ddbe966ee5079740c2f27e2a63212dd4b7504f17bb9` |
| `poly-sample-ntt-seed` | sim 24193, checks=1802 errors=0 | 25303 | checks=1802 errors=0 | `5bb9db33493ca76e26285e73ebde06e986c1c5a5f15012861ef67979d4ea7ede` |
| `poly-sample-ntt-stall` | sim 24194, checks=502 errors=0 | 25317 | checks=502 errors=0 | `69d70edd0b545aa2ffdad1a9c332392c0d0035732fc8b13c41dfa5f17d5e71aa` |
| `poly-sample-ntt-reject` | sim 24195, checks=620 errors=0 | 25330 | checks=620 errors=0 | `2d9ef23a7745434bd78e52eaccb463e827062e87e74ce473f5fa908e361f6ffc` |
| `poly-trace-sample-ntt` | sim 24196, checks=2027 errors=0 | 25331 | checks=2027 errors=0 | `239eff03930cab9f79573055f10d20a4e13b524dad6fcfc671a6adbe3c1aa928` |
| `poly-uvm-ntt-nist-s0` | sim 24197, checks=2885 errors=0 | 25332 | checks=2885 errors=0 | `94de5595624dc0695188bd9d4571fc9138f4de38310c45ff0ab8a0df3aa57f7f` |
| `poly-uvm-ntt-nist-s1` | sim 24198, checks=2848 errors=0 | 25333 | checks=2848 errors=0 | `12bed9afd491344abd0ca640f9b99264c01b9d427ce509c24abba8d907667d1b` |
| `poly-uvm-intt-nist-s0` | sim 24199, checks=2255 errors=0 | 25335 | checks=2255 errors=0 | `11340f3640a8e7be1f622da1655aa0e4eb61303b9241e8d5f421f5b97b839fdb` |
| `poly-uvm-intt-nist-s1` | sim 24200, checks=2254 errors=0 | 25337 | checks=2254 errors=0 | `a0ab036a99396a5b7f8a976718f8d15b38637dbd8138974494e3784f966bd62c` |
| `poly-uvm-basemul-nist-s0` | sim 24201, checks=7277 errors=0 | 25339 | checks=7277 errors=0 | `d32a3b6ab85c46b45ad92576951292c03b1a7c3644d53a707a05d7455a943be2` |
| `poly-uvm-basemul-nist-s1` | sim 24202, checks=7222 errors=0 | 25342 | checks=7222 errors=0 | `8a3367ec2854636be36967b8de4dcfebf2e690d860464a414685e85b264c07f7` |
| `poly-uvm-basemul-acc-nist-s0` | sim 24203, checks=4944 errors=0 | 25345 | checks=4944 errors=0 | `1f583201917a092dc57c55451140c62d8aa322f10a0ef80a6df3c2be1650d82c` |
| `poly-uvm-basemul-acc-nist-s1` | sim 24204, checks=4780 errors=0 | 25346 | checks=4780 errors=0 | `04eb494af211a067e6e1486074f9283708d88526b0d663a5cedd0d24e3d93e92` |
| `poly-uvm-basemul-acc-nist-s2` | sim 24205, checks=4780 errors=0 | 25347 | checks=4780 errors=0 | `3ff2afeafbffc554ad6116483e987bd7b309db77e096ea9c92a8d03ec554d6cd` |
| `poly-uvm-elem-add-nist-s0` | sim 24206, checks=6504 errors=0 | 25348 | checks=6504 errors=0 | `4ab1cfc43483fb278d62a781202edfde0537a0ed6a54d0ef784b47b1547edd75` |
| `poly-uvm-elem-add-nist-s1` | sim 24207, checks=6310 errors=0 | 25349 | checks=6310 errors=0 | `52ce365d387d5c15e3135efe7a1c27cfb9e83ee5d404fbbc06278f5325e90ce5` |
| `poly-uvm-elem-add-nist-s2` | sim 24208, checks=6310 errors=0 | 25351 | checks=6310 errors=0 | `23cc8312dc93244b8757b2d40cd01c47e2a1f0c5771b5a2c46e7081674ee6555` |
| `poly-uvm-elem-nist-s0` | sim 24209, checks=4283 errors=0 | 25352 | checks=4283 errors=0 | `789b16c4bbee780f8d6ee24e279a6223bdee3ce7ef7bd95694111cbc8325453a` |
| `poly-uvm-elem-nist-s1` | sim 24210, checks=4282 errors=0 | 25353 | checks=4282 errors=0 | `40d18466692ee8d40d2bbdb0d34da5d2b0686f9c3cca7fef8f1b3baf164e3559` |
| `poly-uvm-cbd-nist` | sim 24211, checks=7552 errors=0 | 25367 | checks=7552 errors=0 | `e3b227020cbeb30f297c50ced16bb2f7f63149ea97e56b4eafaf67185609ecc7` |
| `poly-uvm-sample-ntt-nist` | sim 24212, checks=9850 errors=0 | 25384 | checks=9850 errors=0 | `d68345dcf2df915d9596da0b8aefcd06968b47cd2de3f60843746e631bda1c31` |
| `poly-uvm-rand` | sim 24213, checks=3532 errors=0 | 25388 | checks=3532 errors=0 | `fde2b0e9f6b612ecf6735f116fc967583eecc6bfe826974f60d2812780e48af0` |
| `golden-kat-sha3-256` | sim 24214, checks=153 errors=0 | 25389 | checks=153 errors=0 | `c7e114f0251328d0da8b67b8a2c18d51d26d6559a2a84c8d2b81f60d5d8dae92` |
| `golden-kat-sha3-512` | sim 24215, checks=88 errors=0 | 25390 | checks=88 errors=0 | `1269bf125b07c97d11e4db2fac7da70f281ebe2f91e40c7447a9f2bf7d7dac95` |
| `golden-kat-shake128` | sim 24216, checks=507 errors=0 | 25391 | checks=507 errors=0 | `2bb8c524b376cb509358178deead76a02249ff7d29610c45766c3bc4216e8ee6` |
| `golden-kat-shake256` | sim 24217, checks=253 errors=0 | 25392 | checks=253 errors=0 | `876d4a9002db6fbef94e5341d8d9850d873093920a445650fd78443e12c158fc` |
| `golden-kat-f1600` | sim 24218, checks=44 errors=0 | 25394 | checks=44 errors=0 | `bab17ba3746e0b3a6c31803eab5e223627f9eccb3831371b59b65862687b97cb` |
| `golden-kat-trace` | sim 24219, checks=616 errors=0 | 25395 | checks=616 errors=0 | `39b865e850a025ff4ad26be23025b968faa11eabfa5b427e24555ec857c7ba45` |
| `keccak-sha3-256` | sim 24220, checks=459 errors=0 | 25396 | checks=459 errors=0 | `094f081a9ccd9f10545738cd2861e2dacedaf074c6432508728ffa23a64a22e5` |
| `keccak-sha3-512` | sim 24221, checks=264 errors=0 | 25397 | checks=264 errors=0 | `ded65869b290e96aa83ab47cddb432a7abd84454c427acdd41459fd642747eaf` |
| `keccak-shake128` | sim 24222, checks=1521 errors=0 | 25399 | checks=1521 errors=0 | `6cd3fde8d410116f7fcca46ecb912c8f5bda77c99d3fb6328a873fe542521c7f` |
| `keccak-shake256` | sim 24223, checks=759 errors=0 | 25401 | checks=759 errors=0 | `074eae7636c1e137718ec0fae37407488aa7c43bd905c5222fa0c1543ef4d882` |
| `keccak-trace` | sim 24224, checks=1756 errors=0 | 25403 | checks=1756 errors=0 | `3a6c5da655b1065dd031ee70a2817a7d71ec14f47d73abd6efa4ec2bf1309294` |
| `keccak-rand` | sim 24225, checks=733 errors=0 | 25405 | checks=733 errors=0 | `3652a5464a508928a5f2fd7787e15fd95fb08527009ee4c930804851c19f398e` |
| `poly-bank2` | sim 24226, checks=65 errors=0 | 25408 | checks=65 errors=0 | `536b06c295709dc19018bc9d8222100dce495b05f79297c32e2081f13aa32cdc` |
| `poly-ntt-0` | sim 24227, checks=3147 errors=0 | 25411 | checks=3147 errors=0 | `74c6ff80c39a48a2810919b3a1727a2a6b533a8b1e9d937e7196c5d6d83017bd` |
| `poly-ntt-1` | sim 24228, checks=3147 errors=0 | 25413 | checks=3147 errors=0 | `c591a536b47209a0d77771703cc7cc8476b2c48c6787764cdada35625b55b320` |
| `poly-intt-0` | sim 24229, checks=3147 errors=0 | 25419 | checks=3147 errors=0 | `4bbf2463f354a20d6174c3828d68b9154eb34974b0a4c1c026afc454b7ffc5f0` |
| `poly-intt-1` | sim 24230, checks=3147 errors=0 | 25425 | checks=3147 errors=0 | `89ae5b6d701d79e5273e8b07903f52ee93b8b10807b27a4680176dde635e7385` |
| `poly-ntt-roundtrip` | sim 24231, checks=1402 errors=0 | 25431 | checks=1402 errors=0 | `8e6a71c19d00995fc86433df36cae7d1800559a5d3f828ec0661530a0528fdee` |
| `poly-trace-ntt` | sim 24232, checks=851 errors=0 | 25433 | checks=851 errors=0 | `2d6c3e6fb10bc9fd0a922c6d2a2cf9e69beaf8f15ce68b39bc53e57d509110ca` |
| `poly-trace-intt` | sim 24233, checks=571 errors=0 | 25434 | checks=571 errors=0 | `9432d06ea9e8cb701da5bdc9867048642c2c2fd6e9c3cff8d53c5c2206845ec4` |
| `poly-basemul` | sim 24234, checks=1218 errors=0 | 25436 | checks=1218 errors=0 | `2ea30df060a160772b55e3c948657a0b03c967ed52867aee192b4548e8faeab3` |
| `poly-basemul-acc` | sim 24235, checks=1218 errors=0 | 25438 | checks=1218 errors=0 | `c8b16312b6697a63f9ec38773230ddca4730415c3eebf0fc8f261d33b100858f` |
| `poly-trace-basemul` | sim 24236, checks=3275 errors=0 | 25442 | checks=3275 errors=0 | `6af63f7cae158ba56c283636193e6be557742ec0c380867da4f763b474054183` |
| `poly-trace-elem` | sim 24237, checks=2987 errors=0 | 25445 | checks=2987 errors=0 | `d43079e241638a9dcc871df119c8ab381916f6ffffda559f9f39d0d84c96b060` |
| `bringup-banner` | sim 24238, checks=1690 errors=0 | 25446 | checks=1690 errors=0 | `a4917c09bed8a5f2a06b96f53cb480a32f15d2963086261436e7c0d0e2abdfa9` |
| `bringup-echo-during-banner` | sim 24239, checks=436 errors=0 | 25448 | checks=436 errors=0 | `626d372667fef0431e2f3bcd323d08c9a176eda65117365840c1b40db0d51c8e` |
| `dma-plain-fifo` | sim 24240, checks=176340 errors=0 | 25450 | checks=176340 errors=0 | `9e856d2ba33b81a54649b2b7db64e7cfcf2e13af0f5d8d319a387d444f0a4fe8` |
| `dma-plain-regs` | sim 24241, checks=233 errors=0 | 25451 | checks=233 errors=0 | `a7db8118005df9ac82b1f8d8f5ac7a188e900ebcb6e93fe1d8227509efaf63c8` |
| `dma-plain-smoke` | sim 24242, checks=4138 errors=0 | 25453 | checks=4138 errors=0 | `a8a56a0e790827efa931b08b94b6de7cbd51f759a2e63a2e42e54f31fa774013` |
| `dma-plain-sg` | sim 24243, checks=160138 errors=0 | 25454 | checks=160138 errors=0 | `ea16f97aaf75b89f69fbfc142681595a39065a4961673fdf8cd5b9d74209c9a9` |
| `dma-plain-wrap` | sim 24244, checks=10767 errors=0 | 25456 | checks=10767 errors=0 | `e34bdd863c6bd219351d20527d6407561fe7442af3dc4bc5f943062f68393359` |
| `dma-plain-backpressure` | sim 24245, checks=4299 errors=0 | 25457 | checks=4299 errors=0 | `4ce79526284860b2a997891f8fad222b6e9b79491cd20a3f3509aecbd405d1f5` |
| `dma-plain-errors` | sim 24246, checks=6550 errors=0 | 25458 | checks=6550 errors=0 | `0558f76b08303295106a71ea143308a7805366c0b8994476ccd2a617bfe41154` |
| `dma-plain-reset` | sim 24247, checks=38297 errors=0 | 25459 | checks=38297 errors=0 | `a7a765733160ac26798e9d0a1efa42e8cb593e2f09a76b1db294d4e12de3642d` |
| `dma-plain-rollover` | sim 24248, checks=659834 errors=0 | 25460 | checks=659834 errors=0, trace off | `a3d20282e470ab8045e38478f07acf23ffe81f0a3e41d498402237b3aae6125c` |
| `mlkem-prog` | host 24612 (README) | 25462 | REPO_CHECK name=mlkem-prog result=pass | `e25a4c619a794a5fb3674afe65cab442ae2db0c01db2d9e5b8fce0cba5226d1c` |
| `uart-check-test` | run 24249, success | 25463 | REPO_CHECK name=uart-check-test result=pass | `81a42baccd1857b7cd3261f2011e0fa3c9f2584df15b2b07fe66c6cf215f7cd5` |
| `keccak-uvm-sha3-256` | sim 24250, checks=907 errors=0 | 25464 | checks=907 errors=0 | `aeff4ac98b12da9fbb1493943672ff56c35510174bbf6cb803079fcb9d36ffe1` |
| `keccak-uvm-sha3-512` | sim 24251, checks=517 errors=0 | 25467 | checks=517 errors=0 | `d267a9ed131cb8a5cd359090a2035e5fb51ac166fa24d02b50e650e26835e30f` |
| `keccak-uvm-shake128` | sim 24252, checks=3008 errors=0 | 25468 | checks=3008 errors=0 | `2747007d0872da2f08cf1e9328ce788d11af47d038d19f452e29e49ef86a3129` |
| `keccak-uvm-shake256` | sim 24253, checks=1482 errors=0 | 25470 | checks=1482 errors=0 | `205ee26a7de1735d2c664d7728f3b3d862e0c2f70c04fde7b28197daddeb3577` |
| `keccak-uvm-mlkem-keygen` | sim 24254, checks=2206 errors=0 | 25471 | checks=2206 errors=0 | `f54cd507e227ffa66cc64ea0764b02f85a48371f6f28e9eb6dced43bd6be9c0e` |
| `keccak-uvm-mlkem-encaps` | sim 24255, checks=4656 errors=0 | 25472 | checks=4656 errors=0 | `76f454c83db2b3a15b6ac2b5d305b4058873660d0c96aa761f007b45f03fe56e` |
| `keccak-uvm-mlkem-decaps` | sim 24256, checks=4790 errors=0 | 25473 | checks=4790 errors=0 | `84567062810806d50c7c014ebc4c7beab58a38a436d99f1f83c40d96d1d9096e` |
| `keccak-uvm-rand` | sim 24257, checks=1433 errors=0 | 25474 | checks=1433 errors=0 | `41e95adca9e94357e3d3e7919b678c67232487a53fb94cf5a3f0ac4ba6c048e4` |
| `dma-regs` | sim 24258, checks=273 errors=0 | 25476 | checks=273 errors=0 | `b2eb93fd86859cc0d621628351a86debceea2bce81235e65c9d3f6f34dc06227` |
| `dma-sg-random` | sim 24259, checks=415867 errors=0 | 25477 | checks=415867 errors=0 | `978ac2d6a04703bdc91734117fd7d2ce461cbba5e5acc6c358cef163c2c4d10e` |
| `dma-ring-wrap` | sim 24260, checks=26835 errors=0 | 25479 | checks=26835 errors=0 | `30e0c66c9c9b91e7488f74789d2ce03f9c0e709d24ab86dc11b7e8dfb4c6a5c7` |
| `dma-backpressure` | sim 24261, checks=11048 errors=0 | 25480 | checks=11048 errors=0 | `6cfa427e1ec51f43471acb956399ce2e6806ace4cc2189433be55c3869279b58` |
| `dma-errors` | sim 24262, checks=15255 errors=0 | 25481 | checks=15255 errors=0 | `c084a39060e00d6883755a47d33f2f66b6a1921934ca69c784530847317d8ee5` |
| `dma-noninterference` | sim 24263, checks=40003 errors=0 | 25482 | checks=40003 errors=0 | `83d90183ac1abaaa659c4a96452221dceb7fcfc259c5677e0607e0d432ad722f` |

Negatives (red as designed: `ci/run` matched each job's `expect_log`) and `uvm-backdoor-probe`:

| Job | 2.4.1 (last cited run, result) | 2.4.2 sim | Result | Log sha256 |
|---|---|---|---|---|
| `neg-sim-fail-check` | sim 11730 (README) | 25529 | red as designed | `7133d5fb7f070f5fa7286142ec96ccc9a94735987c36527321671f104b50bbe1` |
| `neg-sim-no-checks` | sim 7777 (README) | 25583 | red as designed | `f3bf05997a76e1c76e7e389ead2ed123a915ac2dda9bb2d7f249ae238eafad60` |
| `neg-sim-hang` | sim 7770 (README) | 25584 | red as designed | `32c6c99ac855c36dcd1ccf0108a0464113e67ffe2864c4254d2b4245afe64e42` |
| `neg-sim-bad-assert` | sim 22976 (README) | 25585 | red as designed | `881814c8ec08762594ad7f1543b1bc7048d491509ce525ab49cd489b33230c52` |
| `neg-golden-kat-corrupt` | sim 23209 (README) | 25586 | red as designed | `d7287e3a2e975bc4604a2522b2698331bac2799813f24e4085141b2b81d317cb` |
| `neg-golden-kat-novectors` | sim 23210 (README) | 25588 | red as designed | `de319cdba14318b9a0347356f0ec0afc5681971e584deb6964de99f96df3f8c7` |
| `neg-golden-kat-sha3-corrupt` | sim 13553 (README) | 25589 | red as designed | `ff348399ea398113217c1cf5210a7a14aaebc66f5ad5f88eebbfddc83fe2fc27` |
| `neg-golden-kat-sha3-novectors` | sim 13554 (README) | 25590 | red as designed | `4ba53d67c8d646698623febf0163b43012974905a08ee4ad27f181c5d6ab8d81` |
| `neg-host-no-check` | host run 11773 (README) | 25591 | red as designed | `ea823fa0fa25d11061e6053100cfe9d6c4f35749cdb564b386971c081295f657` |
| `neg-poly-corrupt` | sim 15922 (README) | 25593 | red as designed | `d9936456cabcb7b640d0fb6a55178f8bc961d7d855bc22cfd3fd99feab32eaaf` |
| `neg-poly-latency` | sim 15934 (README) | 25594 | red as designed | `2b8b99d354c1926be061b0eea36d84c024127d5036d9fc7b620740b47d9d5941` |
| `neg-keccak-corrupt` | sim 23278 (README) | 25595 | red as designed | `5462d9fd34e81d333716ee1d98c6a76a426480a26e7361486fc117160a1ec3b6` |
| `neg-keccak-leak` | sim 23280 (README) | 25596 | red as designed | `3f7f1ce877dc3670994acad32c10be2fb8677a3e5d756e0afd162c3c742d371c` |
| `neg-poly-ntt-corrupt` | sim 19286 (README) | 25597 | red as designed | `8e3e033b4af9eca6e7190bbbba2cf04fec887be75d781cb50b3a12e06c14ef51` |
| `neg-golden-poly-trace` | sim 23964 (README) | 25598 | red as designed | `29a384dd34d82cd078e315d960db9e8beb92325e27c6e85f4552e6a34ccad6cf` |
| `neg-poly-trace-corrupt` | sim 19285 (README) | 25599 | red as designed | `d44982b12dd93fd34ab06a91812023b09d05429e86d72f723bafc0e6878f5a9f` |
| `neg-uvm-error` | sim 23655 (README) | 25601 | red as designed | `9ed344a65707d88ba39e13e6852d6d05c24e2505fa4c36265821c0b6ef42dcb2` |
| `neg-uvm-fatal` | sim 23656 (README) | 25602 | red as designed | `f6d27c7b89814340527f5bfc981605af2de5b9724462d43cc308d17ecea96aa8` |
| `neg-uvm-hang` | sim 23657 (README) | 25603 | red as designed | `27fb121aea63ac2b29cfb18ea8c3b576d2b9b9d33310db7eeca8e6a5445e65bf` |
| `neg-uvm-no-checks` | sim 23658 (README) | 25604 | red as designed | `b61a850620a34393a909e6beaea06f3ad7197233a5e6b6de8046f6d651a4c5ea` |
| `neg-kat-uvm-flip` | sim 23659 (README) | 25605 | red as designed | `96aa05708b3bb0a3ae3cfe1b600b46ab0e5aeb9ced2006d669139d87cbeddb3e` |
| `neg-kat-uvm-leak` | sim 23660 (README) | 25606 | red as designed | `46cf92668427e122af2573618662e735d6854e085092d155ec46aac99700109c` |
| `neg-kat-uvm-nocheck` | sim 23661 (README) | 25607 | red as designed | `d221e2212a3bc81c1c35fff5c17aff060ca516705dd4a4bcea015589b00718b5` |
| `neg-kat-uvm-proto` | sim 23662 (README) | 25608 | red as designed | `f063ceddefce8e5e8e7f240e18dd723e4ff5ad753d0a14632718911d5a9db9fb` |
| `neg-kat-uvm-lat-unit` | sim 23663 (README) | 25610 | red as designed | `f57c83ee735dc4a0628da324c41228d2b3d3e70384147b191b48754a94e45486` |
| `neg-keccak-uvm-flip` | sim 23664 (README) | 25611 | red as designed | `36ffb1eed409939703e02b6c13af0c172103d024afe30b987d3d561b75e836b7` |
| `neg-keccak-uvm-nocheck` | sim 23665 (README) | 25612 | red as designed | `27a8814f315381836bc00e85ac37bada9d37594e5327428b86073538804513f1` |
| `neg-dma-plain-leak` | sim 23823 (README) | 25613 | red as designed | `deca2b49cfc7727eff025dcf3bcd0a0de8e8fd5a6eba2710de50b5eb32e9c6a0` |
| `neg-dma-plain-corrupt` | sim 23824 (README) | 25614 | red as designed | `aff5e0790864cadc49606ea1b21844f638b8f0a412de0696fe4f503290295ab6` |
| `neg-uvm-bogus-test` | sim 23628 (README) | 25615 | red as designed | `dde536eb24b25236978eaa6b043574ab20180e9c4ba22e0ade547029c0939aa6` |
| `neg-uvm-late-error` | sim 23640 (README) | 25616 | red as designed | `7c18a85731809c66084d0b8d2247e00175bbf7a0fd3a1473f38df6c80314bfc8` |
| `neg-poly-uvm-flip` | sim 23965 (README) | 25618 | red as designed | `d6d0d9dd0f5bc229e8317b3c0d1e72054b804b8d0791292200fb4144cb21ddd4` |
| `neg-poly-uvm-leak` | sim 23966 (README) | 25619 | red as designed | `038c8361b72a74e3806aa0e7f36507ad397014029ed3dc666b077be45749a96f` |
| `neg-poly-trace-basemul-corrupt` | sim 23979 (README) | 25621 | red as designed | `6c0595e3a708f3bcf230c75ff55e1c32f1f9923e65d29650bcb326eb2cc68514` |
| `neg-poly-trace-cbd-corrupt` | sim 23980 (README) | 25622 | red as designed | `07afc85b22f6523f7d858fbf12d5563864406915a0226e1637aa25228479b0c8` |
| `neg-poly-trace-sample-ntt-corrupt` | sim 23981 (README) | 25623 | red as designed | `0babdef9ce4908817c2d3ab405ae09e255966284aa96e80c9925c07ca63515f9` |
| `neg-dma-uvm-leak` | sim 23826 (README) | 25624 | red as designed | `af72fafb1cb3ceff5d8ec7969d8d725731b802d90a880da5d6ffb2a33ce788cd` |
| `neg-dma-uvm-corrupt` | sim 23827 (README) | 25625 | red as designed | `1b903d8773ddc9a316a48b4b47722add83894fcc8682fb1eec7333a509593d1a` |
| `neg-mlkem-prog` | host 24476 (README) | 25639 | red as designed | `93d759665215590a62c2c78f6af0c457a38d98c445602506b0877f236536758b` |
| `uvm-backdoor-probe` | sim 23645 (README) | 25653 | checks=6 errors=0 | `7d6c7f1d0e980426d0a23c5290be44a20a57dd8419de0e670784e23c87c761cc` |

## ss 2W.B results (RyuSim 2.4.3, the UVM leak negative)

Design 1748, plan 2W.B (doc 1784). This stage moves SlotShield from RyuSim 2.4.2-9b1369c to **2.4.3-88c1df4**, which fixes RyuSimAlt #909, the bug that kept one of our UVM negatives from ever compiling, its neighbour #910, and #920 and #921, which kept ss 5's engine benches from building. It then checks that the new version changes nothing in what we already proved.

**Version.** The pin is commit b30c340. It reached `main` inside PR #68 (ss 5.B, squashed as 83ace6d), because the engine's UVM benches needed it first, so this stage's PR doesn't show it. Every sim below ran at 17a0a4f with `ran_digest` `sha256:cf7d8f4f9dec6a368e6bac2576978509bf06314807103dd1e03dee19059ec631`, the lock's and the catalogue's.

**The gate ran without ss 5.B's RTL,** which wasn't on this branch at 17a0a4f. 5.B's own runs on 2.4.3 are in "ss 5.B results". 5.B also changed `rtl/poly`, so ss 3's 17 `poly-uvm-*` jobs ran again on `main` at 83ace6d (sims 30304 to 30589, not contiguous): all pass, with the check counts of their gate runs. Ids and log hashes are in a comment on PR #80.

**What the gate covered, and why** (Q2485): the `pr` set and every job whose bench uses what #909 and #910 fixed. All our UVM benches pass virtual interfaces through `uvm_config_db`, so that is every job with a `uvm_dpi` key, negatives included: 68 jobs (61 sims, 6 host, 1 lint). The plain `nightly` jobs come with the first nightly after the merge, and the plain negatives keep their 2.4.2 runs until ss VR.

**Baseline.** The jobs in Subaya's nightly are compared with that nightly on `main` at 19772d8 (2026-12-28, 115 checks, all success, every RyuSim sim on 2.4.2-9b1369c). The negatives and `uvm-backdoor-probe` aren't in it, so they are compared with their 2.4.2 run in "ss 2W results".

**Result: 68 of 68 pass, and 2.4.3 causes no difference.** 59 of the 61 sims have exactly the check and error counts of their 2.4.2 run, and all 18 negatives are red as designed. The other two:
- `neg-dma-uvm-corrupt` has 10693 checks against 10691, with the same 3 errors. The cause is our bench: its 2.4.2 run predates PR #73, which added two checks to `ss_dma_smoke_test`, the test it runs with `+corrupt=1`. `dma-smoke` went from 10691 to 10693 in the same PR, still on 2.4.2 (sim 26060).
- `neg-keccak-uvm-leak` has no 2.4.2 count, because it never compiled there.

**The UVM leak negative.** `neg-keccak-uvm-leak` puts a deliberately leaky Keccak core (`SsKeccakLeakyWrap`) under the UVM latency check, and the check must catch it. #909 stopped it from compiling, so until now 2.B's plain `neg-keccak-leak` stood in for it. On 2.4.3 it compiles and is **red as designed**: sim 28863 (log sha256 `c028f94af680b30f69b7e9f45808259405e5dcf87a4a4b9ca02e12d711df65b4`) and again in the gate as sim 29435, both `checks=2206 errors=195`, with for example `SHAKE128 in=34B/5w out=63w jobs took 2 different latencies: 141 cycles … 142 cycles`. So the UVM env's constant-latency check is proven able to see a one-cycle leak on this core. This closes plan 1663's Task 9 (work item 24707). The job is back in `manual`.

**RyuSim bugs still open in 2.4.3 that we checked our code against.** Every open RyuSimAlt `bug` was read against our RTL, our benches and the vendored uvm-core. What matters here:
- **#1014 (silent) weakens two stress tests; it can't give a false pass.** `repeat (expr)` evaluates its count again before every iteration, so a random count is drawn again each time and the wait comes out short. Measured with copies of our benches that print each wait (2.4.2; same check counts as the cited runs):

  | Bench | Wait as written | Measured | Run |
  |---|---|---|---|
  | `dma-plain-reset` (`ss_dma_tb.sv:648`) | 0 to 400 cycles, mean 200 | mean 24.9, longest 60 | sim 28773, `fcdb1083d974007c7b5bcf597b74a15b4592dea2f92ab4c06c69bbca6fda6fa3` |
  | `pcie-irq` (`ss_pcie_irq_tb.sv:227`) | 0 to 60 cycles, mean 30 | mean 8.4, longest 28 | sim 28774, `b1cb1976daa79eb5e644bcda0093ae5f5636a0da189542c545cbb93871f29fab` |
  | `dma-regs` (`ss_axi_mst_driver.svh:26`) | 0 to 3 cycles, mean 1.5 | mean 1.2, all of 0 to 3 occur | sim 28779, `231a6a386302d3a8f34886cba0135185e8fd18245b92620ab1386ff50b0311e5` |

  We wait for RyuSim's fix instead of changing the benches. **Once a fixed RyuSim is pinned, and before ss VR closes: rerun all three jobs, measure the waits again, and confirm that resets land across 61 to 400 cycles.** Their random sequences will shift, so `dma-plain-reset`'s 38297 checks will change.
- **#965** (when a testbench waits on a register inside a module, `@` or `wait` through its hierarchical name, a flop that reads that register and is clocked by a **derived clock**, one that reaches it through an `assign` or an output port, reads the register's old value instead of its new one, in every instance of the module; and such a wait can miss a register that changes twice in one time slot): still open, and it doesn't reach us. The one place at risk, ss 5's wipe checker, reads right when watched through its output ports (sims 28867, 28910, 28911, 28912 and 28917 on 2.4.3; the issue's own case still fails, 28865).
- **#900** (an unset register reads 0, not x, in the default build): a register read before its first write could pass unseen. So we also ran our benches in RyuSim's reference mode (`--all-four-state`), where such a register is x, and they stay green. For ss 5's engine that is a quarter of the NIST cases of each operation, on the RTL of 40ba6df: keygen sim 30163 (`checks=95 errors=0`, `83a1f2ab5002bcf56f77f2d8a2c7276b105546f48b494280a1be4b54a781f007`), encaps sim 30149 (`checks=173 errors=0`, `71e90036eea24b68b26b673c6aba61cbc93a19b2e869d2aa01ce0e22bd4cd5a0`) and decaps sim 30160 (`checks=134 errors=0`, `55f7479a3a4e64c4a0a9665dfccff51690673a403d2faf670aa2951cdd82ee08`).
- **#967, #986, #993, #1013:** no code of ours has the shape. **#1010** needs `--threads`, which we never pass.

`neg-poly-uvm-flip` (sim 30122) ended with no log and no message from `ci/run`; its log was fetched by hand for the table. `ci/run` now reports that ("When a log doesn't download").

**Commits.** The roadmap merge squashes the branch, so the cited commits are tagged: `evidence/ss-2wb-gate` (17a0a4f, every run in the tables, and sim 28863) and `evidence/ss-2wb-final` (the branch's head at the PR; later heads get `-2`, `-3`). After 17a0a4f the branch's own changes are only this file, `rtl/keccak/README.md`, `ci/run --follow` and its stub tests, none of which changes what a sim job runs. It then merges `main` at 83ace6d, and the PR's checks cover that head.

**The full 2.4.3 sweep: 147 of 147 pass.** This is the first nightly on `main` after the merge, at 1b143e1 (2026-12-29, settled 08:03 UTC): 137 sims, 9 host jobs and 1 lint, which is every job in the `pr` and `nightly` sets. The 15 `pr` jobs ran on the push (runs 30590 to 30604), the 132 others in the nightly (runs 31055 to 31297, not contiguous). Every sim ran on 2.4.3-88c1df4 at the pinned digest.
- **106 sims also ran in the last 2.4.2 nightly** (19772d8). All 106 have exactly the same check and error counts.
- **The other 31 sims are ss 5.B's,** new since then. Each has the check count of its 2.4.3 run in "ss 5.B results".
- Not covered: the `manual` set, so the plain negatives still rest on their 2.4.2 runs until ss VR.

The run id, count and log sha256 of all 147 are in a second comment on PR #80.

**Runs.** 2026-12-28 23:34 to 2026-12-29 03:06 UTC, in two and then three lanes.

`pr` set (14):

| Job | 2.4.2 (run, result) | 2.4.3 run | Result | Log sha256 |
|---|---|---|---|---|
| `plain-smoke` | sim 26541, checks=310 errors=0 | 29432 | checks=310 errors=0 | `db4d6aefdc2d789b1b54342aa46d7a07eaea8e5b1587207c335958c95269cb91` |
| `uvm-smoke` | sim 26542, checks=64 errors=0 | 29493 | checks=64 errors=0 | `1ddcb7c4d7b2c67bf115a6c257125d2b1ce990672edcaff3f81b9bf5013c2822` |
| `golden-kat-dkcheck` | sim 26543, checks=23 errors=0 | 29111 | checks=23 errors=0 | `6a2c79c31f43316697d04fc2a3c83e3c3192d4c38142d796842ce38d4dc11068` |
| `keccak-perm` | sim 26544, checks=810 errors=0 | 29115 | checks=810 errors=0 | `416a28dbefa0d2f30ea1f1df171f48f42aa397cac4e57269a1f898bd6285f9b2` |
| `poly-rom` | sim 26545, checks=511 errors=0 | 29431 | checks=511 errors=0 | `f197066e1a178397da7177359ea4c45756c5c4c28e6baa21dd73ce332d1110c6` |
| `bringup-echo` | sim 26546, checks=492 errors=0 | 29102 | checks=492 errors=0 | `11aa1da38703510a52cdea8ec7ea1f2f767611003d8385bc64cdc73acc035eb9` |
| `lint-sv` | run 26547, success | 29055 | svlint 0.9.3-cd4e620: 0 violations in 47 file(s) | `f337176f55110ad1d6473bf61e31c7bc07234a631c51957763e7ae6dbaebae6d` |
| `reuse-lint` | run 26548, success | 29058 | REPO_CHECK name=reuse-lint result=pass | `981110e1c7436076629246e287a2cbc199b417085445a7082ad40426392c2d58` |
| `secret-scan` | run 26549, success | 29092 | REPO_CHECK name=secret-scan result=pass | `0e5dfaa7c1d5f0e18902505fb934aab9896395ce88441181c1c6f36760860383` |
| `kat-regen` | run 26550, success | 29095 | REPO_CHECK name=kat-regen result=pass | `a5b456c62e8f9d058b1ec9d6bc8dbfc9c74f7c69f8ad8fea1824b8b67cf0a1ae` |
| `bench-build` | run 26551, success | 29097 | REPO_CHECK name=bench-build result=pass | `f495e5ec981ec2ed93a75ca6ef5d093703fc907c74560b3efb8f8a3043725355` |
| `sw-build` | run 26552, success | 29098 | REPO_CHECK name=sw-build result=pass | `3c67ccffd79fada3d6dd42742e247750b4eed1e19c65833a92fa8315d93d3894` |
| `drv-build` | run 26553, success | 29099 | REPO_CHECK name=drv-build result=pass | `59ca129f48834333b461070beeb244c61db99fcda937f5da7504cae3b6af7393` |
| `dma-smoke` | sim 26554, checks=10693 errors=0 | 29514 | checks=10693 errors=0 | `d0c5aa0fb9e4edc7df0b943a6224f9c4909fea8f78e42e2aeb29e2ebcdc1000d` |

Other UVM jobs (36):

| Job | 2.4.2 (run, result) | 2.4.3 run | Result | Log sha256 |
|---|---|---|---|---|
| `kat-uvm-stub-nist` | sim 26577, checks=898 errors=0 | 30120 | checks=898 errors=0 | `55741484f3b3f2248a086a1f2425206d7bb9584b57a77f43319904a84791637e` |
| `kat-uvm-stub-rand` | sim 26578, checks=655 errors=0 | 30127 | checks=655 errors=0 | `367ec2352eeee0d949f4dd42179ffd8358bb3e1cc833678451013fd11bfa9aaf` |
| `kat-uvm-lat-unit` | sim 26579, checks=4 errors=0 | 30121 | checks=4 errors=0 | `d3590177f2ecb5433f7ad77ca350456e190936a4552843a86f92f91c68e41b2b` |
| `uvm-backdoor-probe` | sim 25653, checks=6 errors=0 | 29496 | checks=6 errors=0 | `937dbbc43870303b3cf72108a86ce64453fba9c9ff1ee2875fdcb0b41eee153d` |
| `poly-uvm-ntt-nist-s0` | sim 26606, checks=2885 errors=0 | 29056 | checks=2885 errors=0 | `c89927ceaddac98902b0d9b1ffb971bcfc0ddbd1eeee999f30ab06bf91444eb5` |
| `poly-uvm-ntt-nist-s1` | sim 26607, checks=2848 errors=0 | 29109 | checks=2848 errors=0 | `7c52c0a60964ecfdf18856f77d87beb9c84a99c77e7d4918bc050903beb4ef95` |
| `poly-uvm-intt-nist-s0` | sim 26608, checks=2255 errors=0 | 29112 | checks=2255 errors=0 | `6edbd433faeb0965680523f0beda08cecf3a10d45fdb2cb017b7950ae96257ec` |
| `poly-uvm-intt-nist-s1` | sim 26609, checks=2254 errors=0 | 29114 | checks=2254 errors=0 | `15f7f4df01d70418466c8793d50718319a64be59a84c8fdd21a5e563fade881f` |
| `poly-uvm-basemul-nist-s0` | sim 26610, checks=7277 errors=0 | 29430 | checks=7277 errors=0 | `0274b5970b4fd4a04ed9d140cd15136c1613926e135f99c6bb7f60e91905c68c` |
| `poly-uvm-basemul-nist-s1` | sim 26611, checks=7222 errors=0 | 29434 | checks=7222 errors=0 | `b0dc869e789a2b08973f535ac2654b7ca2a82e6fe5f95878eb9cba06e82e172d` |
| `poly-uvm-basemul-acc-nist-s0` | sim 26612, checks=4944 errors=0 | 29436 | checks=4944 errors=0 | `a386c9e16b042ade5c76823989d3b87a11ba8c898c02159aed8f07fd9ea594fc` |
| `poly-uvm-basemul-acc-nist-s1` | sim 26613, checks=4780 errors=0 | 29468 | checks=4780 errors=0 | `267ef14c1d1a2373e274ea7a4ff16161fbaba8b69868c703d4e145e9ae726321` |
| `poly-uvm-basemul-acc-nist-s2` | sim 26614, checks=4780 errors=0 | 29471 | checks=4780 errors=0 | `96bc8c4eb79699b107868cd93c3ff816f5df6bc5e3f68f340f307556e62e0aaa` |
| `poly-uvm-elem-add-nist-s0` | sim 26615, checks=6504 errors=0 | 29491 | checks=6504 errors=0 | `7134f739d8be76187c02ab01db2cd4b6e7b23083187d495808082322764beb0f` |
| `poly-uvm-elem-add-nist-s1` | sim 26616, checks=6310 errors=0 | 29504 | checks=6310 errors=0 | `84dbbe6ea0a04e8b7b9824dcb1476a957b4ae4799857adb084972934370e35fd` |
| `poly-uvm-elem-add-nist-s2` | sim 26617, checks=6310 errors=0 | 29528 | checks=6310 errors=0 | `d7efb1fd241c88dabfdb7fc6192855c61dd66130a626b1281a89b6962c7f2c97` |
| `poly-uvm-elem-nist-s0` | sim 26618, checks=4283 errors=0 | 29549 | checks=4283 errors=0 | `3e1ff3ac844ae3bced6b0e9eaac36dfb82b50f3f686e433e74041e909b00f143` |
| `poly-uvm-elem-nist-s1` | sim 26619, checks=4282 errors=0 | 29573 | checks=4282 errors=0 | `bce87eb81ac4177e0b6e5369954535cd8ee44db8b9a25b6d8c52855104956a87` |
| `poly-uvm-cbd-nist` | sim 26620, checks=7552 errors=0 | 29969 | checks=7552 errors=0 | `b87a64737bc8fe4087b537d6a2ea7229427732995aa5fa2b03b7780496b04218` |
| `poly-uvm-sample-ntt-nist` | sim 26621, checks=9850 errors=0 | 29988 | checks=9850 errors=0 | `e179833a7be583d41dec2428ec8145b89334d6e18dbeee270e83c376c7dacd1a` |
| `poly-uvm-rand` | sim 26622, checks=3532 errors=0 | 30106 | checks=3532 errors=0 | `1346800fab11ee18e0b5e4682b2996a0771bc659df32fa9d965aac8430984f35` |
| `keccak-uvm-sha3-256` | sim 26663, checks=907 errors=0 | 29457 | checks=907 errors=0 | `326a0ff43abb562993d0a24d99df35e0e5236988e56f5931076f58ad9c5740d0` |
| `keccak-uvm-sha3-512` | sim 26664, checks=517 errors=0 | 29462 | checks=517 errors=0 | `eca6137165e743005015d146b213cb3dbbb54ed042c611efdf649dad58e36971` |
| `keccak-uvm-shake128` | sim 26665, checks=3008 errors=0 | 29466 | checks=3008 errors=0 | `2862a72a372dd18d966ea78f5fb59ea9e9f7ce9d1842b5e666aa75b67dbf6fb4` |
| `keccak-uvm-shake256` | sim 26666, checks=1482 errors=0 | 29467 | checks=1482 errors=0 | `8a95173ab4b29449b6c12e7b0d6533f63acaae75b58ccebe0b4b7ba0a28d5efa` |
| `keccak-uvm-mlkem-keygen` | sim 26667, checks=2206 errors=0 | 29469 | checks=2206 errors=0 | `29b7fc96d86916992e0cdaa11b5491b8ac8e9c8b4b02495e7ca02306d9b42733` |
| `keccak-uvm-mlkem-encaps` | sim 26668, checks=4656 errors=0 | 29470 | checks=4656 errors=0 | `e8ae0f7a28086afe39b5c58e52d3913c51a9ddd7f19071f8d49708958cbf46e5` |
| `keccak-uvm-mlkem-decaps` | sim 26669, checks=4790 errors=0 | 29472 | checks=4790 errors=0 | `8da28da3de755d4db5b8ec956710d414697f6c76d1981809f106a1569dd69ee0` |
| `keccak-uvm-rand` | sim 26670, checks=1433 errors=0 | 29473 | checks=1433 errors=0 | `de12a7807ccebe2f147faf7473f8600436fcff4d4b2aff49b5f0b9c6dc187519` |
| `dma-regs` | sim 26671, checks=290 errors=0 | 29517 | checks=290 errors=0 | `29b45dac55da43e8e2b2e63ae7b8aac9cfb2ce879c09a66fa87ac171494a7e06` |
| `dma-sg-random` | sim 26672, checks=415867 errors=0 | 29519 | checks=415867 errors=0 | `72e001fc6ba72d0ee4d392278d84c3db0e3e0765f678f7607d8a793600e48f20` |
| `dma-ring-wrap` | sim 26673, checks=26835 errors=0 | 29548 | checks=26835 errors=0 | `300955193a4a19da4aa2112cff084497ccba849b5e070c96731e2098a1b4c44f` |
| `dma-backpressure` | sim 26674, checks=11048 errors=0 | 29553 | checks=11048 errors=0 | `2380e5c859dadc581e4e9d4c9a30a8899385ef311b42d14fca42dbe01c5e94bc` |
| `dma-errors` | sim 26675, checks=15255 errors=0 | 29840 | checks=15255 errors=0 | `9ae0f8bd5e843b2249a758cee67773bf397bfe3f9fc882734d18f31c987977f2` |
| `dma-noninterference` | sim 26676, checks=40003 errors=0 | 29970 | checks=40003 errors=0 | `1447affda62d34f10f03886cc2b80009ff9d5a785afe4ed62140507162912024` |
| `dma-irq` | sim 26677, checks=64376 errors=0 | 29982 | checks=64376 errors=0 | `1d5bbc138d5f7c9ae6cb447d434cf09f7547559591fa82f0a2ee58edc2a92e14` |

UVM negatives (18):

| Job | 2.4.2 (run, result) | 2.4.3 run | Result | Log sha256 |
|---|---|---|---|---|
| `neg-uvm-error` | sim 25601, checks=64 errors=64 | 29499 | checks=64 errors=64, red as designed | `9f3a9da4c6a00705988f2438676adad1724aae08bcb66f10738631e65d06ccb5` |
| `neg-uvm-fatal` | sim 25602, checks=0 errors=1 | 29500 | checks=0 errors=1, red as designed | `75d9453210f235919d8314d8884774dd04a35d18c7abb7b5c0331711064a6066` |
| `neg-uvm-hang` | sim 25603, checks=0 errors=1 | 29501 | checks=0 errors=1, red as designed | `1e56bce1831820221d2d9437aa00d869981d897bbe8db3a752f2e1b6e4007add` |
| `neg-uvm-no-checks` | sim 25604, checks=0 errors=0 | 29502 | checks=0 errors=0, red as designed | `75a866f24cd9a57dc28328a41586c080c14dd6feb499010a4edf58d31b1f38e9` |
| `neg-kat-uvm-flip` | sim 25605, checks=176 errors=2 | 30119 | checks=176 errors=2, red as designed | `0408a9013c2e267f7a0af0d8fb181d2e3f1be43be67c6f3360ae72bc2b71303c` |
| `neg-kat-uvm-leak` | sim 25606, checks=176 errors=1 | 29897 | checks=176 errors=1, red as designed | `114061d5380570078e5ed0ee20b0afa7a4e3fe513474a59773e3a7389e82deda` |
| `neg-kat-uvm-nocheck` | sim 25607, checks=0 errors=0 | 29839 | checks=0 errors=0, red as designed | `4613dc2be4f88cff2a90dcf27323fd9699e5f4d1db6f49b5b4a888556d33196a` |
| `neg-kat-uvm-proto` | sim 25608, checks=18 errors=1 | 29589 | checks=18 errors=1, red as designed | `00cc3a9f85a0f2b2c67d4086fb64a6902ffd0b3391b2b2de130c595eb2d8d745` |
| `neg-kat-uvm-lat-unit` | sim 25610, checks=4 errors=1 | 29520 | checks=4 errors=1, red as designed | `ba469af8fcb155a3b3661e626b78ad0b5a69c0e47a6243bfae19fd819e2e7f64` |
| `neg-keccak-uvm-flip` | sim 25611, checks=907 errors=2 | 29490 | checks=907 errors=2, red as designed | `dac57757645a5c9bddf1daa9b1fdcb18e38d140f864f55994551d839bec64e1f` |
| `neg-keccak-uvm-leak` | never compiled (#909) | 29435 | checks=2206 errors=195, red as designed | `734730bfcb2d89a6dfe41884008094794907e7b067538f737ce54075843d8962` |
| `neg-keccak-uvm-nocheck` | sim 25612, checks=0 errors=0 | 29492 | checks=0 errors=0, red as designed | `244d8e07e9fb1fb6e52a09f31f2871cbccc361ddab76a86b0b398b10ab727e26` |
| `neg-uvm-bogus-test` | sim 25615, checks=0 errors=1 | 29506 | checks=0 errors=1, red as designed | `73adbad10fb997cfd396af4827fea263e5f4af6f95f799ffc85c3cb264b54005` |
| `neg-uvm-late-error` | sim 25616, checks=64 errors=1 | 29509 | checks=64 errors=1, red as designed | `53ba9ca71b7b8503b5c686760829b4459f8790efa8ff7b997fad228cca5a841b` |
| `neg-poly-uvm-flip` | sim 25618, checks=928 errors=1 | 30122 | checks=928 errors=1, red as designed | `e768eac04e708a74f5be829a69d487bb3a1e3296ab7e8916be5291dea6b19c0a` |
| `neg-poly-uvm-leak` | sim 25619, checks=928 errors=2 | 30134 | checks=928 errors=2, red as designed | `7ddb870c64788615a5379062f0b04abf21d138e5a1c55acba6c1927814a25f82` |
| `neg-dma-uvm-leak` | sim 25624, checks=0 errors=1 | 29989 | checks=0 errors=1, red as designed | `c7185f5e1aeadbca8c5f899c1e847cc8c34f956b5f79b5c7039282f5920d1075` |
| `neg-dma-uvm-corrupt` | sim 25625, checks=10691 errors=3 | 29992 | checks=10693 errors=3, red as designed | `dd195f3dfd63168fb8214c09901353bd66d545bad7442e4d4116a396ef55aa0a` |

## RyuSim 2.4.4 pin results

**Before the pin: the negatives on RyuSim 2.4.3-88c1df4.** No nightly runs the negatives, and several benches changed since their last recorded runs. So 49 of the 50 simulated negatives ran again on `main` at abc2324f086a03c5af8e2e30b1c533e5213508d0 on 2026-12-31, seed 1, to compare 2.4.4 with 2.4.3 on the same code. All 49 are red as designed: `ci/run` matched each job's `expect_log`. `neg-cluster-probe-flip` was left out because ss 7.D removes its bench. `neg-mlkem-rom-badlat` stops at elaboration, so it has no count.

| Job | Sim | Result on 2.4.3 | Log sha256 |
|---|---|---|---|
| `neg-sim-no-checks` | 36398 | checks=0 errors=0 | `e95dba55bd959df30e537b139418b6431e449510686948036f9482f358edabb7` |
| `neg-sim-fail-check` | 36399 | checks=1 errors=1 | `386883835dadc30c4c0ccdcd056a3f6f976d62426b9b44eba8744d029dc89a56` |
| `neg-sim-hang` | 36402 | checks=0 errors=1 | `8ee8ab8c80b5e0d45450faf16b496692e500cf1b051204b83259f3c4929b4a2c` |
| `neg-sim-bad-assert` | 36403 | checks=1 errors=0 | `e0748e4efe7126bf025f4c0b6c7a9de53355175dc19e042f2cce64057fbe99f1` |
| `neg-golden-kat-corrupt` | 36404 | checks=103 errors=1 | `8f1689f6004411ffd49ed2e32000f6255d927a31e637192267d00c1067e3fd76` |
| `neg-golden-kat-novectors` | 36405 | checks=1 errors=1 | `0a764a7712f889f9cbf8ae9c006c35ad8b92b87d9f51429230994e5ee9fb3c03` |
| `neg-golden-kat-sha3-corrupt` | 36406 | checks=153 errors=1 | `4f2ee19f96d8058a87be982836f9e8217e2a30104eb3e1f65e321438ffd8f91f` |
| `neg-golden-kat-sha3-novectors` | 36407 | checks=0 errors=1 | `98af26ad57abfc6a089395804111b5bd9c31581a72f2fbbf890b7f003332c7ed` |
| `neg-poly-corrupt` | 36408 | checks=422 errors=1 | `9a18a401403c4071339c546cdc666dcd20c10cfd353f3ad6bdcb08f2061be556` |
| `neg-poly-latency` | 36409 | checks=422 errors=105 | `753b0744b5a90544586d36ff8f5623bb3b93e95f7b54720b6921a1676474abac` |
| `neg-keccak-corrupt` | 36411 | checks=459 errors=1 | `ac2562cdca865f28b093c2c1c09ff052bd9161640641217dacaeb2edf6432e70` |
| `neg-keccak-leak` | 36412 | checks=459 errors=69 | `359fa57569d097293c9e39fef3756181b3f48523ce158338109b29ffe7048656` |
| `neg-poly-ntt-corrupt` | 36413 | checks=17 errors=1 | `ef89a76efc0299c22834bdacb636a4051277704e455d72d627f2558b1c649793` |
| `neg-golden-poly-trace` | 36414 | checks=459 errors=1 | `c4e3d228af2d1165bddc782459a2cd1a005cdd9e8ed6d9748a5ad8e95283b8fa` |
| `neg-poly-trace-corrupt` | 36415 | checks=109 errors=1 | `509bb3b0c417c5dde69f19bd754b82812af4937bc003a807c836cdb862498cbe` |
| `neg-uvm-error` | 36416 | checks=64 errors=64 | `250f15728caae5993d680c88b221f90eb68f47cffd0b7db0298da3bbd0c01dba` |
| `neg-uvm-fatal` | 36417 | checks=0 errors=1 | `cc577aacd7d94fde3a2ccf9f470fab8388d33f7154956c7a4e6f18e500f1be38` |
| `neg-uvm-hang` | 36418 | checks=0 errors=1 | `e2aa4126db2485c814fece69a86364691777588da7add5f51b478a6d03c0e5c5` |
| `neg-uvm-no-checks` | 36419 | checks=0 errors=0 | `24eeb97ae151c9b5dbd7adb665fb5f883d01869374dd9a2bc8a46b0ac373ae59` |
| `neg-kat-uvm-flip` | 36420 | checks=176 errors=2 | `c99da4b3371b1814108e74b0df31f5bcb97597379e26c7320ae68f6f8eb157d4` |
| `neg-kat-uvm-leak` | 36421 | checks=176 errors=1 | `9934d87dd726caf18d1a9389380e9fa0a78ae55c538b9c8cc5b357bef0e28366` |
| `neg-kat-uvm-nocheck` | 36422 | checks=0 errors=0 | `baf44500e8bfa59ec6ea452bf011ee18eec74843c76e3a6678052250b8fd1d9a` |
| `neg-kat-uvm-proto` | 36423 | checks=18 errors=1 | `1a6637c489a78e68ae100f7fe63592738ea076dcf55fd491ea3e1d85427a31ab` |
| `neg-kat-uvm-lat-unit` | 36424 | checks=4 errors=1 | `afaac90ed965f41cb89602a8d65735647aa474e3c9b9eb1d15dfab34c0ddaac3` |
| `neg-keccak-uvm-flip` | 36425 | checks=907 errors=2 | `01b487bb720d08c00757c54086f6ae204ca3b8ff66753a575c8e276ed1a1368c` |
| `neg-keccak-uvm-leak` | 36426 | checks=2206 errors=195 | `7584a267f529a093d36e8f5866f8b470df0e7db90bc8da0046c4d490a9de7cdd` |
| `neg-keccak-uvm-nocheck` | 36427 | checks=0 errors=0 | `8b84b962988c024d3a1c9b888ad4de6544c919f2e6ff6e2705e2db3b2b627d12` |
| `neg-dma-plain-leak` | 36428 | checks=56 errors=1 | `3f4787625f942efd64dbecf8c900828071f574e05806118743153454e7ff9cb7` |
| `neg-dma-plain-corrupt` | 36429 | checks=4136 errors=1 | `565a73fd31e1fa13da093273739e4486a70991475ae43a36c1c87249f65416ba` |
| `neg-uvm-bogus-test` | 36430 | checks=0 errors=1 | `e7ca88d252062be2df007a4450473d0cd9b702b1df91479a1864b534a58bbe83` |
| `neg-uvm-late-error` | 36431 | checks=64 errors=1 | `5e2366d17707da1a5e274322eedb9000640ec674b54dd0d59c9a362cbddfb5ea` |
| `neg-poly-uvm-flip` | 36432 | checks=928 errors=1 | `e6dea90de2a11766409b07a8367ddad447e0756e9d6949c1ee388d339e625f7c` |
| `neg-poly-uvm-leak` | 36433 | checks=928 errors=2 | `df1c3a038d7e5d055df113bf9a1b7bfff325708ee6880753a1f3d32843c3fe17` |
| `neg-poly-trace-basemul-corrupt` | 36434 | checks=412 errors=1 | `2f99cdbbfb48d3cdf0fa69de0a4b9b62ea7615e4eb49f9187073f7aabcfdcebb` |
| `neg-poly-trace-cbd-corrupt` | 36435 | checks=139 errors=1 | `1dbec4d9c789eefdcc3f41ba7561e034ac791321945adbc0d07e3f5210e3da20` |
| `neg-poly-trace-sample-ntt-corrupt` | 36436 | checks=256 errors=1 | `7938c5b6efafc00d8be702fa07f65981bc317da2d508ec935e7b61e3e8b9607a` |
| `neg-dma-uvm-leak` | 36437 | checks=0 errors=1 | `0534905d8c87af1202a463890f9e0ef4301baa8a8cb16958cbfe5044024034bb` |
| `neg-dma-uvm-corrupt` | 36438 | checks=10602 errors=3 | `86fbb94685fa6cef63d373f9fa8aeb492758c8f178a706899e63e5e14d2669d3` |
| `neg-mlkem-uvm-leak` | 36439 | checks=158 errors=11 | `53ac5cfd9740265246d2f567f3ba7e21ff61e3af2781581b9dd1ed19bb0ddd82` |
| `neg-mlkem-uvm-flip` | 36440 | checks=47 errors=13 | `bb2e9c50af0a9a2b78683c7bdb888e75990cc2aace26f3ba5153122c76174c15` |
| `neg-mlkem-uvm-nowipe` | 36441 | checks=47 errors=13 | `8c450993e7411afd9abe245b91371e94432d370693f7b7f558d625fa2d242935` |
| `neg-mlkem-uvm-norole` | 36442 | checks=91 errors=2 | `ea897fb514d885bebb2c7d70c3ba04677568c86a77d5dd5068dba84034ddad41` |
| `neg-mlkem-ni-norole` | 36443 | checks=111 errors=1 | `b4aeb759b22f33cc7d30251effbb28abcf5994bedadd18075ab45a56c251338c` |
| `neg-mlkem-uvm-mask` | 36444 | checks=91 errors=16 | `e8eeafa02c7d7991c564b6e6d372c40cfa804a4d555f37848a00e129847252a9` |
| `neg-mlkem-uvm-leaknext` | 36446 | checks=529 errors=71 | `0d1ba8220eba05d21c4c6b951e53693001a053077ddcfb24ea51ae907d1028f3` |
| `neg-mlkem-ni-leak` | 36447 | checks=111 errors=24 | `d106ff3e50f9667424d1aaa7b16ccfd64428f3836f94c3a559351e120fdd92f2` |
| `neg-mlkem-sys-corrupt` | 36448 | checks=14292 errors=892 | `140355e0c04584e380e8b71e3fcf62567c10618c30049ef8701f465752257508` |
| `neg-mlkem-rom-badlat` | 36449 | no count | `5f4f0edb49bb5db1faf3ef1bfb2b59f0fb343098067b3cdce91ae529469aac24` |
| `neg-mlkem-clr-nogate` | 36450 | checks=372 errors=47 | `78d53935217dfc5bb9c204e74d992cd4ff263cdc034462f321919a9dddb5f421` |

**Known silent faults in 2.4.3 to keep out of new benches.** Each one loses a write without an error, so a check behind it can pass and mean nothing. Our code used none of these shapes on 2026-12-31, by a search of `main` at abc2324 and of ss 7.D's branch. The last column is from the release notes of v2.4.4-rc.1 (2027-01-01); check it against the final ones.

| Shape | What happens | In 2.4.4 |
|---|---|---|
| `$sscanf` or `$fscanf` into a bit or part select or a packed member (RyuSimAlt #1086) | nothing is stored, as told by the RyuSim project. The notes say that 2.4.3 failed the C++ build on them | **refused,** with an error that names the call |
| `$cast` into a select, or into an element of a queue, dynamic or associative array (RyuSimAlt #1087) | returns 1, stores nothing. This also hits UVM's `uvm_field_*` macros on arrays of objects | fixed |
| a write in place to a queue, dynamic or associative array inside a struct that is itself an element of one (`sb[id].q.push_back(x)`), or to any member of a nested struct there (`a[0].in.b = 7`) when that nested struct itself holds a string, a class handle or a queue (RyuSimAlt #1091). Nested structs of vectors, fixed arrays or reals are right | the write is lost | **not fixed** |

For the last one, copy the element, change the copy and write it back: `t = sb[k]; t.q.push_back(x); sb[k] = t;`.

**More RyuSim issues checked on 2026-12-31.** This was reading and searching only, with no runs: `main` at abc2324, ss 7.D's branch at 0baf739 and the vendored uvm-core.

| Issue | What it is | Used by us |
|---|---|---|
| RyuSimAlt #1085, open | `?:` on whole unpacked arrays with an x condition returns the false operand; elements that differ should become x | **no.** No `?:` in our RTL, our benches or uvm-core picks between whole unpacked arrays; the candidates were scalars and packed vectors |
| RyuSimAlt #1088, closed as not a fault | an `output` argument bound to a select is stored at the index as it is after the call. The standard doesn't say which index counts, so there is no fix in any version | **no.** Our calls with a select there go to the golden model's C functions (`ss_golden_fips202_tb`, `ss_keccak_core_tb`, 7.D's `ss_cluster_tb`), which can't change the index |
| RyuSimAlt #1089, open | `$sscanf` and `$fscanf` store x bits into 2-state variables | **no.** We call neither. uvm-core calls `$sscanf` for plusargs and in the `uvm_field_*` macros, and we use neither those plusargs nor those macros. An x also needs an x or z digit in the string |
| RyuSimAlt #1084, open | a mailbox `get` or `peek` into a container element stores nothing | **no.** No mailboxes |
| RyuSimAlt #930, fixed in 2.4.4 | a formal `p_` hides a field or signal `p`, so `p = p_` does nothing | **no.** uvm-core has the shape once, in `process_container_c` (`uvm_misc.svh:728`), but that is compiled only with `UVM_USE_PROCESS_CONTAINER`, which nothing in this repo defines |

**What else v2.4.4-rc.1's notes say that could touch us** (read on 2027-01-01, nothing was run on it):

- **#1014 is fixed:** `repeat` evaluates its count once. So the waits of `dma-plain-reset`, `pcie-irq` and `dma-regs` get longer, and their random sequences and check counts change.
- **#900: an output of a child module starts at X, not 0, until something writes it.** A reset that has its value from its declaration and is released before the first clock edge then never acts. A search on 2027-01-01 found that our benches hold the reset over at least one clock edge. A check that compares such an output before the reset can still see X where it saw 0.
- **#931: `&&` and `||` pass an X on** where 2.4.3 could turn it into 0.
- **#1078, #1048, #997 and the other faults with `tran`, pulls or several drivers:** our RTL and benches have no switches, `alias` or `inout` ports.
- **Not fixed:** #1079, #1080, #1081, #1082, #1084, #1085, #1089 and #1091.

## ss CT.A results

Design 1827, plan 1830: the timing harness (`sw/lib/README.md`, "The timing harness"). Every run is a
host run on Subaya. The commits are on `evidence/ss-ct-a` and, from "review 1" on,
`evidence/ss-ct-a-2`; the mutations' on their own tags.

| Job | Run | Commit | Log sha256 | Result |
|---|---|---|---|---|
| `sw-build` (Task 1, red) | 33662 | 5a01dc3 | `41fd18f6cfb248178212a1271e03aadd5a9e2fdb2c66363f6ceb9328e3ccf66e` | fail, as expected (red): no `ss_mlkem_prog_cycles` yet |
| `sw-build` (Task 1) | 33663 | 1bf4474 | `3e2da712954887faabd84e5a5ccbe3e2e9b5a22d569afabafc3a24687dd52668` | pass |
| `sw-build` (Task 2, red) | 33668 | 5798d13 | `5c6331df5c26c66c737d6a2624f13eef920143a951ff3871918f8217b959b7a9` | fail, as expected (red): no `ss_ct_stats.c` yet |
| `sw-build` (Task 2) | 33678 | 70df8ec | `f333adb768ffc9e1b8dca28d4ea5667d6aa27a8223e1b4d354ed0362f9ee7d4f` | pass |
| `ct-harness` (Task 3, red) | 33677 | 870b0bc | `69f4a3ecd8524cfd19ec8e49c7f25ba42a4d42ba15ec5a09c8fbfe503d3eed26` | fail, as expected (red): no `ss_ct.c` yet |
| `ct-harness` (Task 3) | 33686 | d5b5068 | `143fea3411599b027adf601bd908753ef3b237d149f8aee007075d7e48d41b95` | pass |
| `sw-build` (Task 4, red) | 33685 | 4254df6 | `311fef7ab37a58a9150bcb545896e336c2311833c36f88e935e0e424def8d5c8` | fail, as expected (red): unknown mode ct-sweep |
| `sw-build` (Task 4) | 33687 | 8b320d1 | `4b803a6339af2f6735346beaf16c9b0fc59a9344d4459f900e2e88bc37462bd0` | pass |
| `sw-build` (Task 5, red) | 33688 | 08d78a2 | `4a2e2610424028b81251b1059caec495ecd1f044ca89de2e59454b1de604d663` | fail, as expected (red): the bench script has no ct modes yet |
| `sw-build` (Task 5) | 33692 | 726c888 | `f34c14a05302ab22beecc04750c7dce873052fb78576f5dfb85323ef340139d5` | pass |
| `ct-harness` (Task 6, `evidence/ss-ct-mut-order`) | 33691 | 088bbcd | `401436f047d77fa941d4cbf8e5139dfa886a45ed16cf86eb0ab920929067cd47` | fail, as it must: "every second job 50 ns slower" |
| `sw-build` (Task 6, `evidence/ss-ct-mut-resolve`) | 33689 | 2d6f57d | `c332668067667d2562b61f0acb63b25276c7e0ddc9ec2ccd329105a3048c0d10` | fail, as it must: "nothing found, too little resolution" |
| `ct-harness` (Task 6, `evidence/ss-ct-mut-cycles`) | 33690 | 1ae49a4 | `d71318843919f77e35d7de5868a7a889469a82f6493a328172e311af22c037ed` | fail, as it must: "classes with different public sampling are refused" |
| `sw-build` (Task 7, final) | 33697 | 9425f17 | `ec88072efee68e625a76addd3ed76f90512b94864ba49b2f7e103150cc9be518` | pass |
| `ct-harness` (Task 7, final) | 33694 | 9425f17 | `7ec7ce8994b0f66074b41c0d653d150a1e8c2a5bd9a24eca97de36a7be0d8782` | pass |
| `bench-build` (Task 7, final) | 33693 | 9425f17 | `d2700d9f88c0801204e8f08ea359e4a305fb762e380a4a837b103fbd96c83a59` | pass |
| `drv-build` (Task 7, final) | 33698 | 9425f17 | `a5bebe4f5767e9d42c94ccf3b4dfa48634393d69a434428315a61d35ab954a6e` | pass |
| `reuse-lint` (Task 7, final) | 33699 | 9425f17 | `3c8b21a862ddd80fcafb933cd10735c95d27074432386af8118b7fab2101241f` | pass |
| `secret-scan` (Task 7, final) | 33696 | 9425f17 | `3f1cce2853e79909099cfb5ffe7de634d79053fe7bd09b920788c29ab955fb46` | pass |
| `mlkem-prog` (Task 7, final) | 33695 | 9425f17 | `e7a999f2d9b303f59045f8e911421abbf6ea18ce60bf022a79155b5770dad31b` | pass |
| `sw-build` (review 1, the verdict, red) | 33727 | fc57379 | `4bf4905f86bda1a6743b5b66ff45b50bac6573cd6d47e02d240b2998581f234f` | fail, as expected (red): two `t_judge` cases |
| `sw-build` (review 1, the tool, red) | 33726 | 143d584 | `7cfb4db5a31343cf304c6515586507564ee3dcb214e7a210956f0834a2705fb6` | fail, as expected (red): 9 of the 15 ct cases |
| `sw-build` (review 1, the bench script, red) | 33724 | 0c2699a | `0ccd32c0ecb67819ab8616a936d0db54ea018183d56b623e0b4d5095eea1b5d3` | fail, as expected (red): "a setup fault is named for what it is" |
| `sw-build` (review 1, final) | 33725 | 3c14927 | `bc660d91ac83590e4e79e1ab20402445272d3916b13b4425a653a60cd98f8dcf` | pass |
| `ct-harness` (review 1, final) | 33728 | 3c14927 | `be26f57907e1eb15b0c8887ceba3afe6ef1f28f604f9b5f7a1466a6c8a083c1c` | pass |
| `ct-harness` (review 1, `evidence/ss-ct-mut-order-2`) | 33745 | be32639 | `7673a5f1355e54a0454651e9c03f55d614b8711e04e7fa4e76175d7953bf39ba` | fail, as it must: "every second job 50 ns slower" |
| `sw-build` (review 1, `evidence/ss-ct-mut-resolve-2`) | 33747 | 1755c63 | `7dcd7767dcf78d0042104820a6367f64f44b9664634113db3043a51afb0fc8d0` | fail, as it must: "too little resolution", first and second run |
| `ct-harness` (review 1, `evidence/ss-ct-mut-cycles-2`) | 33746 | adc539f | `9fbb924ba4108b114919017cb5a26b14a44afe5240d45534264ff8cf51531f4b` | fail, as it must: "classes with different public sampling are refused" |

**What this proves:** that the harness finds the leaks we plant, passes clean jobs and calls noise
inconclusive, on a fake card with a made-up clock. It says nothing yet about the real card: nothing in
CT.A ran on the kit. That is plan CT.B.

## ss 8.D results

Design 1829, plan 1854: unmodified HAProxy 3.4.11 and OpenVPN 2.7.10 with the provider, and servers that lose the
card and use it again. These are host runs on Subaya, on the card fake. The kit runs, 707 to 713 and 825 to 843, are in
[`docs/hw/runs/hw-ss-8d.md`](../docs/hw/runs/hw-ss-8d.md). **The first session ran 35cfcc5** (tag `evidence/ss-8d-kit`), with the archive of run
36034. The review then changed the test scripts, not the provider, and the final set ran at 502b7bc.
Then ss 7.C came in (driver, library, interface version 4), and what that touches ran again at 800f1be. Both
are on the tag `evidence/ss-8d-kit-2`. **The second ran ed35e72,** part 2's code, tag `evidence/ss-8d-kit-4`; its runs are at the end of the table. Task 11's earlier commits are on `evidence/ss-8d-t11`.

| Job | Run | Commit | Log sha256 | Result |
|---|---|---|---|---|
| `tls-negative` (Task 11, red) | 35959 | 9fc14ea | `39a58ec9d74fe9ff05cc1d122783aa5334fc82d388cf17ff4570e231d87a96ca` | fail, as expected: a server that was idle while the card was away refuses the returned card's first job |
| `prov-kat` (Task 11, red) | 35983 | 9fc14ea | `faffe04752b4dd6f1e024a8140b8e5d6d07e5994056b436a21a0753aef9ae129` | fail, as expected: the same, and a card lost twice in one operation |
| `prov-mutants` (Task 11) | 35974 | 77e949c | `ae051984546f297164b6bc7ba93229bbd8d1d464e7849b7472e2c7fa61f45e1c` | pass. `every-thread-retries` is still caught by the check that Task 11 changed |
| `tls-kit` (Task 11) | 35980 | 77e949c | `9c05f8ff63e55afefe0b2ea3880ccb903a89501d88a4db8425517898709ee6c7` | fail: every step passed, but the new broken set-up called a program `kill` that the lane doesn't have. Fixed in 35cfcc5 |
| `prov-kat` (Task 11, crash on purpose) | 36028 | aa1a2ff | `ed077ca2d13bcd56a856f75e920be49f0839f58b10c563e8419025edc27a0c1b` | **segmentation fault, as expected:** the card fake without the guard of 632ad13. This proves that the new check catches the crash of run 34501. The crash is in the fake, not in the provider. Commit on `evidence/ss-8d-t11-fake-red` |
| `tls-apps` (kit commit, round 1) | 36032 | 35cfcc5 | `f0392fd94e9f00c7c0f3c59070a147aaf170d6dc8037d08bec3418a077e29c85` | pass |
| `tls-kit-apps` (kit commit, round 1) | 36035 | 35cfcc5 | `15325e0b449c279027112d5d5ffb64eb2b62884356339d559d03780a36cd295c` | pass |
| `tls-kit` (kit commit) | 36033 | 35cfcc5 | `d54c757603b466a470124cb4b45bac3c71ff09320d100f07f8e6a1a0f9df6b44` | pass |
| `tls-stack` (kit commit) | 36034 | 35cfcc5 | `c88cafde7f7215f8eb72ae1b976300a1db01d4a47646115bb9a530e7ee800f8b` | pass |
| `tls-interop` (kit commit) | 36038 | 35cfcc5 | `525e4ac5e362a86f01bceed1560a05c25c32f1a1a48b05651c3ce84a5d4ac93e` | pass |
| `tls-negative` (kit commit) | 36040 | 35cfcc5 | `c503197343d0ce5944c518a66c1a412b9450b08c8f5e7ad6c18381b024af114f` | pass |
| `tls-smoke` (kit commit) | 36049 | 35cfcc5 | `536c5d0b4ec64ba493b8c6aaa48f2af029f23a087e904839093c1971b209656d` | pass |
| `prov-kat` (kit commit) | 36051 | 35cfcc5 | `2ca3c5355247add0fcd6d69b4e66127b5a20942022ca8659cc3a9778cf71cf32` | pass |
| `prov-secrets` (kit commit) | 36053 | 35cfcc5 | `b69ca0d2afae734fdc00ef8f4e312d2286d08e55de1bab035ba7eaaf6f5a4d30` | pass |
| `prov-mutants` (kit commit) | 36055 | 35cfcc5 | `9a78652614b2ea8279048e152d4fd2af3b7f6e82386431695a96c328d5a9d8d6` | pass |
| `sw-build` (kit commit) | 36061 | 35cfcc5 | `7670746327d7019d612b3e244b9f63dbc8930cfe3886a68c91d15f089046c313` | pass |
| `bench-build` (kit commit) | 36063 | 35cfcc5 | `ab386b3a0d1e663ac960758018ee4b80805c9f678228ce71d14c4d1b8a7d18aa` | pass |
| `drv-build` (kit commit) | 36065 | 35cfcc5 | `098d247d485c1bc4e10bb479c90a1a05736410a1d7a4e56ae9a05010b317eda9` | pass |
| `ct-harness` (kit commit) | 36067 | 35cfcc5 | `8db7d1f58ed5e0974cdf3dea3122947f95ade8de207bc9ce5bbad4f8fc49a48d` | pass |
| `disclosure-check` (kit commit) | 36070 | 35cfcc5 | `0e60007ff4bfc6c5602b3043c51e60de2f62d3b20b5d83658aa47a0159c9c526` | pass |
| `reuse-lint` (kit commit) | 36071 | 35cfcc5 | `3d2b922aeeeafe3e861c4a0b3b8e662637e2b86a5b510cb5c650d8524d8c5957` | pass |
| `secret-scan` (kit commit) | 36072 | 35cfcc5 | `adfec8678968de28c5c570fa5904cce56305bf49b77d81227b812569a2feee60` | pass |
| `tls-apps` (kit commit, round 2) | 36056 | 35cfcc5 | `65dfc42eb540c6c2b235bae3a6ca3383adfba5e2515299e28f2ae3643298ed55` | pass |
| `tls-kit-apps` (kit commit, round 2) | 36058 | 35cfcc5 | `63abb5137bc3320a9fc36cccf2f72f435b94057f58c717f5bd1dbaf3c8796c76` | pass |
| `tls-apps` (kit commit, round 3) | 36073 | 35cfcc5 | `ada4d17b2be75c640bb1b56056a8eff3c2ba8985d92f53322c083a9afb8cbfb2` | pass |
| `tls-kit-apps` (kit commit, round 3) | 36074 | 35cfcc5 | `79883dfa821031b97244eb43da1ed2ebd51b07c767f9a843dd9d10bb102faca0` | pass |
| `tls-kit-apps` (review, red) | 36075 | 1c7ab6a | `14518eaa949cd96788cca4eb15403d23238b32a3d2dfb54dcc88d1a56eceb3d0` | fail, as expected: a cancelled run leaves 9 OpenVPN processes, and after a failed gate the card is taken away twice more. **Not expected:** `vpnpens` counted 1 of 40 handshakes as lost. The servers' counters have their half of all of them. Likely the client was stopped too early: it had 3 s for a renegotiation that comes after 3 s. Its log wasn't kept. Fixed in b08e132 and 502b7bc |
| `tls-kit` (review, red) | 36077 | 1c7ab6a | `57bea317f3e9ae1655d934b18fa2a7f1592f4143c743a59ddc8ed0260ac29c98` | fail, as expected: after a failed check the card is taken away 5 times, not once |
| `tls-kit-apps` (review) | 36076 | 3ca83f6 | `6350f2a7dd3d7b077b437842d21359458c07303d2746dcf43de1d6593bf9b45a` | pass |
| `tls-kit` (review) | 36078 | 3ca83f6 | `53f3ec34e938af903f5ba6022322b8a48bde3c2627236f2edd0efc8b5573cf15` | pass |
| `tls-apps` (final) | 36102 | 502b7bc | `995886b2b927f206d74715dc9c3b56cf5972887247212105bce5c2a5a09dfdcb` | pass |
| `tls-kit-apps` (final) | 36101 | 502b7bc | `d286c79efa3fa9fd4700724c003cceb4a943df73876d9ae77ff09abaabcb99bc` | pass |
| `tls-kit` (final) | 36103 | 502b7bc | `bf73147525d3d63954a9a122ef06e93d30039444cb4377b33cda276e71ddcea5` | pass |
| `tls-stack` (final) | 36104 | 502b7bc | `bbbff6d5101185dda7ba99b1effb4e5be72116ff8ab08b93bed5a9c4a4278c38` | pass |
| `tls-interop` (final) | 36122 | 502b7bc | `e493962c8ba42f931f2450aecbdf11d689dfc5668c2babc5591791f4a72502b9` | pass |
| `tls-negative` (final) | 36124 | 502b7bc | `b53635cd3162fafaf4e8c4f3c6321a8700b3a7e1085d435a02530d4a4e97e582` | pass |
| `tls-smoke` (final) | 36126 | 502b7bc | `4c2f42c0ef37f33a351abe7fe9275ec7a3ebd6ed647943cb2774018510cba993` | pass |
| `prov-kat` (final) | 36128 | 502b7bc | `719bbd64b7e4c8413833d1d0f8c627a86e4e095520443017ea2f6ba4c0735fa9` | pass |
| `prov-secrets` (final) | 36129 | 502b7bc | `761744d9be5e5fb045f309f6cc779b39e2ce3cde21d2082f26b357161b8f2c72` | pass |
| `prov-mutants` (final) | 36131 | 502b7bc | `1b0ee415ff45a6f0a4bb78804561d1eca2cde38e1f3bab35744b07a30b9671cc` | pass |
| `sw-build` (final) | 36149 | 502b7bc | `c1509169429b708185df24ebbb843ddf29b2411241e0885a39633a573182e0dd` | pass |
| `bench-build` (final) | 36150 | 502b7bc | `e5ad28e0718e74221e479384aafd448933676e713b3d0b789de9f7a48b93d712` | pass |
| `drv-build` (final) | 36155 | 502b7bc | `c2a45a8e62d10b719b2ebae48065474e45d33d6cf2a6257808305eaad593de20` | pass |
| `ct-harness` (final) | 36156 | 502b7bc | `92c789fef08ac70cb61281c5c65f1871343bade2c04922c3cd6dea356f3cb0ff` | pass |
| `disclosure-check` (final) | 36157 | 502b7bc | `45b29e326cfa9cd509316f350a73830ca05dd99560fd93e38a389d19fe1e8e6b` | pass |
| `reuse-lint` (final) | 36158 | 502b7bc | `11b2ee8a2af2886c4b81a313f1c63e10d0f7ae5aaa77fc70ddfb746be6e62718` | pass |
| `secret-scan` (final) | 36159 | 502b7bc | `a789f3c055fe13f0b44b348a4385f9142843dd7c30a0074364dea8fdf8772b5a` | pass |
| `tls-kit-apps` (final, round 2) | 36148 | 502b7bc | `195d85f1871147da2c9fb135e060e91d4d5911a027d8346e24954622c3b38d9f` | pass |
| `tls-kit-apps` (final, round 3) | 36160 | 502b7bc | `f750bbf91ab9b5e9c4d42e8aed0f32ce733b82fffc0a99cdd49ab866456cb7a3` | pass |
| `tls-kit-apps` (with ss 7.C) | 36195 | 800f1be | `01ed0659d23235216caa18c26bbcee3cc8ee69d8c30d1461ea6c43259810f79d` | pass |
| `tls-kit` (with ss 7.C) | 36193 | 800f1be | `689c1b8cb802dc4b059ec4c4638f089ff0f68f6a7e9b24e0130cdd6c9089bb59` | pass |
| `tls-apps` (with ss 7.C) | 36194 | 800f1be | `780cda6c6fb10c777b1e72c05ef6ba38396d02fe7be209a03d531b416cf29874` | pass |
| `tls-stack` (with ss 7.C) | 36192 | 800f1be | `6fc5b4a65c5a3f42ae189f1d9fcfed523e995945ae75c95a597cfc8aad8c2036` | pass |
| `tls-smoke` (with ss 7.C) | 36200 | 800f1be | `8c3cc9fd08699f7712b4831db2fb9cf770192bc1a53fb262f35d53df67d4a7de` | pass |
| `prov-kat` (with ss 7.C) | 36202 | 800f1be | `575c1de623210075d0545764d0d190e63438847e95bdc8f8b87b6b9cea716c57` | pass |
| `sw-build` (with ss 7.C) | 36212 | 800f1be | `70c275c1a0d0538bc5e11471c0873949da1e9b408b4b483896e48b4247f353d7` | pass |
| `drv-build` (with ss 7.C) | 36204 | 800f1be | `e2ec0c4613332d84eb17d50b7305cca9fc0aaf86ae6d973045524b1fd259601d` | pass |
| `bench-build` (with ss 7.C) | 36206 | 800f1be | `7339312ce40a5d45bbd07c051c8a4fc0e9c10d8db978f9e5baeb993fb3d6c971` | pass |
| `reuse-lint` (with ss 7.C) | 36208 | 800f1be | `7cc11449462cef29a5c61c4cd3e9e427a9e7a9edb40d40e3c45c049870efaf1e` | pass |
| `secret-scan` (with ss 7.C) | 36209 | 800f1be | `02536368da6b7ca429811f19e029203dd8041163cfabd72f9737ef59bf67c929` | pass |
| `prov-secrets` (part 1, with ss 7.C) | 36266 | ac69725 | `c03f0ac14780d5b81371e25af9023ee6b462d3b495cd653f5328432c01ca20a4` | pass |
| `prov-mutants` (part 1, with ss 7.C) | 36267 | ac69725 | `c6d70d3e81e0f253f9e50f0afafbd73e61de0f4aeebe35334d20d411475b8ef9` | pass |
| `tls-negative` (part 1, with ss 7.C) | 36265 | ac69725 | `41735f760f508ed58e5d7a2e7ee1d7cd25aadae3f6de65f6feb80582012b08e1` | pass |
| `tls-interop` (part 1, with ss 7.C) | 36264 | ac69725 | `6bc7895dd8bdc8c15304eb16ffafd7c95eedfeb6711743bff60da26a930675e3` | pass |
| `ct-harness` (part 1, with ss 7.C) | 36263 | ac69725 | `a216355ab9491d2bc0247da010bf1fe6a45e8f696f96cc3fd78c6acf81b3719a` | pass |
| `tls-negative` (part 2, red) | 36291 | be0ac06 | `ea39f58093e99fdaea1bc7d14d78d0e7648a8a2d6a43fa40ef85ef871df59505` | fail, as expected: nothing in the log says that the card was away (2 of 160 checks) |
| `prov-kat` (part 2) | 36290 | 5d14ce4 | `c84c2ed4195c2a8e96474d7b18b812786c218c29b108fe22dcc28762a454592a` | pass |
| `prov-mutants` (part 2) | 36288 | 5d14ce4 | `a3eb5b7414e6ce8aad7a290ed8f18dd2114b97442608cb1ca2ad6c6c847eef76` | pass, 11 mutants caught |
| `prov-secrets` (part 2) | 36302 | 5d14ce4 | `7e151e1b9b12e15879445ed26a1bc5c5d135011b542e0b565674c7b21ff1c0c7` | pass |
| `tls-negative` (part 2) | 36289 | 5d14ce4 | `e117b1eb991b789261e8c7036f773df3cf400953b2e76ad46a78d953ab2dbd37` | pass |
| `tls-kit` (part 2) | 36297 | 5d14ce4 | `0ccc2da438235d3e22c7b9af037ef1993e377c9eb171dfc5e1ff0321b9d9be46` | pass |
| `tls-kit-apps` (part 2) | 36298 | 5d14ce4 | `3a87fe540dea9dae663a2dc9754c849a3d133aa411847035cd12b4e1e7ed09ef` | pass |
| `tls-apps` (part 2) | 36301 | 5d14ce4 | `f9270dfe0fe2f99f5b8b1418d2dfc0ef97cc7d586c576db191c6f1749cd353f7` | pass |
| `tls-smoke` (part 2) | 36305 | 5d14ce4 | `0cf7a6f5aeba55bf4f8d09b32b2087dfca9b091daebe650ae4d6351b95c4fbc7` | pass |
| `tls-interop` (part 2) | 36306 | 5d14ce4 | `6f1c89eeb4974a957bad98bc1eea49827001bc53683112ff2a4f61f1d99c5d7c` | pass |
| `tls-stack` (part 2) | 36307 | 5d14ce4 | `ba14f810b10fc278344f3f5c8852dfb21d1c4833f9bcafc377fb5e075b3ede1c` | pass |
| `ct-harness` (part 2) | 36311 | 5d14ce4 | `742e6a1466bca3af66f988c2ba07bbb59ff79e61a2271bd87fcef92f02d93707` | pass |
| `disclosure-check` (part 2) | 36314 | 5d14ce4 | `eac2f3fda097ffb9a36e1706a55c4ae7d3b9f056bcb435e7bf9121d63139e500` | pass |
| `reuse-lint` (part 2) | 36312 | 5d14ce4 | `a08748c1c15e0ae9c21176b1b0322923aee960614d207733a114c12c5234ffbf` | pass |
| `secret-scan` (part 2) | 36313 | 5d14ce4 | `1c0a496a4a515e03426838a8d2dc2f22bd1db5793808a42a50c960d5c1fca286` | pass |
| `tls-negative` (with ss 7.D and #100) | 37253 | a038e8b | `d0f0970dcc03844d109a113a619c753e81d922a473da4dd186a2c4ff7ee67854` | pass |
| `tls-stack` (with ss 7.D and #100) | 37255 | a038e8b | `dad5959c6776a063095696b6746968eb8d5a1ba36776479956efff985023ed98` | pass |
| `tls-kit-apps` (with ss 7.D and #100, round 1) | 37252 | a038e8b | `a26be19474ec92fa6c8bab2fcfbb02cdead9bb0425e52d582f067db4dc138f21` | pass |
| `tls-interop` (with ss 7.D and #100) | 37258 | a038e8b | `606dcc9308897a469e566089d084da020d1f10962633b219e05245892fcbc874` | pass |
| `prov-kat` (with ss 7.D and #100) | 37259 | a038e8b | `9ad4a60323e77fc90e34f763e0c711c5c1e5a3b55d2eee4f49b34ceebe739c31` | pass |
| `prov-mutants` (with ss 7.D and #100) | 37260 | a038e8b | `81023eaa719c2fc7b769734f53b09a2460074378f6fe161935d745b4d8da8f70` | pass |
| `tls-kit` (with ss 7.D and #100) | 37256 | a038e8b | `363a683bcefd4bdcfef69e4a5ce9bb8d4b6ec1bf20e5a2754642573a511019c3` | pass |
| `prov-secrets` (with ss 7.D and #100) | 37261 | a038e8b | `2e4264b8806244e17cb0024136a4f666a17857c0c8af3bd448d078af44180ff6` | pass |
| `tls-smoke` (with ss 7.D and #100) | 37262 | a038e8b | `cdf1af19639c31d388fcaec11bf237b3a7b8e0d3a7ac490d616b658d5d179ac0` | pass |
| `sw-build` (with ss 7.D and #100) | 37264 | a038e8b | `872ae187d864ae3925ef4e1781886ddfa66eb2e3bb6e6dd225d0e4c4743ee9e7` | pass |
| `drv-build` (with ss 7.D and #100) | 37265 | a038e8b | `6feae6e195ffd471810691d7a50451fed0d41f9fa38e4ed72a9e6c8c7921d66a` | pass |
| `disclosure-check` (with ss 7.D and #100) | 37268 | a038e8b | `f6b27fa2acc0dd60724496b202c1bca72d430e1f2d2b6c378f109292948179f7` | pass |
| `bench-build` (with ss 7.D and #100) | 37266 | a038e8b | `218f5e5af8635173b33a1c66bf493d7a7eb210d4d9ddb772673655daa4a6e7f1` | pass |
| `ct-harness` (with ss 7.D and #100) | 37267 | a038e8b | `8182c52ee0bb7c1f47b041b9423fa5deabf8b51a7f19f119e9c4d9c79c7d97dd` | pass |
| `reuse-lint` (with ss 7.D and #100) | 37269 | a038e8b | `9c174945ecee6c3078263f60d842c1ee650d587b50c91e5b2acde7c02c31ced5` | pass |
| `secret-scan` (with ss 7.D and #100) | 37270 | a038e8b | `11e937a6e46bdad387704cce517a44d3baf393dbf45563a6cc40c5f341a85a1f` | pass |
| `tls-apps` (with ss 7.D and #100, round 1) | 37271 | 7cdde15 | `0f6da5ed8b729d224aed474b7f76a0f45417860a048451f36f6077fd3aab621c` | pass |
| `tls-kit-apps` (with ss 7.D and #100, round 2) | 37272 | 7cdde15 | `c0dd7dca8c696130e3ec8fc07dc983648e161dd4110cae50250613fcfc0a2827` | pass |
| `tls-apps` (with ss 7.D and #100, round 2) | 37273 | 7cdde15 | `731286f78a7460c5db7287c72d3be0872f1bfd1c8f87854655dea6b0a7a88d2b` | pass |
| `tls-kit-apps` (with ss 7.D and #100, round 3) | 37283 | 7cdde15 | `8105c8ce3e4f8df318350ecfb1c4bd4ec3e8d43a37ed0c27392303a1393ce3cb` | pass |
| `tls-apps` (with ss 7.D and #100, round 3) | 37301 | 7cdde15 | `d594f6225433a48473f38697a02712dd9df089f46846e91c900fdb1a7a502fa4` | pass |
| `tls-kit` (kit review, red) | 37328 | caab3d3 | `8a0b58b5af44bb776fd6e4d75b67265404b4565c4b88627cba2fd30ff41f6df6` | fail, as expected: after a kernel crash, `gone` still takes the card away 5 times and binds it again |
| `sw-build` (kit review) | 37329 | 9b11e85 | `1f69e5dde1a020a7f866a85af2c4771f3d1b710ca1c8bdb7d84bb837b3340b34` | fail: the new test's first case began with the fake card still off the bus. Fixed in c1d5d3d |
| `tls-kit` (kit review) | 37330 | 9b11e85 | `bb8eae1a1cf3b4e0e6817b9ff1568b24bbd715bff9caeda109f7cb8bced74563` | fail: the new cases pass, but an old check wanted no removal at all when the load doesn't run. Replaced in ed35e72 |
| `tls-kit-apps` (kit review) | 37331 | 9b11e85 | `327a03efebe44c50bd215bddf0506666f40e0479da018f73e72c96d17227f3b7` | pass |
| `bench-build` (kit review) | 37332 | 9b11e85 | `8f840df963c0f8375dbe35fb62834d0b8ae5c0fb6d6d9cd195a8370eb3d77a1c` | pass |
| `sw-build` (kit review) | 37333 | c1d5d3d | `0da4f383c8ca486196776d1dcf4e6364423abbc8c676f73dd05cb6e1aacc6f1c` | pass |
| `tls-kit` (kit commit) | 37334 | ed35e72 | `85432fd969f88c1ed59e8fb8579fbfe230a32f814ed88276169fb9e8c656c90b` | pass |
| `bench-build` (kit commit) | 37335 | ed35e72 | `9fc7d195c576b8ba856e4f38912594de5fc34262b2569ec65c89015d3a21cc01` | pass |
| `tls-kit-apps` (kit commit) | 37336 | ed35e72 | `1362126d8cbedd344090daee2c76dcdb6e65f2b8e359227eeeed314459e7ee30` | pass |
| `sw-build` (kit commit) | 37337 | ed35e72 | `84a0a51a6edae50de63dfaa597d44ff2276ce19434016ccc756103aefb6a8d62` | pass |
| `tls-kit` (after the session) | 38039 | 7f72b0a | `a382a1e78624bd39d3cad834c38c21b2e0af96b511eba3438344ae337b12b6d2` | pass |
| `tls-kit-apps` (after the session) | 38040 | 7f72b0a | `247fedcad51180c0de326bcfef02f293fac4c5c05a97ab8e2e9487a49f375216` | pass: a step with resets whose figure is missing, or 0, now fails |
| `reuse-lint` (after the session) | 38076 | 7f72b0a | `1b3c71df48d78e4710113d49a9275de0e025c8054f09bdf3b2235004ee5b44bc` | pass |
| `sw-build` (with ss 7.E) | 38073 | 91129b1 | `481798793fa5ff9ef6645f1055dd0fbc4352093c6315d2fbce8183da92b3f79e` | pass |
| `tls-stack` (with ss 7.E) | 38074 | 91129b1 | `029213d17bd4899dded202df32d6ce63ce9aec847ea9d6d42ef102465b055640` | pass |
| `tls-negative` (with ss 7.E) | 38075 | 91129b1 | `dab56c5527f0455fc25f0e7100f5753edabf42e9e8be1d83cbdb7d506aec2f59` | pass |
| `bench-build` (with ss 7.E) | 38079 | 91129b1 | `a1785b83dbb2d82f1d11e2c19310bceb83c10933a617ec7cf1805fa3182a6464` | pass |
| `tls-apps` (with ss 7.E) | 38080 | 91129b1 | `78dfad81f1d4986c30aad77178ef4f1f7b582a0c06bd2fd75ba60886cc105774` | pass |
| `tls-kit` (with ss 7.E) | 38078 | 91129b1 | `9e0f42c7aaaca05ea98567a49f1ab44525173c1cc7c9a0176162be23af931d2d` | pass |
| `tls-kit-apps` (with ss 7.E) | 38077 | 91129b1 | `062904739e3c024bb6277b4b58976f4f81211431873875f915e261b009f02cad` | pass: no program beside OpenVPN, or one that used only the CPU, now fails the step |

**Part 2's set** has two rounds. The first is on 5d14ce4. The second is on a038e8b, which has `main` with ss 7.D (driver, library, interface
version 5) and #100. There `tls-apps` failed once (run 37254, a fault in the test's own set-up, below). Its fix is in 7cdde15, where `tls-apps` ran
three times and `tls-kit-apps` twice; its first round is on a038e8b. The fix changes only `ci/host/tls-apps.sh`, which no other job uses. The kit's archive is the one of `tls-stack` run
37255, `STACK_SUMS` `a650c72314cc1cdb6fd2daa0d13dba9f2e5385252ae336ec2e36f4e16329d208`. The commits are on `evidence/ss-8d-kit-3`.

**After the kit session** only test scripts, the kit script's own checks, the job's time limit and documents changed on this branch. The provider
is the one that the kit ran. f290f6c adds the check that a step with resets prints how many found a job; 77c77d0 adds the check that the
program beside OpenVPN used the card. 91129b1 brings in `main` with ss 7.E (the tool, its load generator and the driver's test script), and what
that touches ran again there.

**The kit's commit is ed35e72,** tag `evidence/ss-8d-kit-4`. The review before the kit session found that `kit-tls.sh` looked only for the driver's
own lines about a lost card. After a kernel crash it would have gone on removing the card and rescanning. Now each single removal and each return has a look at the kernel's lines, and the first bad one ends the step. `gone` also goes from the least risky removal to the most:
no server runs, an idle server, a server under load. Only test and bench scripts and documents changed after 7cdde15, so the other jobs and the archive of 37255 stand.

**What the kit had shown until then:** run 645 (ss 8.C) took the card away **twice**, once per policy, and the server had stopped before the card returned.
A rescan and a bind while running servers still have files of the removed card open had only been rehearsed on the card fake.

`tls-apps` and `tls-kit-apps` are new and `nightly`. At the kit's commit they ran three times each, because `tls-apps` had
failures that came and went while it was drafted (plan 1854, "What the draft runs showed"). `tls-kit-apps` ran three
times again at 502b7bc, because of run 36075. Eight runs that a newer commit had overtaken were cancelled (36090 to 36093 at
adf94d1, 36095 to 36098 at b08e132); they say nothing. **These runs are on the card fake,** and the
fake's times say nothing about the card's speed.

### A red nightly run: OpenVPN handshakes made twice (2026-12-31)

Main's nightly run of `tls-kit-apps` at abc2324 failed: in the step `vpnpens`, after the card's return, the gate counted 43
encapsulations for 40 handshakes. The card fake, the provider and the driver's counts agreed with each other. **The cause
is the test's set-up.** For this run that is inferred; it was seen in run 37072, which failed the same way:

1. While the card is away, the step makes four short sessions. It stops each client about 0.3 s after its
   handshake. The server isn't fully up by then, misses the goodbye and keeps the session.
2. After `reneg-sec` (3 s here) the server wants new keys from a client that is gone. It gives up after `hand-window`
   (2 s here) and tries again, and so on.
3. The next gate's client lands in such an attempt. If the attempt's time runs out during the handshake, the server
   breaks it off. The card may have done its encapsulation by then. The handshake is made again, and that is one more.

**Seen** in run 37072, with the servers' log in microseconds, before the test had paused anything. **Inferred** for run 36766:
its log has no server lines, but its counts and its step fit. Run 37073 shows that a server keeps such
sessions without any card going away. So neither the card's return nor the provider is part of the cause. In real use nobody
loses anything: OpenVPN repeats the handshake by itself.

**What changed.** The gate is as exact as before. OpenVPN's servers now forget those clients (SIGUSR1, the restart
that a goodbye causes too, in the same process) *before* the card returns. After it, such a restart could hide a server
that finds the card only because it started anew. A new check wants no handshake broken off by a server during a gate. It sees the
fault also when no encapsulation is doubled. `tls-apps` now forces the coincidence: a client vanishes, and the gate
starts inside the server's attempt (`ci/host/vpn-aimed.sh`). The gate must reject that. After `forget` the server calls
nobody, so the sequence repeats without the late answer (0.9 s) of the card fake, and the gate must accept it. That shows
that the server no longer calls the client that is gone, not that a late answer does no harm.

**What this no longer tests:** when the card itself is removed, OpenVPN's servers now always get that signal before it returns
(`vpnpens` in `kit-tls.sh`). Recovery with no signal at all is still tested with HAProxy (`happens`) and nginx (`gone`)
when the card is removed, and with OpenVPN when only the device's name goes away and comes back (`hidden`, and the
`chroot` step of `tls-apps`).

**`hand-window 2` stays.** It must be shorter than the 3 s between two renegotiations, and those are short so that a test
sees renegotiations at all. OpenVPN's default is 60 s. That would make the coincidence rarer, not impossible, and would hide
a server that calls a client that is gone.

| Job | Run | Commit | Log sha256 | Result |
|---|---|---|---|---|
| `tls-kit-apps` (main, nightly) | 36766 | abc2324 | `e28bf306623b1d35affe4dd24a693862f25642da3e677eef93b69df2d05ec09e` | **fail, not expected:** as above (cause inferred) |
| `tls-kit-apps` (search 1) | 36905 | a324f8d | `92f8a200fe4170d6470d2ba6f7cf8880360bfa166c7513fe347b8f7393966184` | cancelled after 87 min: the search script waited for the servers' end, which never comes. Says nothing |
| `tls-kit-apps` (search 2) | 36979 | bf18d2d | `7571c612a16e5e2d2eaf50dfc2c9784f17321446c9ba32c96a765d847521d9dc` | cancelled after about 50 min, for the same reason. Says nothing |
| `tls-kit-apps` (search 3) | 37045 | 55db1c0 | `05a4fb7a459b0a56fc057126ca122681d42a8f1ff0c4707bca357d3fc41dbf5c` | fail, as every search run (it is no test). Paused clients and busy CPUs: each gate's encapsulations match its handshakes |
| `tls-kit-apps` (search 4) | 37072 | 9371870 | `0fbc2023e368c5122199363ef1d2cfe90e1d5f454657b73e24a7bb38b15c3d3b` | **the fault, seen:** in one of 18 rounds 41 encapsulations for 40 handshakes |
| `tls-kit-apps` (search 5) | 37073 | 4498635 | `db5edc1200151ee5435ea7212f2f57159431b766f7eba7ecd3bde4de6b0cab50` | no card goes away: all 21 gates exact, but from a gap of 2 s on the servers break off attempts to reach clients that are gone |
| `tls-apps` (new check, red) | 37085 | bd2625b | `64725329ba53ec7fd0667bd6824b09e5daf64b0cfe63b4e00899c03619161890` | fail, as expected: without the fix, servers broke off handshakes at all three places. The gate itself passed. The late answer wasn't set yet (the card fake's tool had no `lag_ms`), so no encapsulation was doubled |
| `tls-kit-apps` (new check, red) | 37093 | bd2625b | `ad11eb804b2b9100302362ee6ca80d89e6317d3e24484e18bb4b7c99ef8f4f3a` | fail, as expected, only at "software: the card back": 6 handshakes broken off |
| `tls-apps` (fix) | 37109 | 726268c | `fd0860b359b6070dcae1c04ae60fa3b8a62dcdda2fa480d82805140b8694f481` | pass. The forced case: 3 encapsulations for 2 handshakes, rejected; after `forget` the sequence passes, without the late answer |
| `tls-kit-apps` (fix, round 1) | 37120 | 726268c | `6f619ddf348e6181bb5576bab7c789e4a6ab63d129c7a7bcf84e4312fce0f9a3` | pass |
| `tls-kit-apps` (fix, round 2) | 37140 | 726268c | `87d619ef8b827c8d5a204bd05876c149359b8b12170d17c72504de975f61b24e` | pass |
| `tls-kit-apps` (fix, round 3) | 37175 | 726268c | `f1eb12c2ebe543af4ecc47437d7e098972af24d04cf7487fa9632cfcb40f0767` | pass |
| `tls-kit-apps` (final, round 1) | 37198 | 095750d | `f539083954cf58e42132b278f1d068b2c882b9139292afbcf83459dcf3d5a7b9` | pass |
| `tls-kit-apps` (final, round 2) | 37210 | 095750d | `1293609fdfc2966c602b4a6a7994a390c38bd694be64f087ce65e96ff4a16edc` | pass |
| `tls-kit-apps` (final, round 3) | 37212 | 095750d | `f82af4c4258521ec40d044e86a0319302bf369a9375a5c772c9452b6639dfc7c` | pass |
| `tls-kit-apps` (final, round 4) | 37211 | 095750d | `afba259687f4aaa1d191ae57c5cfc5098f748bc08cb4a42661e27cea0e2ad01d` | pass |
| `tls-kit-apps` (final, round 5) | 37213 | 095750d | `62ef41dc6644fb9b4119b51a27d732de0b25e3b7066e9c748d9ab66fc71d17f3` | pass |
| `tls-kit` (final) | 37199 | 095750d | `b7a191684e04d695b96f6ec3b63ac28e447c16b6e670a5ddd8c39b8e71fe47a6` | pass |
| `tls-apps` (final) | 37217 | 095750d | `bab1ccd426df4c049f8f70b5ac309376fa1ab9eca1204e9ec6fd434800ffb113` | pass |
| `tls-apps` (ss 8.D part 2, red) | 37254 | a038e8b | `eb47188ec6b2bfaa0ee608835d5d4a8a91154c0cbcb20c642e2961f7b8a6afd9` | **fail, not expected,** in the forced case only: the client that is to vanish got no session within 10 s. It started while the server still paused after the last goodbye. This log has no client or server lines; the cause comes from 37257 |
| `tls-apps` (measurement) | 37257 | 04b6667 | `d79af1051c1bfa9d98c919f0ac9445f110f57f8d78beeae4ed42e0c20627996c` | fail, as it must (it is no test). 33 clients at eleven moments after a goodbye: in the server's pause a session takes 6.1 to 12.7 s (14 clients, two over 10 s), with the server listening 1.0 to 1.2 s (19) |
| `tls-apps` (waits for the server, round 1) | 37263 | 7a4fb79 | `91ae9c3c5b4beefa9227dc01d3a401a0ec4a79e8a6a1b769cfed1233e9dd16c9` | pass |
| `tls-apps` (waits for the server, round 2) | 37282 | 7a4fb79 | `98b80aadf699498529fbb24b86e3ea177cb0bb742786197f2318870fba237e5d` | pass |
| `tls-apps` (waits for the server, round 3) | 37284 | 7a4fb79 | `369fd98840f353bf5357fcf284e2d27c15f117a4c284ab2819cfdde42d82d063` | pass |

The search runs' commits are on the tag `evidence/ss-8d-vpnwhy`; that code is not for `main`. The commits of the other runs are
on `evidence/ss-8d-vpngate`. The final runs are on 095750d, which has `main` with ss 7.D. The last five
rows are later: a038e8b is on `evidence/ss-8d-vanish-red`, 04b6667 on `evidence/ss-8d-vanish`, 7a4fb79 on `evidence/ss-8d-vanish-fix`.

## ss 8.C results

Design 1829, plan 1847: the provider and nginx on the real card. The kit runs, 580 to 648, are in
[`docs/hw/runs/hw-ss-8c.md`](../docs/hw/runs/hw-ss-8c.md). The host runs on Subaya are below: the archives that
the kit runs used, the rehearsals of `kit-tls.sh` on the fake card, every failed run, and the final set.
The kit scripts' commits are on `evidence/ss-8c-kit` and `-2` to `-5`; the final set's is on `evidence/ss-8c-runs`.

| Job | Run | Commit | Log sha256 | Result |
|---|---|---|---|---|
| `tls-stack` (archive, sessions 0 and 1) | 35099 | 4fd4a6b | `95f544bba7716219fed085180839349550672150469b7e5fcead595fa9a14743` | pass |
| `tls-kit` (rehearsal) | 35098 | 4fd4a6b | `376329a8828ca7f4c94180773419182a7871725873d606604fbcde5d0663b459` | pass |
| `tls-kit` (review, red) | 35139 | e95f7d9 | `303a543006fc813f24d328dbf80efd431a6cc62afa7d4a97fd5f83d356310ca9` | fail, as expected: cases added for the review of 4fd4a6b show its faults. Fixed in 06e1883 |
| `sw-build` (review, red) | 35140 | e95f7d9 | `a93a8a267d484714788bb7ce595db3e64a8df466475c08534c3ca9d09acf4f5f` | fail, as expected: `run-driver_test.sh`, the same review |
| `tls-kit` (rehearsal) | 35142 | 06e1883 | `8f6451da61ad12bc2bcd8858fa7ba8624b5ae9b1966b378e61f82bdb70f9af39` | pass |
| `tls-stack` (archive, runs 592 and 594) | 35146 | 06e1883 | `2bf2c16f8ddc5bb351b20cc1ca19ea0206683402e41dd29508d17afd8ff1f8a9` | pass |
| `tls-kit` (red) | 35187 | 9c6a5bb | `811e29bd558982090374a9248e41b137e3b3972ab59a59847fd7d1c5f702a863` | fail, as expected: three more faults of `kit-tls.sh` shown first (`load`, `red-kills`, `red-cancel`). Fixed in 99d5f7d |
| `tls-kit` (rehearsal) | 35190 | 99d5f7d | `00be7ad394e4ca1a7f09fc243cd10016ebcd9b7465c5d5c83a08bf3e28c7a621` | pass |
| `tls-stack` (archive, runs 601 and 603) | 35209 | d34b5ee | `2ee316f615046dd76abf7d3bfbc6115b882e8c619276b0b605d499cfa6abecb7` | pass |
| `tls-kit` (rehearsal) | 35232 | d933ff3 | `c723daa6abfbacae6d695ac5a4767f087d1c16ebbe168ac5ccd9ed3ee534db85` | pass |
| `tls-kit` (red) | 35298 | 5c2bf77 | `1e6faf2f5ee48e4cc8fac5511f89ce2a188f1917f1b338fece866c7d1c6966b7` | fail: an apostrophe ended the test's own awk program. Fixed in 3f62b5f; no file that runs on the kit changed |
| `tls-stack` (archive, runs 611 and 635 to 647) | 35300 | 5c2bf77 | `298ad3a193fffad959bbf6f84b0844af49f950d311c229da509bef7b7daef91d` | pass |
| `tls-kit` (rehearsal) | 35322 | 3f62b5f | `d0d79ae67d56c17b4ff7d1770ea7411f1184127bf6657140a9a1221a8ef276bb` | pass |
| `tls-interop` (final, first try) | 35876 | ea8b5c5 | `ea022a60d53721c7d68001b1d8937244d0f53327cb32d6c508a45a5d248a7d53` | fail: the compiler crashed (`gcc` 12, "internal compiler error: Segmentation fault", on the unmodified `crypto/ec/ec_key.c` of OpenSSL) before any of our checks ran. Cause not known. Rerun once |
| `tls-kit` (final) | 35874 | ea8b5c5 | `13ddf036261943cb3381527f06091d1912b1f01b8bfe250aebf3b00312c3eda6` | pass |
| `tls-stack` (final) | 35875 | ea8b5c5 | `11fffe2e22f6f61d2a2d61795c46c9635fae928da879783c9f78b07391f5f96a` | pass |
| `tls-interop` (final) | 35950 | ea8b5c5 | `11a0dc30b21855d45683181702e0d82e7cce57998886339d4330323b0caca2bf` | pass |
| `tls-negative` (final) | 35873 | ea8b5c5 | `89c0c35da848957c66842b8bd6ab81577997fdec26ce6211dd9427de3ab68e98` | pass |
| `tls-smoke` (final) | 35883 | ea8b5c5 | `355478727122e15e8ea3d348b2c7efd00edd7cf3ddbe94049f70c87ae2ea31ba` | pass |
| `prov-kat` (final) | 35888 | ea8b5c5 | `5bef41c9052403cc5b8743ee3d6d5cc028dc8061450e194fbd231d400d3d4d58` | pass |
| `prov-secrets` (final) | 35890 | ea8b5c5 | `e6cec4bc99b61bc4a531603c28f2cf4fb82683796407b650f3438ebc53ed4a1f` | pass |
| `prov-mutants` (final) | 35892 | ea8b5c5 | `1158e879766e75c1038a181ba4931ec6bf83f9b3bcb8426b014698d0b5ecdd49` | pass |
| `sw-build` (final) | 35895 | ea8b5c5 | `be48376d2cbe6279984820d7ccfc9b7c791a744f9940cb3154cf200919aecd0b` | pass |
| `drv-build` (final) | 35898 | ea8b5c5 | `19308c3e26abeab47704cb9829a243d0d11329b575362fb0641aeebbde2e6f81` | pass |
| `bench-build` (final) | 35901 | ea8b5c5 | `4bdef93be62d4ce7990d6b9f8bd48d86815ef8c9fcd32e2ed982071fbf45cb94` | pass |
| `ct-harness` (final) | 35900 | ea8b5c5 | `5cbc9e7afab1f6df48d863526a8056b7ebfbec293794bf74403ae497442a37c0` | pass |
| `disclosure-check` (final) | 35903 | ea8b5c5 | `de5e09d3a207c233e508a7a5341f351e1321a09ee0c988180af1ac97b6deffd0` | pass |
| `reuse-lint` (final) | 35946 | ea8b5c5 | `f047912c6cb486f683c437cfd3bb0624bea329b08e0125dd58f30acfc8e0e14f` | pass |
| `secret-scan` (final) | 35947 | ea8b5c5 | `2e23102bd1a1903ab3023ba7811d758bfe1cb2fcd06bb2ed4f7ace6d047dbf5a` | pass |

`tls-kit` is new and `nightly`. It runs every step of `kit-tls.sh` against the fake card, and cases that must
fail. **It says nothing about the real card's speed:** the kit's record does.

## ss 8.B results

Design 1829, plan 1840: unmodified nginx 1.30.9 serving X25519MLKEM768 through the provider on the fake
card. Every run is a host run on Subaya. The final runs' commit is on `evidence/ss-8b-runs`, the red ones
on `evidence/ss-8b-lock-red` and `evidence/ss-8b-gate-red`.

| Job | Run | Commit | Log sha256 | Result |
|---|---|---|---|---|
| `prov-secrets` (Task 1, red) | 34907 | 08abc8b | `10d14af8434c5db1fef63bd2a1b5aa7dd9a7cc5a4b86218ec3fa6bb0962ab05e` | fail, as expected (red): a second program with the same stats file hangs, and refusals over a bad setting aren't counted |
| `tls-smoke` (Task 6, red) | 34913 | 7ef0067 | `cb47fa86fb190b8d4ac88c0e795e561420b742b7e96e8011b4507565d3b4f5b8` | fail, as expected (red): no gate yet |
| `tls-smoke` (Task 6, alone on the lane) | 34916 | 1f8a97b | `bd0926e72101a2af65e7ac1cfbd76e034724ac2fed8584f236cf7eff24629b9a` | pass, 222 s |
| `tls-smoke` (final) | 34919 | 2aaca09 | `efd41de23c6283d6024579a89bf5628f57d290b1cc861769a302c2b36176cf6f` | pass, 220 s: one NIST case per operation, and 50 handshakes through the gate |
| `tls-stack` (final) | 34918 | 2aaca09 | `46e22ef66550fa5350dcc2ce390282fabc886e8b8b197b8a5f8df60732692d3c` | pass: the archive runs from another directory and holds no key and nothing of the fake card. It needs glibc 2.34 or newer (built on Debian 12) |
| `tls-interop` (final) | 34920 | 2aaca09 | `2ab0c09e73886caeaa4477b66a8fdb6bf0403705c3c0380268d73ada28a44ede` | pass: 1,000 handshakes with `ss-tlsload`, 20 with `s_client`, 200 with Go 1.27.5 and 200 with oqs-provider 0.12.0, none failed, the gate passed each; liboqs 0.17.0 and the provider agree for 10,000 rounds each way |
| `tls-negative` (final) | 34917 | 2aaca09 | `603521a9c3dd1bdfc3ec4fd479daf260554bf72d1fd29b3327742ef543224eff` | pass: 144 checks. Every fault under both policies as a TLS client sees it, ten key shares, and eight runs that the gate rejected |
| `prov-kat` (final) | 34921 | 2aaca09 | `3f96a3c9b63646c0bc9d097804799bbff5590c470abe92c8344f2e8b295097c7` | pass: 5,261 checks each for the provider and the twin, 340 in the failure table; no late wait past the 130 ms limit |
| `prov-secrets` (final) | 34922 | 2aaca09 | `0dbcdafdcebb6c757cf39a8ca6fbaec274e98838f39910a53109319a56800642` | pass: the secret search (325 checks); threads, forks, outages and shared stats files (943) without and with ASan and UBSan; the failure table (340) with them |
| `prov-mutants` (final) | 34923 | 2aaca09 | `2ccb847ecc74d12efc5a6cdf3ec7ad6332a6948b5e766c8856197966324c3259` | pass: ten broken rules, each caught by the check meant for it |
| `sw-build` (final) | 34924 | 2aaca09 | `08748c9391f11d743572ba985cad1a7bf9d312cdb30530bcfee65f5aef159c0c` | pass |
| `ct-harness` (final) | 34925 | 2aaca09 | `e156a802bf801099f558360dd45500b7ec478c62a9019c5a29dcd96e7e2a593f` | pass |
| `disclosure-check` (final) | 34926 | 2aaca09 | `a1fc310a4ecab649da02635ffc849b2d5e24159e3870bf3f1c630c76e868a5e9` | pass |
| `reuse-lint` (final) | 34927 | 2aaca09 | `208ff80246ff7bb6687529c188ea45c0737e65ece3359fa9732652ac16258470` | pass |
| `secret-scan` (final) | 34928 | 2aaca09 | `554080d591a513fc351216491633f050121001a8f28aa3c4342e7ecf75698a3e` | pass |

**A hang in merged code was found here and fixed (Task 1).** A second program that loaded the provider
with the same `stats` file waited for as long as the first one ran, because a `flock` outlives `close()`
while a mapping keeps the file open.
**`tls-smoke`, the only new `pr` job, takes about 220 s**, of which some 200 build OpenSSL and nginx; a
crowded lane took 315 s once, in a draft run. The archive of run 34918 is for 8.C (sha256
`c48af44ae0722d0b5d64b1022fb13d90f4e99b98250d404ed2cfbd403fbec7f1`); its hash differs from run to run,
because nginx keeps its build directory's name. **Nothing here ran on the kit** (8.C). Times and handshake rates are the fake
card's, on a shared machine without AVX2, and say nothing about the card's speed. One earlier `tls-stack`
run, 34911, failed after its checks passed: the archive went where the lane doesn't collect artifacts.

## ss 8.A results

Design 1829, plan 1833: the OpenSSL provider (`sw/provider/README.md`), off the board. Every run is a
host run on Subaya. The commits are on `evidence/ss-8a-runs`; the first row's is `evidence/ss-8a-wait-red`.

| Job | Run | Commit | Log sha256 | Result |
|---|---|---|---|---|
| `sw-build` (Task 2, red) | 34417 | 13bae74 | `fe92f62f15509dac56c329ec2b7f30328d37c84d50288a5829c07530204c5326` | fail, as expected (red): no `ss_set_wait` yet |
| `sw-build` (Task 2) | 34418 | a287b34 | `1d3358bca2449b3fc3be586e087174267084bf923f1fc42903a8ff29b735ba00` | pass |
| `disclosure-check` (Task 3, red) | 34423 | 67f2e58 | `172898df8bd5d1be951a98b2df7a47ddcdb62feeba66672b1df9036645316c38` | fail, as expected (red): OpenSSL and liboqs have no row yet |
| `prov-kat` (Task 5, red) | 34426 | b81883f | `7082d1bb302c996055c9303716721eb3e44a96dca91aa80690a7e6c655d08cd7` | fail, as expected (red): the tests are there, the provider isn't |
| `prov-secrets` (Task 8, red) | 34427 | f571777 | `6c647e36bb0c46d42fbf0c1447a5e317493fe6dc41874309e2641dd204bbadb5` | fail, as expected (red): the outage checks on the first card backend. A thread with a context from before an outage reported it again |
| `prov-kat` (final) | 34421 | e97857d | `d179c270fa32f43171749ad94e463099f9f5d16a0b104e3cf72f666653f319a5` | pass: 5,241 checks each for the provider on the fake card and for the liboqs twin (all 167 NIST cases, 1,000 chains, the hybrid with stock OpenSSL), 247 in the failure table, `slotshield-provcheck` in 12 start-up cases |
| `prov-secrets` (final) | 34425 | e97857d | `fd99b8577b5462cf304d986daebbbd5e0ed1f02fc0297318e1d26cbe646786ee` | pass: secrets 325 checks, threads, forks and outages 930, and `procs` and `fault` (247) again under ASan and UBSan; the secret search ran without them |
| `prov-mutants` (final) | 34442 | e97857d | `6c0272661ca85c1a585ac85715b3493136655dd93608eb6d94291deac8896c65` | pass: six broken rules, each caught by the check meant for it |
| `sw-build` (final) | 34444 | e97857d | `aeae536590798c0bfb7a25bc82ca7d8a10f9658a0650a665e7ea41532fddb706` | pass |
| `ct-harness` (final) | 34443 | e97857d | `e696491fcbb8868030d4c462b44def71c407ba85dfbc8e6129ef4ef5f290abc9` | pass |
| `disclosure-check` (final) | 34420 | e97857d | `b4f7e729c2a8b1d9c5b0ebdbb7c601de3ed47df416f5cb6b6760ad4826c6f13f` | pass |
| `reuse-lint` (final) | 34422 | e97857d | `3d380c7c52217efb4ea1413c25ac99992ee9407a075e2d10b70c30dfffb8752b` | pass |
| `secret-scan` (final) | 34424 | e97857d | `e5bf225b9d7add4a72dcd1f0f67bb4c4f0a390b75df4a8a5a522cec194aa2964` | pass |

**After PR #91's review** (load on the known-answer job, the time limit, signals; plan 1833, decision 10).
The commits are on `evidence/ss-8a-runs-2`; the red `prov-kat` commit is off the branch, on
`evidence/ss-8a-review-red-3`. These runs replace the "final" ones above.

| Job | Run | Commit | Log sha256 | Result |
|---|---|---|---|---|
| `sw-build` (review, red) | 34508 | 7273079 | `2e8df88df0cd61d4373ec1d9d5c93db91f931a0abebf08f4a6da7cfc41b12378` | fail, as expected (red): a signal restarts the library's whole answer wait |
| `prov-kat` (review, red) | 34776 | 4a1f551 | `2089d449bc012048b216c1f7dcd5aedb8bf0525cea6b958ce52d1e7e79a1b337` | fail, as expected (red): the final tests on the provider before the fix: load on the known-answer job marks the card down, no 1 s at start-up, two empty keys don't match |
| `prov-kat` (review, final) | 34774 | b810a1f | `906f66d1b17e84ac15308b413ebc3110064b8c4404406b1affe34b7e0e7dd1c4` | pass: 5,261 checks each for the provider on the fake card and for the twin, 333 in the failure table (load on the known-answer job, late retries, a slow start), `slotshield-provcheck` as before |
| `prov-secrets` (review, final) | 34771 | b810a1f | `3d2a0f8f289c87b2639a533e45f0b7db2f009bf256a647a6640a37405fd4a563` | pass: the secret search (325 checks, built without a sanitizer); threads, forks and outages (930) without and with ASan and UBSan; the failure table (333) with them |
| `prov-mutants` (review, final) | 34779 | b810a1f | `bc0f04e6265c7ff1cef27e83d87df7d267d8f37f93a2d3e982bb4987f58d7436` | pass: nine broken rules, each caught by the check meant for it |
| `sw-build` (review, final) | 34775 | b810a1f | `89e3d7d6b9f8e52f9bcafec21a24271f16c2e751a7385e029dce9ccb1764beb3` | pass |
| `ct-harness` (review, final) | 34778 | b810a1f | `8d0bb1d70ea1703209578b1c3ee6e776b4dea5708523842f377910d308735723` | pass |
| `disclosure-check` (review, final) | 34772 | b810a1f | `ca4008a0fc5dc17aad0667384df5a6401e9e6d808385c86e404da85003df301c` | pass |
| `reuse-lint` (review, final) | 34770 | b810a1f | `b05af3a80ce99d1cee72e2fdc97382b8336749eef8f7e78cb9cb66b873b2e35c` | pass |
| `secret-scan` (review, final) | 34773 | b810a1f | `7af4bb28a9c1cf9bbfa7ad30c517bb26b78c4b5b127507c45d0e777e1e08ac43` | pass |

Five earlier runs failed on faults of the tests' fake card, not of the provider. Two of them crashed (below). The other three: `prov-secrets` 34506 and
34583 (its own computing used up the time limit) and `prov-mutants` 34721 (its ring was full again for
every new context). The tests were fixed, and every job ran again.

**Two runs were missing from this ledger** (added with ss 8.C): `prov-kat` 34501 (log sha256
`9369b76a8a604213b80c00ba4306894fdc2544a72a366959514365f952d954d8`) and `prov-secrets` 34504
(`8125177f2796cf854dddaa83430c250bf271d86a2b2ab3d89ba9b1c27990f713`), both at ef9585e, a commit with tests that
had to fail on the old provider. They failed, but **the test program also crashed.** The fault was in the card
fake (`w_reap` in `ss_prov_open_fake.c`): told to spoil an answer that was empty, it changed a byte 4 GiB past
the buffer. AddressSanitizer in run 34504 names that function and address. Fixed in 632ad13. The fake is built only into the test
module, never into the provider that a server loads. Run 34776 repeated the red tests on the same old provider
sources with the fixed fake: 40 failed checks in `fault`, as expected, and no crash.

**OpenSSL ignores a provider that won't load.** A draft of the provider refused to load without a card,
and OpenSSL 3.5.10 carried on with its own ML-KEM on the CPU, `config_diagnostics = 1` or not (draft
host run 33881). So the provider always loads and refuses what it can't do, and `slotshield-provcheck`
catches a module that isn't there (design 1829, "Correction").

**What isn't proven here:** anything through TLS (plan 8.B) or on the kit (plan 8.C). The lane's CPU has
no AVX2, so the twin is shown to be correct, not fast.

## ss CT.B results

Design 1827, plan 1831: the timing runs on the kit. The host runs on Subaya are below; the kit runs 570
to 579 are in [`docs/hw/runs/hw-ct-b.md`](../docs/hw/runs/hw-ct-b.md). The commits are on `evidence/ss-ct-b`.

| Job | Run | Commit | Log sha256 | Result |
|---|---|---|---|---|
| `sw-build` (Task 1, red) | 33827 | 03bcda5 | `b90bc538528f4880bff564d7e10acb14808f63f058a54ab24055082eda12eec8` | fail, as expected (red): the five new cases |
| `bench-build` (Task 2, red) | 33828 | 630cf78 | `f6e006571901be2767917f415be1cd5d24bf2c3081418739e087ecdcc5bee6eb` | fail, as expected (red): the seven `captures:` cases |
| `sw-build` (Task 1) | 33835 | 6fba472 | `3c32f1c6b4ce935464997e573b9b9f68fdf0cda53453aafb0212b8b6f9d66018` | pass |
| `bench-build` (Task 2) | 33834 | ea8b15d | `328ade9ac79c2a0c5aa43c027acf1ae987dde55fc5ceb97095e91f01f9403656` | pass |
| `sw-build` (Task 3, the commit the kit runs use) | 33847 | b3d3a2e | `f56fb4e0c3faab88c5b2523d619bb8eafa5074e5b37c398e3cfa28cf89f63d1f` | pass |
| `bench-build` (Task 3, the commit the kit runs use) | 33846 | b3d3a2e | `6f8d82b0c4fd30cfcf69765001b01a77e10513ed6585d1ad1d6cd5464d962972` | pass |
| `drv-build` (Task 3, the commit the kit runs use) | 33845 | b3d3a2e | `9bc497582625aa91c57f5eb7931d74c355934f000b82ddf7f88aab85320c0b19` | pass |
| `reuse-lint` (Task 3, the commit the kit runs use) | 33844 | b3d3a2e | `4fd9d4ba9cf873448dc689abd021af6fc38babdd7e3bfc2f03ece916081ffc4b` | pass |
| `secret-scan` (Task 3, the commit the kit runs use) | 33843 | b3d3a2e | `563cfa07c3476adf9ced32e0190669835a9b0f3337a42b56da6d924d6d2ef698` | pass |
| `sw-build` (Task 7, red) | 34414 | 09b44c4 | `ae5b014a766a55d79ffd1fafe9ab3dd860710acec12357a24d4bcddbe8154b79` | fail, as expected (red): 13 of the new checks |
| `ct-harness` (Task 7, red) | 34413 | 09b44c4 | `82b930691b8c575eeff32b8d05b74b22ee9b98c9d6aac4daa08d6ebaa5c451b2` | fail, as expected (red): known and inject, which now look at the new crop |
| `sw-build` (Task 7, first attempt) | 34415 | 53dfb65 | `dc98263c76671a5034aa1b9b42eb9b259cac90e559ad908183749c30fc5e3c67` | fail: the share below the crop doesn't see jobs that leave the second peak; the mean of all jobs does |
| `ct-harness` (Task 7, first attempt) | 34416 | 53dfb65 | `6adc98b8bffe88b6a2db0ae94b7d3d87a9abb399d3c363724b1c4235c5b06160` | pass |
| `sw-build` (Task 7) | 34429 | 296bc99 | `8959fdbfe5854e6fae19057687cd0b1f4ff82c5a6b796ab87b5bdaf0f04d5418` | pass |
| `ct-harness` (Task 7) | 34428 | 296bc99 | `06fca68b2693522dfb538a01a217261ea9c592aa86a9fe5e93d0e2cdbd788303` | pass |
| `sw-build` (mutation floor, `evidence/ss-ct-mut-b-floor`) | 34432 | 2c7e029 | `71d46c654184b23fc3042a618cd189619044bfd11aaee89b9d63f5914ad0ff75` | fail, as it must: its named check |
| `sw-build` (mutation share, `evidence/ss-ct-mut-b-share`) | 34430 | f9243e2 | `39f64b28728ee869cc1dfec318b76fd2ec49690a491520c20e6692666bd6bed9` | fail, as it must: its named check |
| `sw-build` (mutation step, `evidence/ss-ct-mut-b-step`) | 34431 | 8177fe2 | `5ebee6cff54bf1fdd02c118704e26f93c6c26b9e5b3a98350284f189d4370e11` | fail, as it must: its named check |
| `sw-build` (Task 8, before the review) | 34436 | d3b3928 | `02b40734cfc1c33a44c3c119dd302ce901794ebd2fd6f82f0f46f8dff03fe5fe` | pass |
| `ct-harness` (Task 8, before the review) | 34438 | d3b3928 | `9034d60a263276a8c4b88fd080ad9506029a6174f9e04df96b2c433f14119cc2` | pass |
| `bench-build` (Task 8, before the review) | 34439 | d3b3928 | `034713eca18471f1c299639b9ca3896937bc0f682477edd5842ef97986a27e99` | pass |
| `drv-build` (Task 8, before the review) | 34441 | d3b3928 | `5b2bbbb94c43de21ffb5154d45d8e673f5712d5403b2d91742e31e10b76a719b` | pass |
| `reuse-lint` (Task 8, before the review) | 34440 | d3b3928 | `23bff1c21ac0534555ccb4acaeecaabaeebf0c383c455eccfac621bf45d35b05` | pass |
| `secret-scan` (Task 8, before the review) | 34437 | d3b3928 | `d4fcedf0639c2ecddd60c6336c748806a8afd4cdbde634c1eee412aab11f73cc` | pass |
| `sw-build` (Task 8, after the review) | 34477 | 722bc68 | `140688f85689d944cd47aa95c85d77ea72124b368f3f68d279632cfedc60414a` | pass |
| `ct-harness` (Task 8, after the review) | 34476 | 722bc68 | `e10ff04f34161c3830554e5ea90b908fecaa41412771d9f04ac238d1bf798e1e` | pass |
| `bench-build` (Task 8, after the review) | 34478 | 722bc68 | `166e6732201abc4571f2cc31fdbbc9dc87768189da437af8ed681708936cb660` | pass |
| `drv-build` (Task 8, after the review) | 34480 | 722bc68 | `5453e8a1354ea5d5ab816cfc12bfceb94dce5437f471cb0d90cb97fcef19cf68` | pass |
| `reuse-lint` (Task 8, after the review) | 34479 | 722bc68 | `490ecdd5d13d41c871e21fcfca3e685b6d09c6324a6ecd499c2f756e2e9652af` | pass |
| `secret-scan` (Task 8, after the review) | 34481 | 722bc68 | `bd7ff6ffa9f0d48fd80fdeca256df552e469c22957d251a0f41e92b0f6bcc6ce` | pass |
| `sw-build` (Task 8, after the second review) | 34496 | 507c4e3 | `75e2f0e846547736df53eca0a3bcf3825a0d81c95912818ac5b6fdfd87c14b74` | pass |
| `ct-harness` (Task 8, after the second review) | 34494 | 507c4e3 | `b7e0ea7436546f5fae67a2f2ad4d08fa93a5d3d0037c1ea7c5467fcdfefbc19a` | pass |
| `bench-build` (Task 8, after the second review) | 34491 | 507c4e3 | `3eef5916e81b5c5370cb4c457be0310cc7521f29841b84a919051a3a28255e33` | pass |
| `drv-build` (Task 8, after the second review) | 34492 | 507c4e3 | `f88c711639346d4d457573c0166698e45130818061bf7b6ae69c2ca23205981b` | pass |
| `reuse-lint` (Task 8, after the second review) | 34495 | 507c4e3 | `9c02de42375a83db4a5e9bb79c322267d15a536c8e15015ff6768eaf3cbd01d9` | pass |
| `secret-scan` (Task 8, after the second review) | 34493 | 507c4e3 | `e697f6c6738ecb4eab08fcf0f395e8e00520e0ce34d5e4ed7ff17811eb46f632` | pass |
| `sw-build` (Task 8, the commit for the second session's runs) | 34555 | 12c86fb | `e5a7c8706fcefaabfc12592016a56bf0fe03e9b839ecea540c2e77904db7bc63` | pass |
| `ct-harness` (Task 8, the commit for the second session's runs) | 34560 | 12c86fb | `6fbd015966cc37b57c1e3b5e9171be09078adcbf4a9291934cb5303da209ef84` | pass |
| `bench-build` (Task 8, the commit for the second session's runs) | 34559 | 12c86fb | `06284ef54cff9f178ec0091f73c9b318a5ce3a16e5fe17495c3f84ade332b950` | pass |
| `drv-build` (Task 8, the commit for the second session's runs) | 34558 | 12c86fb | `c401214dbb2fe1d736f743a929f273f3b5d40898456656b9f04743aba8ccb18b` | pass |
| `reuse-lint` (Task 8, the commit for the second session's runs) | 34556 | 12c86fb | `466e78a3cbb264cfcd8be0f4b0e2bcd472679bf8bbc437fb56c272112a08f0cb` | pass |
| `secret-scan` (Task 8, the commit for the second session's runs) | 34557 | 12c86fb | `6de52f2c715d3a75c9dc5a311d161809e8ae59597d38d4f11e6d52e87c4fea4e` | pass |
| `sw-build` (Task 6, with main ac62256 merged) | 34822 | 35f4b07 | `f05e5a788534687774224e5300390995136f90f0a2e2cfb55be3aac169b31d30` | pass |
| `ct-harness` (Task 6, with main ac62256 merged) | 34821 | 35f4b07 | `6ce723450d1f3aeaf7fda09f7de9b6cdaa54be0a15d4bd6510bc4f4a95531821` | pass |
| `bench-build` (Task 6, with main ac62256 merged) | 34818 | 35f4b07 | `1b6dd9c08c578190920a754441e7a12fb9799ba741ef5e9b441f33ff1a6f6c49` | pass |
| `reuse-lint` (Task 6, with main ac62256 merged) | 34819 | 35f4b07 | `0c0d050ef3812b6d39c08f9bd475dcf1e8b4793d7e61bad304cf2992fde47c13` | pass |
| `secret-scan` (Task 6, with main ac62256 merged) | 34817 | 35f4b07 | `091391b3e8444d6ca7d59e7d2234e0eba09039c94ae8f9ffda0ee4104eb3c747` | pass |
| `drv-build` (Task 6, with main ac62256 merged) | 34828 | 35f4b07 | `7b21409079f395cba1354d13a36c1e32871285600ad4d20ae4341b2461f0d70e` | pass |


## Subaya and RyuSim issues

| Issue | Effect on us |
|---|---|
| RyuSimAlt#921 | the engine's UVM bench doesn't build on 2.4.1 or 2.4.2: `ryu_schedule.1.cpp` includes `ryu_cls.p_uvm_pkg.hpp`, which schedules an NBA on an incomplete `TimeSlotScheduler`. Reduced to `uvm-smoke` + one `SsMlkemTop` instance (sims 25189, 25196). **Fixed in 2.4.3**: the bench builds and runs (sim 28866 on) |
| RyuSimAlt#920 | an element of an unpacked array of queues passed to a `ref` argument binds a const `SvQueue` (23-line repro, sims 24867/24864). **Fixed in 2.4.3**: `mlkem-uvm-errors` passes (sim 29505) |
| RyuSimAlt#922 | a false "combinational cycle" warning for an element-wise OR chain over an array in a generate (sims 25206/25207; diagnostic only). `SsMlkemPolyFile` uses a function instead (David: keep) |
| subaya-platform #1244 | open: `suya ci run` refuses a commit by SHA when only a tag points at it (422, "not on a branch or tag"). `ci/run` sends the SHA for Libero jobs, so push a branch, not only an `evidence/` tag, before a build |
| subaya-platform #1241 | open: an invalid `.subaya/project.toml` on `main` is refused without a visible error. Two `pcie-diag` App blocks were on `main`; PR #68 removes one (7a1661f). After any manifest change merges, run `suya app list` and look for "not synced" on stderr: its exit code stays 0 |
| subaya-platform #1200 | open (friction): `suya hw run --script-source repo` runs the script at the build's commit, so a bench script newer than the build can't run against its bitstream (run 319). ss 4.C used inline `--script` logic instead (`hw-318-322.md`). ss 5.D sent its guard inline too, and met the limit of 4,096 characters a step |
| subaya-platform #1197 | open: `suya hw run` programs only a build's own artifact, so a vendor reference `.job` (AN4597's Splash Kit PCIe endpoint, the A/B check for ss 4.C's untrained link) can't be programmed through Subaya. Waiting; not routed around (`hw-317.md`) |
| subaya-platform #1195 | open (platform friction, low priority): `suya hw` can't read PolarFire transceiver lane status (RX electrical-idle or signal detect, CDR lock) on a bench run. SmartDebug over the FlashPro JTAG would read it with no rebuild, but Subaya doesn't reach it and our bench rule keeps us inside Subaya. So ss 4.C's per-lane question (does the kit hear the host at all?) needs another diagnostic build: a DRI reader in `pcie-diag`, waiting on the PolarFire DRI User Guide for the protocol (runs 313–316) |
| subaya-platform #1186 | a new App has to exist on `main` before its first CI build: `ci/run pcie-diag` refused ("Subaya's Apps come from the default branch"), and `suya app add` opened a bot PR to `main` (SlotShield #65) rather than registering it. `top` has to be on `main` too, although the branch's `[[apps]]` block had it: after #65, `ci/run pcie-diag` at 7cb08d4 was refused with "Subaya refused the run (422): This FPGA build names no top-level entity. Pass --top <entity> … or set it once: suya app set <app> --top <entity>". So a second bot PR (`suya app set pcie-diag --top SsPcieDiagTop --commit-generic BUILD_COMMIT`, SlotShield #66) was needed. Subaya confirmed it as bug subaya-platform #1187: `[[apps]].top` syncs from `main` only, while `commit_generic` and the other `[apps.build]` keys come from the built commit (#1143). Until it is fixed, `suya app set --top` and its bot PR are the path. ss 4.C's `pcie-diag` waited on both PR cycles |
| subaya-platform #1177 | fixed (suya 0.45.0, Subaya platform main-af9f6ad): `suya hw run --script-source repo` runs a bench script in the whole repo at the build's commit. Before it, the script's tree was only the App's path (`fpga/pcie`), so `sw/bench` wasn't there (runs 305, 306). Run 309 is the first bench script from the repo |
| subaya-platform #1176 | fixed (suya 0.45.0): `suya hw run --pre-script` runs a script before programming, so ss 4.C's R7 (remove the device, reprogram, rescan) is one run. Before it, a reprogram took two runs (`sw/bench/README.md`; ss 4.B) |
| subaya-platform #1105 | the generated Libero flow imported every `constraints/*.pdc` as I/O, which refuses `set_location` (PDCPF-302, build 817). Fixed: `*.fp.pdc` is imported with `-fp_pdc` (accepted on builds 828/837) |
| subaya-platform #1119 | a transient Synplify licence-checkout failure on `cox-fpga-1` (build 830, also ss 2's 829); cleared by David |
| subaya-platform #1127 | a Libero CI check stays `queued` after its build finishes, so `suya ci run` never returns (builds 837, 840, 843). `ci/run` recovers the result with `--follow`; PR #32 makes it find the build itself |
| subaya-platform #1133 | fixed (cited builds from 858 on record their commit). Before it, every build submitted through `suya ci run --ref` has a null commit (all we cite up to 853), and only `ci/run`'s `result.json` names it: see "Libero lanes" |
| subaya-platform #1044 | closed: FlashPro bench support. Subaya programs `splash-a` (PROGRAM + VERIFY, IDCODE checked) and captures its UART (runs 189, 190) |
| subaya-platform #1082 | `--uart-send` only on boards the owner allows; `splash-a` is listen-only. So 2.C has no nonce echo and no LED2-LED8 check; they become a follow-up run once it ships (David, Q2375) |
| subaya-platform #1114 | the UART capture has no port-open time or per-line timestamps, so the second banner can't be placed at VERIFY's end (H1 stays inference). It also holds the board's output from the run's start, before PROGRAM, so a `--uart-fail` can match the previous image (run 294). Commented with the evidence |
| subaya-platform #1141 | closed (suya v0.43.0): `suya app set --commit-generic` now writes `[apps.build].commit_generic`. Before it, we hand-edited `.subaya/project.toml` (PR #39) |
| subaya-platform #1143 | closed by Subaya build stage 13 (suya v0.43.0, 2026-12-23): CI and `--ref` builds now read `[apps.build]` from the built commit's own `project.toml`, so `ci/run bringup` stamps `BUILD_COMMIT`. Before it, CI builds got no `[apps.build]` settings from any ref (build 860: DEADBEEF), and the workaround was `suya build … --source . --commit-generic BUILD_COMMIT --runner cox-fpga-1` (build 863, which stays the Task 6 image) |
| subaya-platform #1150 | `suya hw run` refuses a run without `--build` ("missing --build") even when it programs nothing, so env 2.C's listen-only runs 296-298 name `--build 863`, the image the board already carried, which the run never fetches or checks |
| subaya-platform #1083 | the Libero vault on `cox-fpga-1` was empty (core-probe builds 776-778); fixed as box state, vault at `/usr/local/microchip/common/vault` |
| subaya-platform #1091 | Apps don't sync from `.subaya/project.toml`: `core-probe` and `bringup` were registered with `suya app add` (+ `app set --top`), and each call rewrote `main`'s copy (comments, `[apps.build]` dropped; a `Default` app added). Closed 2026-12-23 by Subaya platform 2.B (suya v0.40.0) |
| subaya-platform #1097 | the generated Libero flow can't take a build-time value (commit or build id) into the design, so `BUILD_ID` stays at the `DEADBEEF` sentinel until Subaya "build 10" |
| subaya-platform #908 | `--wait` gives up at 15 min; Libero builds exit 3 and are finished with `ci/run --follow <id>` |
| subaya-platform #922 | negative jobs live in `ci/jobs.negative.toml` |
| subaya-platform #1043 | fixed (suya v0.36.0): Subaya's catalogue takes `uvm_dpi` and passes `--uvm-dpi`, so `uvm-smoke` is a PR check (env 1.B) |
| subaya-platform #1028 | ci/run checks the reported RyuSim version against the pin |
| subaya-platform #1028 (lock walk-up) | `suya sim run` reads `.suya/toolchain.lock` by walking up from the cwd, so a run submitted from outside the checkout takes the project mirror's pin (Subaya's repro: sim 12803 from inside was pinned, sim 12804 from outside got the default). `ci/run` submits every sim and Libero run from the checkout root, as the host and lint lanes already did |
| subaya-platform #1021 | every sim writes an FST trace |
| subaya-platform #1080 | `runner-home1` has 7 sim slots. With about 30 runs pending, a run can wait past `ci/run`'s 15 min job timeout and be cancelled unplaced (sims 11653, 11705). Subaya's agreed workaround until the extra slots are live: `CI_WAIT=60m` raises only `ci/run`'s client wait (a waiting run isn't charged sim time, and Subaya's own capacity wait is 3 h). Job timeouts in `ci/jobs.toml` are unchanged. Runs go serially, one job at a time |
| subaya-platform #1080 (claim wait) | `ci/run`'s claim check gave a sim job 300 s to be placed, and the limit was hard-coded per job, so a run waiting in a full `runner-home1` queue was cancelled at 5 min (sim 12748). Subaya's agreed workaround until its sim 13 fair queue lands: `CI_CLAIM_WAIT=<dur>` raises the sim claim limit (default 300 s, unchanged); use it with `CI_WAIT`, which still caps the whole wait. Host and lint jobs keep using their job timeout as the claim limit |
| subaya-platform #1084 | an unplaced run reads `running` with no `started_at` (filed from sim 11586) |
| subaya-platform #1157 | a `suya sim run` submit timed out awaiting headers (`golden-kat-sha3-512` in the 2.4.1 re-pin's nightly set, 2026-12-24); no run was created, and one re-run passed (sim 22905). `ci/run` reports it as a refusal. Hit again by ss 4.A (`dma-errors` at 4c5cec0 → 31418a6); our instance is added to the issue |
| subaya-platform #1045 | an unplaceable run reads `running` and re-stamps `started_at`; `ci/run`'s claim check can't fire, so the job waits for its own timeout |
| RyuSimAlt #888 | fixed in RyuSim 2.4.1: a failed assertion with no action block exited 0 (IEEE 1800-2017 16.14.1); now it exits 1 and the run fails on Subaya's own status (`neg-sim-bad-assert` sim 22976). Before 2.4.1 only `ci/run`'s log backstop caught it (sim 7775) |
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
| RyuSimAlt #898 | a compound assignment (`v[f()] ^= …`, `+=`) evaluates its left-hand index twice (IEEE 1800-2017 11.4.1: once); filed from ss 2.A (repro sim 12806). `golden-kat-trace`'s random ciphertext bit flip lands half the time on no change, so its tampered-K check was red (sim 12802). David approved a one-line bench workaround (a local index, commit 8bb5d95; green as sim 13504 and 13545). **Fixed in 2.4.2-9b1369c** and reverted in ss 2W: `golden-kat-trace` is green in its original form as sim 25395, with `TRACE` lines identical to 13545 (2.4.0-8545bd4) and 24219 (2.4.1-44e4a2d) ("ss 2W results") |
| RyuSimAlt #909 | a virtual interface assigned an interface instance (`v = i`, or `uvm_config_db::set(..., kif)`) fails codegen when the module is not the top: "HierRef outside module scope has no per-instance binding" (IEEE 1800-2017 25.9, 23.3). Reproducer: sim 23375 passes as top, sim 23387 fails under a wrapper. Blocks `neg-keccak-uvm-leak` (sim 23370, a wrapper top with `LEAK=1`). Waiting on the fix, with no bench reshape (coxswain, 2026-12-24). **Fixed in 2.4.3-88c1df4**: the leak job compiles and is red as designed (sim 29435) |
| RyuSimAlt #1014 | open, silent: `repeat (expr)` evaluates its count before every iteration (IEEE 1800-2017 12.7.2), so our three random waits come out short: `dma-plain-reset`, `pcie-irq` and `dma-regs`. No false pass, weaker stress. Waiting on the fix; rerun and measure those three jobs before ss VR closes ("ss 2W.B results") |
| RyuSimAlt #910 | `pkg::cls::static_fn(ifc_inst)` is emitted as a member call on the interface (`no member named 'hold_pkg_set' in Ifc`, sim 23374; IEEE 1800-2017 8.10, 8.23). Found while reducing #909; doesn't affect our benches, which use `uvm_config_db#(...)::set`. **Fixed in 2.4.3-88c1df4** |
| RyuSimAlt #913 | an interface function that calls a module function by hierarchical name is refused when a package class reaches it through a virtual interface (IEEE 1800-2017 25.9, 23.6). Sim 23450 is refused; the same call made directly passes in sim 23434. Found by ss 4.A's gate probe; not blocking, because the DMA UVM bench uses a class declared inside the bench module instead (plan 1672, revision 2) |
| RyuSimAlt #901 | under RyuSim 2.4.0, a testbench `@(posedge clk)` continuation read a register after that edge's nonblocking update (IEEE 1800-2017 4.4.2, 10.4.2), and an unrelated `$display` hid it; every ss 4 BAR0 read came back one word high (sims 19256-19262; reproducer 19269 vs 19264). David chose to wait for the fix, not change the bench. Fixed for us by the 2.4.1-44e4a2d image (`-nba-elision` off, PR #44): ss 4.A.0's runs are green on it. 2.4.2-9b1369c fixes it in RyuSim itself (NBA elision off by default, nothing forced), and every `dma-plain-*` job is green on it ("ss 2W results") |
| RyuSimAlt #916 | a traced run's memory grows with its length (the FST trace). Answered with Subaya's `trace = false` job key, which `ci/run` passes as `--no-trace`: `dma-plain-rollover` peaked at 77 MB untraced (sim 25460) against 12.6 GB traced on 2.4.1 (sim 24248). That is traced against untraced, not 2.4.1 against 2.4.2 ("ss 2W results"). The engine's UVM jobs hit it too: NIST shard sim 29459 was evicted at about 9.6 GiB traced, and the same shard untraced (sim 29488) peaked at 0.5 GiB |
| subaya-platform #1111 | the Libero reports bundle has no per-instance utilisation report, so ss 2.B's Libero table gives whole-top figures (filed from build 823) |
| subaya-platform #1112 | Synplify's `run_options.txt` says `-package FCG1152` while the device, P&R and bitstream are FCG484; Subaya's recipe passes FCG484 to `new_project`, so it looks like Libero's own choice (filed from build 823) |
| subaya-platform #1120 | stored build logs carry licence details when a checkout fails (build 829); Subaya is redacting them. Such logs are never bundled or quoted |
| RyuSimAlt #849 | unpacked DPI array/struct arguments are refused (v3); the golden model uses packed bit vectors (Annex H.7.6), the design choice (design 1595, Q2286) |
| subaya-platform #1046 | fixed: a per-project RyuSim object cache (ryusim ≥ 2.4.0-38c0a41). `uvm-smoke` compiles cold in about 11 min (sim 22939, 0/71 hits) and warm in seconds (sim 22962, 71/0) |
| RyuSimAlt #549 | every UVM case recompiles `uvm_pkg`; on Subaya the object cache now hides it (#1046) |
| RyuSimAlt #785 | clang warnings from uvm-core's DPI sources are shown in every UVM log (`-Wvla-cxx-extension`, `-Wunused-parameter`): 10 on a cold compile (sim 22939), 3 on a warm one (sim 22962) |
| subaya-platform #1158 | `suya ci run --ref <sha>` may resolve a fork PR's commit through GitHub's shared object store and run the fork's `ci/jobs.toml` with our privileges. Never run a Subaya command on a fork's commit. A pre-flip gate for env 4 (design 1711) |
| subaya-platform #1159, #1165 (ci 15), #1168 | public GitHub check output shows log tails and licence hints. ci 15 redacts both Libero licence-server line forms and removes log text from checks on public repos; #1168 redacts full build logs and report bundles in the next runner release. Pre-flip gates for env 4; `docs/public/audit.md` row 9 |
| subaya-platform #1167 | a host run that fails returns no artifacts ("the run did not succeed", host run 23449). So `public-audit` exits 0 on a judged fail and is judged by its `REPO_CHECK` line, which keeps the report when it matters most |
| subaya-platform #1169 | the host lane uploads no `.git`, so `public-audit` mirrors the repo itself with a read-only org-secret token (`SS_AUDIT_GH`) |
| subaya-platform #1170 | `suya sim list` stops at 200 rows with no paging, so the audit's check-run stand-in covers every Libero build but only the 200 most recent sim and host runs (`docs/public/audit.md` row 12) |
| subaya-platform #1171 | suya's fetch errors print presigned storage URLs with their query strings; `public-audit` strips them from `fetch-errors.txt` |
| subaya-platform #1173 | the generated Libero flow is printed in the build log but kept as no artefact; `ci/flow` takes it from the log. Asks for `suya app flow` and an export with each build |
| subaya-platform #1174 | Subaya's docs don't say what CI does with pull requests from forks; SlotShield cites Subaya's tests and code instead (`docs/public/audit.md`, "Gates before the flip") |
| subaya-platform #1205 | `suya tools set` skipped the project mirror sync ("no project context"), and a re-run with `SUBAYA_PROJECT=360` said "already pinned" without syncing, so `suya tools list` still shows RyuSim 2.4.1-44e4a2d. Our runs and checks read the committed lock (ss 2W) |
