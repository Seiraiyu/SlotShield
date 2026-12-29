# SlotShield

PCIe Gen2 x4 post-quantum crypto offload card built in PolarFire fabric (no soft CPU): an ML-KEM-768 (FIPS 203) engine cluster, a Keccak farm and SG-DMA rings, plus a Linux driver and an OpenSSL 3 provider. ML-DSA-65 (FIPS 204) is a stretch goal only. The headline metric is measured joules per handshake.

It is our entry in the Microchip PolarFire FPGA Design Contest 2026: Track 3, Splash Kit, registration PFDCT3-17, selected for the development phase.

**The kit's device is MPF300T-1FCG484E, not MPF300TS.** The package marking was checked on 2026-12-15 (MPF300T, FCG484, -1, date code 2247), and it matches UG0786 Rev 5. Non-"S" PolarFire devices have the User Cryptoprocessor and its NRBG disabled. So the proposal's hardened-crypto ECDH path and TRNG seeding (proposal §3/§4, portal "Novelty") are not available on our hardware. **Decision (David, 2026-12-17): the host does X25519 and supplies randomness.** We have to use the kit provided, so this is a pivot we live with, not a redesign:
- The card offloads only **ML-KEM-768**, and the whole fabric still goes to ML-KEM engines.
- The server's CPU runs the classical X25519 half in software, as OpenSSL already does.
- Our OpenSSL provider takes ML-KEM's random seeds from the kernel (`getrandom()`) and passes them to the card in each job descriptor. The card has no random source of its own.

The final project document must explain the change, because the submitted "hard crypto block + soft lattice engines" novelty claim no longer holds. Rules §9 (final judging) scores "evolution and refinement of the project beyond the original proposal", so we present it openly. The proposal and portal text stay as submitted.

SlotShield is also **dogfood**. The owner's main goal is to prove out Subaya (subaya-dev.com, the CLI-driven FPGA toolchain) and RyuSim (Seiraiyu's SystemVerilog simulator). Friction in either is a finding to record, not something to quietly route around.

## Sources of truth

- **Architecture:** `docs/contest/SlotShield_Proposal.md` and `docs/contest/SlotShield_Block_Diagram.pdf`. Deviations from the proposal need David's sign-off (see "Approvals" below).
- **Contest rules:** Microchip's, so not in the repo (env 4, David's Q2452): `PolarFire_Contest_2026_Official_Rules.txt` and `.pdf` are in the Coxswain file set `polarfire-splash-docs` (`cox files pull polarfire-splash-docs`). Grep the `.txt` before answering anything about deadlines, deliverables, AI use, IP or licensing.
- **Kit documentation:** the Coxswain file set `polarfire-splash-docs` (`cox files pull polarfire-splash-docs`). It holds the Splash Kit user guide UG0786, the QuickStart guide, DG0756 (PCIe endpoint + DDR3/DDR4 data-plane demo, the reference for PCIe bring-up) and DG0796 (JESD204B, the factory demo). The PDFs are Microchip's: read them from the file set and don't commit them. Microchip demo designs are for reference only: we committed to no third-party RTL (Proposal §11), and rules §8/§12 forbid copyrighted material without written permission, so we don't copy theirs.
- **What we submitted:** `docs/contest/SlotShield_Portal_Submission.md`. Judges scored us on these claims, so keep delivering them.

## Dates

| Date | Event |
|------|-------|
| 2026-12-11 | Splash Kit ETA |
| 2027-03-27 | Final submission deadline (dev phase began 2026-11-30) |
| 2027-05-15 | Winners announced |

The timeline is comfortable. Choose dogfooding over speed.

## People

A small, AI-first team: **David Stonely** (lead, `stonelyd`), **Tige Kinsey**, and Claude. Roles are fluid, and anyone may pick up any piece of work. Only a few things are fixed:

- David approves deviations from the proposal, and is the contact for the judges.
- Humans do all the physical hardware work.
- Claude is the only AI tool.

**AI-first, not vibe-coded.** Claude does much of the writing, but the humans must understand all of it. §13 requires "full technical understanding", and judges may question either member. So document heavily and keep Tige informed. Write every design doc, PR description and verification report so a teammate who didn't watch the work can follow the why, not just the what.

Proposal §11 describes the human role (review, approval, all hardware work, answering judges) as a contest commitment. Wherever we describe who did what, give an accurate account of the split.

## Approvals

David (2026-12-20) wants to approve **only deviations from the proposal**. A deviation is any change to the architecture in `docs/contest/SlotShield_Proposal.md` or the block diagram, any scope change, or dropping or weakening a claim in `docs/contest/SlotShield_Portal_Submission.md`. The 2026-12-17 crypto pivot (card does ML-KEM-768 only; host does X25519 and supplies randomness) is already approved and is not a new deviation.

Everything that stays within the proposal (designs, plans, reviewed PR merges, evidenced step ticks) is decided by the project's Coxswain coxswain, provided it passes the gates in this file:
- RTL is KAT-green on RyuSim + UVM, uses no third-party RTL (Proposal §11; rules §8/§12), and engine RTL is constant-time by construction.
- Merges need Subaya CI green on every `pr`-set job. A timing verdict of `unknown` is not a pass.
- Designs and plans explain the why well enough for a teammate who didn't watch the work (§13).
- A step that needs human hands on the bench (PCIe riser, cabling, power, power measurement, anything needing sudo) is ticked only after David or Tige confirms it. Programming and bench runs through Subaya (`suya hw run`) need nobody present (David, 2026-12-23): they are ticked on the hardware run ID plus captured evidence (UART, lspci, kernel log, the tool's result line). Other ticks need evidence on the record: a Subaya run or build ID, a committed log, or a member's report naming the result.

A design or plan that deviates says so in a section of its own, so it goes to David rather than being approved by the coxswain.

**Where members run:** by default on `cox-fpga-1`, hardware stages included, because Subaya's bench runs (`suya hw run`) reach the board from any box. `cox-worker-3` (bc2, the bench host) may be used too, but it's a small Linux box shared with other projects (David, 2026-12-29). Keep it to programming the board and light work: no heavy builds or wide parallel jobs, `-j8` at most. A process that dies there with `Killed` hit the box's memory cap; it isn't a flaky test. Driver crashes can also take the box down.

## Verification gate

An RTL change merges only when it is **KAT-green**: the NIST FIPS 203 Known-Answer Tests pass in a UVM testbench on RyuSim, checked against a golden model. Keep every simulation log, because they are the §13 evidence that AI-generated design was engineering-validated. Subaya run ids are the record: link every cited run from its PR with the commit, the RyuSim version and the log's sha256 (`ci/out/<job>/result.json`). Logs aren't committed. For the frozen tag (ss 10), every cited log is bundled onto its GitHub Release (design 1536, decided 2026-12-20).

**RyuSim + UVM is the only simulator.** Its UVM support is immature, and that is deliberate. When RyuSim gets in the way (crash, unsupported construct, wrong result), the work is **blocked**:
1. Reduce the failure to a minimal reproducer, and cite the IEEE 1800-2017 section that says what the correct behaviour is. That makes the case for a RyuSim bug, since there is no second simulator to compare against.
2. File it on `Seiraiyu/RyuSimAlt`, the slang-based RyuSim where UVM work happens. Link the issue from the PR or task.
3. Switch to other unblocked work.

Swapping in another simulator, or reshaping RTL or testbench code to dodge a RyuSim bug, is David's call. Other projects use RyuSim + UVM too, so search open `Seiraiyu/RyuSimAlt` and `Seiraiyu/subaya-platform` issues before filing: the gap may be known, with a fix version.

The UVM library is Accellera uvm-core 2020.3.1, vendored unmodified under `verif/third_party/uvm-core/` (third-party OSS that the §8 disclosure must name; provenance in its `VENDOR.md`, notice in `NOTICE`). RyuSim builds its DPI library with `--uvm-dpi` (RyuSimAlt#750, fixed in 2.4.0), so backdoor access works: `uvm-backdoor-probe` passed on Subaya as sim run 22970 on RyuSim 2.4.1 (`uvm_hdl_check_path`, `uvm_hdl_read`, `uvm_hdl_deposit`). A UVM job sets `uvm_dpi = "verif/third_party/uvm-core/src/dpi"` in `ci/jobs.toml`, which Subaya's PR checks pass as `--uvm-dpi` since subaya-platform #1043. UVM tests extend `ss_uvm_pkg::ss_base_test` (`verif/uvm_common/`); the rules are in `ci/README.md`, "UVM testbenches".

**Constant-time by construction:** in engine RTL, every branch, FSM transition and memory address is independent of secret data.

## Toolchain and CI

Mirror the CI seam of our sibling project `Seiraiyu/fpga-llm`, which uses the same box and the same RyuSim. Its `ci/README.md` is the reference for the commands and conventions.

- **The seam:** every simulation, build and lint runs on Subaya through `suya`. `ci/run` is the only local entry point (`ci/run <job>`, `--set pr`, `--list`). It uploads from **HEAD**, so commit before running it. `ci/README.md` is the seam's manual: lanes, job keys, the testbench result contract (`verif/common/ss_tb_pkg.sv`) and how a run is judged.
- **When Subaya blocks, the work blocks** (David, 2026-12-20). If `suya` or a Subaya job crashes, refuses, hangs or gives a wrong result, don't route around it: no running tools outside Subaya, no hand-patching its output, no skipping the job. Instead:
  1. Search open `Seiraiyu/subaya-platform` issues. If the problem is new, file it with the exact command, the run or build ID and the output. Link the issue from the PR or task.
  2. Tell the SlotShield coxswain. It has a direct channel to the subaya-platform coxswain and works the issue through with them.
  3. Switch to other unblocked work until a fix or an agreed workaround comes back through the coxswain.
- **Jobs are the shards:** `ci/jobs.toml` lists one job per RyuSim `+test=` scenario, each in sets `pr`, `nightly`, `manual` or `pending`.
- **Lean CI until we're near done** (David, 2026-12-23: "dont choke the project down with CI now, lean ci until were near done, then we will ramp up verification later on"). Every open PR re-ran the full sim suite on every push, and on every merge to `main`, which saturated `runner-home1`. So for now:
  - The `pr` set holds only lint (`lint-sv`), the host checks (`reuse-lint`, `secret-scan`, `kat-regen`), `plain-smoke` and `uvm-smoke` (the CI seam's self-tests, plain and UVM) and **one fast smoke sim per block**. Every other sim job is in `nightly`, and nothing is deleted. The current list is in `ci/README.md`, "Sets".
  - A new job goes to `nightly` unless it is its block's smoke.
  - The `main` ruleset isn't strict: a PR needn't be up to date with `main` to merge.
  - **KAT-green is still the gate.** A PR that changes RTL, or that closes a stage, cites green runs of the relevant `nightly`/`manual` jobs (`ci/run <job>`, with run id, commit, RyuSim version and log sha256), because the `pr` checks no longer cover them.
  - The full suite, strict branches included, comes back in stage **ss VR**, before submission.
- **Subaya is the CI.** The `subaya-connector` GitHub App posts one check per `pr`-set job on PRs and pushes to `main`. It uses the Checks API, so `gh run view` doesn't apply: follow the check's link to the Subaya run.
- **Configuration lives in TOML.** Add CI behaviour as jobs in `ci/jobs.toml`; the repo has no CI YAML.
- **Public CI** runs the `pr` set: lint, the host checks, the two seam smokes and one smoke sim per block. Under lean CI it is not the KAT gate; the cited `nightly`/`manual` runs are (see above). Subaya never runs a fork's PR (ci 15, subaya-platform #1160, deployed by #1180), and nobody may `ci/run` or `suya ci run` a fork's commit (CONTRIBUTING). On a public repo, checks show the verdict and links only (#1159).
- **Where things run:** RyuSim runs on the Subaya cluster `runner-home1`. Synthesis, P&R and Microchip IP generation run with Libero SoC on the build box `cox-fpga-1`, which is shared with fpga-llm's Quartus builds.
- **P&R stays off public CI.** Libero jobs live in the `manual` set and run on demand. The repo holds the scripts (Libero TCL, IP configuration), and anyone reproducing the bitstream brings their own Libero.
- **Hardware host:** the Splash Kit is attached to `cox-worker-3` (hostname `bc2`). It's on the bench with its own supply, USB via the embedded FlashPro5 (console on `/dev/ttyUSB0`), and later on a PCIe riser. That box programs and verifies the hardware and runs the driver work. Agents may work there through a SlotShield Coxswain session, within the limits in "Where members run". Driver crashes can take the box down, so expect to rescan or reboot. Privileged setup (`dialout`, udev rules, installing programming tools) needs David, because sudo needs a password. Libero 2026.1's programming tools are installed there (programming only; never build on bc2). Run FlashPro Express only through `fpga/prog/fpexpress`, which works around Ubuntu 26.04. `fpga/prog/scan-chain.tcl` checks the chain without programming anything. Setup and the reasons behind it: `docs/hw/bench-host-setup.md`.
- **Build-box rules:** builds reach `cox-fpga-1` only through Subaya. Agents don't SSH into it, change it or run two builds at once on it. Licence files stay out of the repo, and scripts never print licence variables.
- **The Libero lane is live (2026-12-17).** Libero SoC 2026.1 runs natively on the `cox-fpga-1` runner under a Microchip Silver licence valid to 2027-12-15. The licence covers only MPF300T-1FCG484E: MPF300TS and the IND/STD grades are refused. Subaya project 360 `mc-fpga` is bound to this repo. `.subaya/project.toml` declares the device `splash` = MPF300T-1FCG484E plus the Apps.
  - **Two lanes in `ci/jobs.toml`:** `libero` (Subaya generates the Libero flow from the App's RTL, `components/*.tcl` and `constraints/`) and `libero-cmd` (the App's committed Tcl or command). Each build produces a `.job`, a reports bundle and a timing verdict. Timing counts as **met** only with a constrained clock; `unknown` is not a pass.
  - **Run one** with `suya ci run --job <name> --ref <branch>`. It's one seat, one build at a time, about 16–19 minutes on the MPF300T.
  - **`--wait` gives up at 15 minutes** (subaya-platform #908), but the build carries on: follow it with `suya build report <id>`.
  - **Known quirks (low-priority Subaya bugs):** the bitstream is labelled `firmware.elf` (#898), the report says the runner is "pulling its image" (#1011), and `suya ci run` doesn't print the check link (#1012).
  - **Proven** by PR #2's `libero-smoke` job: it passed at 10 ns as build 577 and failed on purpose at 0.5 ns as build 578.
- **Microchip IP** (PF_PCIE, DDR4 controller; no System Controller crypto or TRNG, see above): commit the generator configuration and regenerate at build time. Whether the generated output may be redistributed is unverified.
- Committing Subaya config and internals is fine.

## Work order

After milestone 0, follow proposal §7. First get Keccak and NTT KAT-green and prove PCIe loopback DMA on the kit. Crypto goes onto hardware only after PCIe/DMA is proven. ML-DSA-65 starts only if ML-KEM is complete with time to spare.

## Contest rules that shape the work

- **§13 AI:** Claude is the only AI tool, and the final submission must disclose it and the nature of its contribution. Describe the submission as AI-generated *and* engineering-validated, never as "100% AI-generated". Microchip may ask the team to show they understand the design.
- **§8 final submission:** a project document of at most 10 pages, source, a README with build and programming instructions, a 3–5 minute video, and disclosure of third-party IP, OSS and AI tools. Submit a frozen git tag, because submitted files must not change after the deadline.
- **§8/§11/§12:** the work must be original, with no copyrighted material used without written permission (§8 closing paragraph, §12), and no third-party RTL (our Proposal §11 commitment). Submitted material becomes non-confidential and Microchip and DigiKey get a perpetual commercial licence to it. That is fine, since the project is Apache-2.0 open source (the kernel driver in `sw/driver/` is `GPL-2.0-only OR Apache-2.0`; design 1597). The copyright holder is "The SlotShield authors", the registered team members listed in `AUTHORS`, and no outside code is merged before the submission tag (§11/§12).

## Repo

- Commit as `David Stonely <david.stonely@seiraiyu.com>` (GitHub `stonelyd`). Worker boxes may have no git identity, so set it repo-local.
- The repo is public (since 2026-12-26, env 4.C). Keep secrets, licence files and tokens out of it: secret scanning and push protection are on, and `ci/public-check --public` checks the settings. `docs/public/flip.md` and `docs/public/audit.md` record how it went public.
- Layout: `rtl/`, `verif/`, `fpga/`, `ci/`, `sw/driver/`, `sw/lib/`, `sw/provider/`, `docs/`. Each has a README. Naming rules (the `ss_` prefix is the rule, no longer provisional): `docs/coding-standard.md`. Contributor rules, licence headers and third-party intake: `CONTRIBUTING.md`. Disclosure: `NOTICE`, `THIRD_PARTY.md`, `REUSE.toml`.
