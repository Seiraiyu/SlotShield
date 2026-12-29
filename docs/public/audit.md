# Pre-publication audit (env 4)

This is the record behind design 1711, "Pre-publication audit". Before the repo goes public, the
`public-audit` job (`ci/host/public-audit.sh`, set `manual`) scans every surface the flip exposes:

- the tree;
- a mirror of every GitHub ref, `refs/pull/*` included;
- all issue, PR, review and comment text, and the commit messages;
- the Subaya logs and report bundles that the repo or that text cites, plus every Libero build of
  every App and the 200 most recent finished sim and host runs;
- a path pass over every blob in history.

Every finding is closed here. Values are never written down, whether a secret, a host, an address
or a port. Findings are named by rule, path, line and commit, and the job's own reports are
redacted. How to rerun it: `CI_WAIT=60m ci/run public-audit`. The report is in
`ci/out/public-audit/artifacts/audit-report.json`.

## Runs

| Run | Commit | Date | Result | Log sha256 | Report sha256 | What it was |
|-----|--------|------|--------|------------|---------------|-------------|
| host run 23466 | a18ef5c (discarded) | 2026-12-24 | fail, `flexlm-hostid` on `docs/redproof.txt:1` | `edb829fe6a0dd0bde19dabe6da85a864beb9aa42a219ed75aad98b00dc983749` | `59f4814caaecba5fc86d06716c25c1a719be1c2f122aee32c7032ce3b58d7be8` | red proof. A never-pushed commit added a fabricated licence host id. The value is absent from the log and from every artifact, every gitleaks report reads `"Secret": "REDACTED"`, and the leak guard ran and passed |
| host run 23471 | 7575fa7 | 2026-12-24 | fail, 33 blocking, 140 report-only | `0c9cae1498b5d7d79ea460321944b75236abb30d1819e93857e347d1e318ac68` | `5649769b2d2d31d2eddfecf1f63f5437024e7f16d08f3e99263a77795a31f8ee` | first full run. Mirror: 110 refs, 646 commits; 86 GitHub texts; 896 Subaya ids |
| host run 23475 | 0da2a81 (squashed into d5edf5f before any push: a comment named a value; never on GitHub) | 2026-12-24 | fail, 80 blocking (row 9 only), 140 report-only | `0a6bc97d900cfd27078f533149e53fefc8a0211c49a56fde45a00101a7fd9301` | `4814334f3169bae701849f2cd54ba32aceb1db3788e4e56f5adf2ea836da7dbf` | after triage of rows 1–8, with the new `flexlm-license-path` rule |
| host run 23514 | c9cdbd5 | 2026-12-24 | **pass, 0 blocking**, 144 report-only (rows 10–11; the 4 new are the section numbers quoted in this file) | `832c85c680f008cba3fe5e2609d11250426288412a712296b99ac61cd2e8dfcb` | `a7639d241ab240e83683650c053ec96f5db85b7f8e73365f810667a2ed217743` | clean run after triage (Task 11) |
| host run 23546 | d6aeeb9 | 2026-12-24 | **pass, 0 blocking**, 144 report-only | `d77f722dd34f6c0f598ec9e80e2358e824f2be8523e1fa8b6d8bdc17888a5092` | `d3b1b76d1f21bb9330f4d85df4845368895e42ef407eb0258cd7cae0c03ac319` | at the env 4.A PR head after merging `main` (mirror: 116 refs, 654 commits; 951 Subaya ids) |

Host run 23510 at 6d88db7 (pre-squash, never pushed) found 2 more unfetched ids: build 813 (row 8) and sim 23356, a transient TLS timeout. The job now retries a failed fetch once, and strips URL query strings from fetch errors, because suya's error text includes presigned storage URLs.

The artifacts of host runs 23466 and 23471 predate that fix: their `fetch-errors.txt` holds a
truncated presigned storage URL (subaya-platform #1171). They stay on Subaya, visible to org
members only. ss 10 must not bundle them onto the public v1 Release; cite those runs by id only.

Earlier attempts that led to fixes in the script: host run 23433 (check runs answered 403; see row
12) and host run 23449 (`[extend]` path resolution; no artifacts from a failed run, subaya-platform
#1167).

## Findings

| # | Surface | Class | Rule / kind | Where | Decision | Evidence |
|---|---------|-------|-------------|-------|----------|----------|
| 1 | history-paths | document | — | `docs/contest/SlotShield_Proposal.pdf` | accepted: ours, Apache-2.0 (`REUSE.toml`) | `ci/host/audit-accept.txt` |
| 2 | history-paths | document | — | `docs/contest/SlotShield_Block_Diagram.pdf` | accepted: ours | `audit-accept.txt` |
| 3 | history-paths | document | — | `docs/contest/PolarFire_Contest_2026_Official_Rules.pdf` | Microchip's. Removed from the tree and moved to the `polarfire-splash-docs` file set (v3). History is kept, with no rewrite (David, Q2452) | `audit-accept.txt`; commit 414b8cf |
| 4 | tree, history | secret | `generic-api-key` | `verif/kat/tools/acvp2hex.py` at HEAD (line 48) and in 94cc9b5, ed8a097, 3e8652e | false positive. These are the public sha256 pins of NIST's ACVP files, already allowlisted in `gitleaks.toml`. gitleaks' `[extend]` doesn't carry the base allowlists across, so they're repeated in `gitleaks-audit.toml` | `gitleaks-audit.toml` |
| 5 | text, logs | secret | `licence-server-var` | commit messages of 3016825 and 75cc64f; review comment 7959557170; host run 11748's log (env 3's red probe) | false positive. Each is a documentation placeholder (`port@host`, `port@...`) or an RFC 2606 `example.net` address. An allowlist anchored to whole placeholder hosts | `gitleaks-audit.toml` |
| 6 | subaya-ids | unfetched-id | build, sim | build 861874; builds 900, 908, 911, 912; sims 421, 233, 273, 475, 594 | not ids. A commit prefix printed by the bring-up image, stub ids in `ci/lib/libero_test.sh`, and counts or durations that follow a real sim id: "421 s", "233 checks", "273 checks", "475 s" and "594-1039 s". The last four were found by the env 4.C pre-flip audit, host run 24044 at 4a668d2. They come from ss 4.B text written after 4.A | `audit-accept.txt` |
| 7 | subaya-ids | unfetched-id | sim | 7574, 11586, 11653, 11705, 11717, 11727, 12748 | runs cancelled before they were placed. Subaya has no log for them (`suya sim report`: canceled, no start) | `audit-accept.txt` |
| 8 | subaya-ids | unfetched-id | sim, build | sims 7810, 7818; build 813 | another project's runs and build (project 355, fpga-llm's Quartus build 813), named in GitHub text. Not ours to audit | `audit-accept.txt` |
| 9 | logs | secret | `flexlm-license-path` | licence-server host:port lines (RFC 1918), in 26 Libero build logs and their report bundles (80 lines) | **accepted, Subaya-side.** Libero prints the licence server in two forms (pattern only: `License path:\s*\d+@<host>` and `License: <feature> from server <host>`). They're in Subaya's stored logs, which are visible to org members only; none is in the repo. Builds 829 and 830 are the pre-fix builds (subaya-platform #1120) that exposed the leak, before forward redaction (#1128, deploy #1134) shipped later on 2026-12-23. Not scrubbed, per David. ci 15 (#1180) redacts both forms and removes all log text from GitHub checks on public repos, which keeps this text off public checks. #1168 would redact full build logs and report bundles; it isn't scheduled and doesn't gate the flip. New hits aren't covered by these entries and will block | `audit.gitleaksignore` (fingerprints, row 9) |
| 10 | tree, history, text, logs | report-only | `audit-ipv4` | 140 hits | accepted. Section numbers (DG0756 §1.3.2.1, IEEE 1800-2017 §9.2.2.4, §9.4.2.1, §23.2.2.3), an XML version string in a Libero report, and the licence-server address of row 9. No other address appears | this row |
| 11 | tree, text, logs | report-only | `audit-email` | `ci/host/public_audit_test.py`; review comment 7959557170; host run 11748's log | accepted. RFC 2606 example addresses in tests and env 3's red probe | this row |
| 12 | — | coverage | check runs | every commit | the read-only GitHub token can't read check runs (HTTP 403, host run 23433): fine-grained tokens offer no Checks permission. Check output is built by `subaya-connector` from the Subaya job logs, so the audit fetches those instead: every Libero build of every App, the 200 most recent finished sim and host runs (`suya sim list` can't page further), and every cited run. Done in env 4.C: `public-checks` read the public check output with no token after the flip, and was green on 483 check runs (host run 24708; "After the flip") | `coverage.txt` in the artifact |
| 13 | history | secret | `generic-api-key` | `sw/bench/mlkem_kat.c` line 179, added in 63b10c5 (ss 5.C) | false positive. The line lists NIST's vector files (`mlkem768_keygen.hex`, …), and the rule read a file name containing "key" and the string after it as a key and its value. 6c6a351 builds the names from the op instead, so the tree is clean, but the commit stays in public history. Found by `secret-scan` host run 26564. The fingerprint hasn't been through a `public-audit` run yet: its org secrets are revoked, so ss 10's run is the first to use it | `audit.gitleaksignore` |

## Accepted, and why

`ci/host/audit-accept.txt` (paths and ids) and `ci/host/audit.gitleaksignore` (gitleaks
fingerprints) hold every accepted finding, each tagged with this file's row number. A new finding
isn't covered by either, so it blocks the audit until it's triaged here.

## Gates before the flip

The flip (env 4.C) waits on all of these except #1168 (see its row). `docs/public/flip.md` step 3
re-checks each one. Each is tracked through the coxswain. ci 15.A ships in subaya-platform #1180,
which supersedes #1179 and #1165. #1165's owner steps are done: migration 227 on prod, the
visibility backfill, and the Repository event ticked. The Subaya coxswain confirmed this through
ours on 2026-12-25. #1180 merged on 2026-12-26 as `3a8cde1`, and is deployed: platform-api and
hw-api are on `main-af9f6ad`, 2/2 ready, which contains #1165's code (`d130b9e`). The Subaya
coxswain confirmed this through ours on 2026-12-26.

| Gate | What it gives us | State (2026-12-26) |
|------|------------------|--------------------|
| subaya-platform #1160, in #1180 (ci 15.A) | Subaya's own tests show that a PR from a fork runs nothing: `services/platform-api/test/ci-webhook.test.ts` in `Seiraiyu/subaya-platform`, 'fork PRs and other PR actions run nothing' (head repo 999 ≠ base 555, `suiteRequestFor` returns null), with the `opened`, `synchronize`, `reopened` and deleted-fork cases. The positive control is the test beside it, 'a same-repo PR open/synchronize/reopen runs the pr set on the head' | **met.** Issue closed. The code merged in #1165 (`d130b9e`), was deployed by #1180 (`3a8cde1`), and is live. The test is at `services/platform-api/test/ci-webhook.test.ts:33` at `d130b9e`. It passes in two `pr-migrations` / `migrate-and-test` runs: [51724979906](https://github.com/Seiraiyu/subaya-platform/actions/runs/51724979906) at `d130b9e`: `ok 272 - fork PRs and other PR actions run nothing`, with its control `ok 271 - a same-repo PR open/synchronize/reopen runs the pr set on the head`; and [51729237823](https://github.com/Seiraiyu/subaya-platform/actions/runs/51729237823) at `af9f6ad`, the deployed commit: `ok 273` and its control `ok 272`. Both runs are red overall, with six failures each (`# fail 6`). All six are known, test-only failures in `repo-run-target.integration.test.ts`. The fake GitHub there serves `project.toml` for `.suya/toolchain.lock`, so the request gets a 422; that is subaya-platform #1118. The job also carries a second known isolation issue, #1135. No fully green run includes this test at or after `d130b9e`: the green `main` runs (51728930341, 52015771622) skipped `migrate-and-test`. The Subaya coxswain confirmed all of this through ours on 2026-12-26. #1180's own checks are deploy and lint checks |
| subaya-platform #1158, in #1180 | `suya ci run --ref` refuses a commit that isn't on the connected repo (`422 ref_not_on_repo`). Until it ships, the rule in CONTRIBUTING ("Never run a fork's commit") and the runbook covers it | **met.** Issue closed; merged in #1165 (`d130b9e`), deployed by #1180 (`3a8cde1`, `main-af9f6ad`) |
| subaya-platform #1159, in #1180 | a public repo's check shows pass/fail, the lane, the run id and links: no log tail, no runner name. The licence patterns, including `License: … from server`, are redacted | **met.** Issue closed; merged in #1165 (`d130b9e`), deployed by #1180 (`3a8cde1`, `main-af9f6ad`), live since 2026-12-26. env 4.C's `public-checks` verifies it on the public repo |
| subaya-platform #1168 | full build logs and report bundles redacted in a runner release (row 9) | open and not scheduled (2026-12-26). **Doesn't gate the flip**: full logs are members-only and never reach GitHub (row 9), and ss 10 never bundles an unredacted Libero log (below) |
| A clean `public-audit` run on `main` | nothing new since 4.A | run in 4.C, just before the go message |

The Subaya coxswain also confirmed, through ours on 2026-12-26, that ci 15 is live and safe for a
public repo. Their acceptance test on a scratch repo showed:

1. a fork PR never dispatches a run;
2. a public repo, or one whose visibility isn't known, gets the verdict and links only, and checks
   posted before the flip are re-pushed in that form;
3. a visibility change is picked up in about 45 s;
4. Libero's `License: … from server` line is redacted in check text.

Two Subaya issues are still open, and neither blocks the flip:
- #1163: run artifacts aren't secret-masked. Our own artifacts are covered by `public-audit`'s leak
  guard, the `finish` check that `/out` holds neither token.
- #1168: see its row above.

A public repo's run artifacts stay visible to org members only.

subaya-platform #1174 (filed by env 4.B) asks Subaya to document these fork-PR rules, so they can be
cited from its docs rather than its code.

ss 10 must not bundle a Libero build log or report bundle onto the public v1 Release until it is
redacted (row 9).

## env 4.B: public-ready

| What | Run or id | Commit | Result | Log sha256 |
|------|-----------|--------|--------|------------|
| `tags` ruleset created by `ci/protect` | ruleset 30465183 | 7fbdbcb | `ci/protect --check` exit 1 before (`no ruleset named 'tags'`), exit 0 after (`main (30237390) matches`, `tags (30465183) matches`) | — |
| `tags` ruleset refuses, on the probe tag `evidence/env-4b-ruleset-probe` (4fd0404) | `git push` | — | delete refused: `GH013 … Cannot delete this tag`; move refused: `GH013 … Cannot force-push to this tag`, `Cannot update this protected ref`. The tag still points at 4fd0404 and stays, by design | — |
| `public-check-test` red | host run 23667 | a5b9563 | fail: `FileNotFoundError` for `ci/public-check`, which didn't exist yet | `a4adf269caa06a7dd900fd13d04f2278976b28362f2b5e4deec18bdc844860c1` |
| `public-check-test` green | host run 23669 | 9c68e2d | pass, 14 tests. Host run 23668 at 54b35cf passed the tests but printed `tests=14` after `result=pass`, which `ci/run` rightly judged a fail | `f9923d74ab0b25837e852ab17aec41c525cd11117fda7c963c0f8a8d8eb83356` |
| `ci/public-check` before the flip | run by hand | 9c68e2d | before the settings: exit 1, 4 drifted (`has_wiki`, `has_projects`, `pull_request_creation_policy`, `actions.enabled`). After `gh api` applied them: exit 0, 12 checks. With Wiki turned on again: exit 1, `DRIFT repo.has_wiki: want False, have True`; off again: exit 0. GitHub accepted `pull_request_creation_policy=collaborators_only` on the private repo | — |
| README "Simulate", followed by a fresh agent from a clone | sim 23675; `--set pr` (plain-smoke sim 23676) | 0f048d8 | all three commands worked as written; `--set pr` 11/11 passed. Its six gaps (login, project access, results overwritten, what a PR cites, `--list` columns, run times) were fixed in the README | `726447d92ff342a9b3c9c0b16f5ba5274634a99da5bf8c7f7183b27d4a3ebbc6` (sim 23675) |
| The five committed flows (`fpga/*/flow/build.tcl`), first written from builds 578, 863, 853, 827 and 838 | reuse-lint host run 23885, secret-scan 23886, lint-sv 23887 | c6e6d07 | all pass. Scanned: no licence server, port, host id, licence variable or runner path (David's condition on Q3). These runs cover that first version only; the rows below supersede them | — |
| `fpga/pcie/flow/build.tcl` refreshed after merging `main` (ss 4.B retired `SsPcieAxiResp`, added `rtl/dma`) | from `pcie-regen` build 891 (commit 333715c: same `fpga/pcie` and `rtl/dma` files as this head) | 239c3e3 | scanned clean, as above | — |
| The five flows rewritten with the four-edit header (PR #56 review), from builds 578, 863, **891** (pcie), 827 and 838 | `ci/flow check <job> --build <id>` for all five: each `matches the flow Subaya generated`; reuse-lint host run 23938, secret-scan host run 23951 | fd27df5 | all pass; scanned clean, as above | `1069748e4d67b1dac7f2096006b29eb95b12c3e556e45344916737831044e69a` (reuse-lint), `792e8189a47fee2e6d378cb0cbba8618d71c06b1fe5ddb3ceb3fe2d544ea0455` (secret-scan) |
| Drift check on a real build, with the four-edit header | `libero-smoke` build 894 | fd27df5 | pass: timing met (worst slack 8.971 ns), `fpga/smoke/flow/build.tcl matches`; `.job` sha256 `088f53b3da27af0929becab13ebb339a5d5ee01295c2fe67858fc158567d5b2f` | `8f5d8fbca1f6d3f71d887ea5333f328fc4ff060400d4d5b9a03cdaff75d26032` (build log) |
| Drift check on a real build: `libero-smoke` | build 892 | 8f5014b | pass: timing met (worst slack 8.971 ns) and `fpga/smoke/flow/build.tcl matches` | `1eafdcff1616de5b669b906c0ba1a14ac1653b7bd3ec2524afff5b152eaeab2f` |
| `bringup-flow`: the committed flow, no generator | build 893 | 8f5014b | pass: timing met; `SsBringupTop.job` sha256 `833f31e6f1945e85c0779667dba4772296e266ac87ae91d3c30a433ca5cd471d` | `d37f63dc4685d58917f52d686454dfc86b89f9d6d46eaf8a41229a3c3dc13431` |
| README test, green: build 893 programmed remotely | bench run 307 ([record](../hw/runs/hw-307.md)) | 8f5014b | PASS: PROGRAM and VERIFY, then `SLOTSHIELD BRINGUP v1` and `build 8F5014BB`. Nobody at the bench | UART capture `b6bc672fd3fb0840e4038602bd86efa1cfa971c1261b5423da17bcd955bba6ea` |
| README test, red: a wrong commit id | bench run 308 ([record](../hw/runs/hw-308.md)) | 8f5014b | FAIL as intended: no `build DEADBEEF` within 20 s | UART capture `eddfebe019a8a064bb540c1bf9aab72439a53b883be42e74a9dd0ac067581451` |
| Disclosure and REUSE after the THIRD_PARTY row | disclosure-check host run 23889, reuse-lint 23890 | 8f5014b | pass | — |

## After the flip

env 4.C, 2026-12-26. The runbook is `docs/public/flip.md`. Host runs are Subaya's, on `Seiraiyu/SlotShield`'s project 360.

| Step | What | Evidence |
|------|------|----------|
| Trial `public-audit` on `main` | host run 24044, `main` 4a668d2: fail. 4 blocking ids: sims 233, 273, 475 and 594, which are counts and durations after real sim ids | log sha256 `fa460df58b15d17229a2597372fe10b836b439d1c1e4c728575341e778641994`. Accepted under row 6 by PR #59 |
| Trial `public-audit` with the row 6 entries | host run 24045 at 7cf098a (merged into `main` by PR #59): pass, 0 blocking | log sha256 `63c1db23b6264112f3edd8010b558cbbd7a1e189df018dfd923a617477e27f14` |
| **Final `public-audit` on `main`** | host run 24279, `main` dfdb01b: **pass**. 183 findings, 0 blocking. Every gitleaks finding in the artifact is redacted (162, 0 unredacted), and the leak guard passed. `main` then moved by one commit, PR #60, a one-line CLAUDE.md change with no ids; the coxswain ruled no re-run was needed | log sha256 `b3221c1f748eb11ef08fc19a75258a164a13251cd9247e2019f29f797401f7ec` |
| `ci/protect --check`, `ci/public-check` before the flip | 2026-12-26 22:18 UTC: both exit 0. `main` (30237390) and `tags` (30465183) match; 12 checks, 0 drifted | output in the 4.C pull request |
| Gates | all met ("Gates before the flip" above): #1158, #1159 and #1160 deployed by #1180 (`main-af9f6ad`) | — |
| Audit tokens revoked | David, relayed by the coxswain on 2026-12-26. `suya org secret rm SS_AUDIT_GH` and `SS_AUDIT_SUYA`: both `removed`, and `suya org secret list` shows no `SS_AUDIT_*` | — |
| **The flip** | David. First observed public at **2026-12-26T23:25:03Z** (`gh api repos/Seiraiyu/SlotShield`: `"visibility":"public"`); David gave no time of his own | — |
| Secret scanning, push protection, private vulnerability reporting | on David's go, 2026-12-26: `secret_scanning` and `secret_scanning_push_protection` `enabled`; `private-vulnerability-reporting` `{"enabled":true}` | — |
| `ci/public-check --public` | 2026-12-26T23:25:39Z: exit 0, 16 checks, 0 drifted. This includes the anonymous `git ls-remote` and README fetch, and 0 fork PRs | output in the 4.C pull request |
| `public-checks` red while private | host run 24043 at b64d539: fail, `anonymous read refused: … HTTP 404` | log sha256 `9f62aca92b4c0b4c399a5c901b10e59bf318d8b3fc04a50a6727a534706ff4cb`; tag `evidence/env-4c-public-checks-red` |
| `public-checks` once public | host run 24646 at 2900bdf, started 23:27:04Z: **fail**. 458 `subaya-connector` check runs read with no token, 0 blocking gitleaks findings, 1 showing log text: check run 159679608969 (`uvm-smoke`, failure, on closed PR #45's head `dcd046e`, 2026-12-24). It had not yet been re-pushed in the public form: this run caught Subaya's re-push partway through (see the note below the table). Its content is a deliberate smoke failure with no credentials or licence lines. Filed as subaya-platform #1183. Read anonymously at 23:37Z, the check had been re-pushed: empty `output.text`, and a summary of `**Lane:** sim`, the run id, links and a members note | log sha256 `f778adb8d04f2bd2d86626f4fa2071d245f7673041da4c5c2f594c102e2fae61` |
| `public-checks` re-run | host run 24696 at 0eee89b, 00:01Z on 2026-12-27: **fail** partway, `HTTP 403` on a check-runs read. That is GitHub's anonymous rate limit (60 an hour) on the shared host-lane address, which run 24646 had mostly used. It isn't a finding against the repo. The job's detail line wrongly suggests the repo isn't public for a 403 (see Findings) | log sha256 `96978222bdaa91f03281848672e86ab16eb64cb74582c5f78188c24adf6657f3` |
| **`public-checks` once public, after the re-push** | host run 24708 at 0eee89b, 00:35Z on 2026-12-27: **pass**. 40 commits, 483 `subaya-connector` check runs read with no token, **0 showing log text, 0 blocking gitleaks findings**. No summary carries a runner name (checked separately over the same commits) | log sha256 `48a86b8fa213170d37d4291639ada02b856a1b3ef2a4edabce4ce12c20f64f32`; tag `evidence/env-4c-public-checks-green` |

**The re-push after the flip** (subaya-platform #1183, answered by the Subaya coxswain through ours on 2026-12-26):
- Subaya saw the repo go public at 23:24:25Z and queued every check it had posted here: 4,361, closed PRs included. It re-pushes them in id order, at about 200–290 a minute.
- `public-checks` host run 24646 started at 23:27:04Z, so it read check 159679608969 before its turn came. That check was re-pushed by 23:37Z.
- Subaya ci 16 makes checks that carry text re-push first on any future flip.

**Accepted: `**Lane:** <lane>` stays on public checks.** David decided this on the Subaya side on 2026-12-26. It names only the job kind (`sim`, `host`, `lint`, `libero` or `libero-cmd`), which `ci/jobs.toml` already shows publicly. The runner name, as in `sim on runner-home1`, was in the pre-flip form only, and the re-push removes it.

**Findings from the flip** (Subaya is dogfooded here, so its friction goes on the record):
- Subaya's re-push of 4,361 posted checks took about 15 minutes. A check showing a log tail stayed public for about 13 minutes after the flip: check 159679608969, harmless in content. That is subaya-platform #1183; ci 16 re-pushes text-bearing checks first.
- GitHub's anonymous limit is 60 requests an hour per address, and Subaya's host lane shares one address. So two `public-checks` runs within an hour collide (run 24696). Run it at most once an hour.
- `public-checks` reports any 401, 403 or 404 as "the anonymous read was refused (is the repo public?)". A 403 after some reads have succeeded is the rate limit. The HTTP code is in the log line above the verdict; read that first.
- `suya org secret rm` failed once on a connection reset in its `whoami` call, and the retry was clean.
