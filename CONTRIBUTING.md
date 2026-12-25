# Contributing to SlotShield

SlotShield is an entry in the Microchip PolarFire FPGA Design Contest 2026. These
are the rules every change follows. `CLAUDE.md` holds the same rules as working
instructions for Claude. If the two disagree, raise it in an issue.

## Before the submission tag: issues only, please

Until the frozen submission tag (deadline 2027-03-27), only the authors listed
in [`AUTHORS`](AUTHORS) commit code. The contest rules require the entry to be
the registered participants' original work (§12), and the licence they grant
Microchip and DigiKey (§11) can only cover work they hold the copyright to.
Issues and bug reports are very welcome. Opening pull requests is limited to
collaborators until the tag; if an outside pull request gets in anyway, it is
closed with a pointer here. After the tag, outside contributions are welcome
under the repo's licences, and contributors are added to `AUTHORS`.

### Never run a fork's commit

Subaya runs every job in this repo, using the job list in `ci/jobs.toml` *of the
commit it runs*. A pull request from a fork gets no Subaya checks at all: Subaya
drops the event, and its own tests show it (`docs/public/audit.md`, "Gates
before the flip"). That safety ends the moment one of us runs or pushes the
fork's code ourselves, because from then on it runs with our runners and our
secrets. So:

- Never run `ci/run`, `suya ci run --ref`, or any other Subaya command on a commit
  that came from a fork (subaya-platform #1158).
- Never push a fork's branch into this repository without reviewing every
  file, `ci/` and `.subaya/` above all.
- Write access stays with the members in `AUTHORS` (`ci/public-check` checks it).

## Read first

- The layout: each top-level directory's `README.md`.
- [`docs/coding-standard.md`](docs/coding-standard.md): naming and file rules.
- [`ci/README.md`](ci/README.md): how jobs run on Subaya, the testbench result
  contract, and how a run is judged.

## The verification gate

An RTL change merges only when it is **KAT-green**: the NIST FIPS 203
Known-Answer Tests pass in a UVM testbench on RyuSim, checked against the golden
model. Every job in the `pr` set of `ci/jobs.toml` must be green as a
`subaya-connector` check on the PR. Under lean CI (CLAUDE.md, until stage
ss VR) the `pr` set is one smoke sim per block, so the PR also cites green
`ci/run` runs of the KAT and unit jobs it relies on, which live in `nightly`.

The evidence is Subaya run ids, not committed logs. A PR cites each run it
relies on with its commit, RyuSim version and log sha256, all from
`ci/out/<job>/result.json`.

## When RyuSim gets in the way

RyuSim + UVM is the only simulator. When it crashes, rejects a construct or
gives a wrong result, the work is **blocked**:

1. Reduce the failure to a minimal reproducer, and cite the IEEE 1800-2017
   section that says what the right behaviour is.
2. Search the open issues on `Seiraiyu/RyuSimAlt` and `Seiraiyu/subaya-platform`.
   File it if it's new. Link it from the PR.
3. Switch to other work.

Don't swap in another simulator, and don't reshape RTL or testbenches to dodge
the bug. That decision belongs to the project lead.

## When Subaya gets in the way

Every simulation, build and lint runs on Subaya through `suya`. When `suya` or a
Subaya job crashes, refuses, hangs or gives a wrong result, the work blocks the
same way. Search `Seiraiyu/subaya-platform`, file it with the exact command, run
id and output, link it, and switch work. Never route around it: no running the
tool locally, no hand-patching output, no skipping the job.

## Adding a job

See `ci/README.md`, "Adding a sim job". One job per test scenario, named as in
the coding standard. Jobs live in `ci/jobs.toml`; there is no CI YAML.
After changing the `pr` set, run `ci/protect` (it needs repo admin) so the
`main` ruleset requires exactly that set, and `ci/protect --check` to confirm.

## Constant-time by construction

In engine RTL, no branch, FSM transition or memory address depends on secret
data. Reviewers check it on every RTL PR.

## Licence headers

Every file states its licence and copyright in the
[REUSE](https://reuse.software) format. A source file starts with (in its own
comment syntax, after any `#!` line):

    // SPDX-FileCopyrightText: 2026 The SlotShield authors
    // SPDX-License-Identifier: Apache-2.0

Files under `sw/driver/` use `GPL-2.0-only OR Apache-2.0`. Files that can't
carry a comment (Markdown, PDFs, data, lock files, generated files, vendored
code) are covered in [`REUSE.toml`](REUSE.toml) instead. `reuse lint` checks
all of it on Subaya. Don't add per-file AI tags: AI use is disclosed once, at
project level (below).

## Bringing in third-party material

Anything external that enters the repo or the build gets, **in the same PR**:

1. a `VENDOR.md` next to it, when vendored: upstream URL, version or tag, commit,
   checksums, licence, date, and why it's vendored;
2. a row in [`THIRD_PARTY.md`](THIRD_PARTY.md);
3. a `REUSE.toml` annotation for it, when vendored, and its licence text in
   `LICENSES/`;
4. its attribution text in [`NOTICE`](NOTICE), if its licence asks for that
   (Apache-2.0 §4(d) does);
5. a line in the PR description naming it.

Vendored files are never edited. **No third-party RTL** enters `rtl/` (our
commitment in Proposal §11; rules §8 and §12 allow no copyrighted material
without express written permission). Microchip IP is committed only as generator configuration.

## Evidence tags

A pull request cites the commits its runs were made at. A squash merge or a
rebase would leave those commits unreachable, so each cited commit gets a tag
under `evidence/`: for example `evidence/ss-2c-green`, or `evidence/ss-3a-final`
for a PR's merged head.

**Evidence tags are never moved or deleted.** The `tags` ruleset (`ci/protect`)
refuses both, for everyone. When the head you cite moves (a new push, a rebase,
review fixes), tag the new commit with a new suffixed name, `-2`, then `-3`, and
so on (`evidence/ss-3a-final-2`). Cite the newest one, and keep the older tags:
they are the record of what each earlier citation pointed at.

## Security problems

Report a vulnerability privately, as [`SECURITY.md`](SECURITY.md) says, not in a
public issue.

## Secrets

Never commit secrets, tokens, keys, licence files or licence-server addresses.
The repo is going public. If you pushed one, even to a branch, **treat it as
published and rotate it**, then remove it.

## Commits and pull requests

- Small commits, each with a message saying what changed and why.
- A PR description a teammate who didn't watch the work can follow: the why, not
  only the what.
- A **Findings** section listing every RyuSimAlt or subaya-platform issue filed
  or linked, each with a one-line effect on us.
- Cite the evidence (run ids) for every claim of green.

## AI use

Claude (Anthropic), used through Claude Code, is the project's only AI tool. Its
use is disclosed at project level under contest rule §13 (README, "AI
disclosure", and later the project document): the work is AI-generated and
engineering-validated, and the authors review, understand and answer for all of
it.
