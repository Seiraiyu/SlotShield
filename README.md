# SlotShield

**Drop-in post-quantum cryptography acceleration for every server.**

SlotShield is a PCIe-attached post-quantum crypto offload accelerator built in Microchip PolarFire® FPGA fabric. It implements NIST **ML-KEM-768 (FIPS 203)** as pipelined hardware engines behind a PCIe Gen2 x4 endpoint. A Linux driver and an OpenSSL 3 provider make it transparent to existing software: unmodified nginx, HAProxy, OpenVPN or OpenSSH get hardware post-quantum handshakes.

It is an entry in the [Microchip PolarFire FPGA Design Contest 2026](https://www.microchip.com/en-us/campaigns/polarfire-fpga-design-contest), Track 3 (High-Speed Fabric Systems), on the PolarFire Splash Kit (MPF300T-1FCG484E). The contest's official rules are Microchip's and are published by Microchip on the [contest page](https://www.microchip.com/en-us/campaigns/polarfire-fpga-design-contest); they are not part of this repository.

> **Status:** development phase; the final submission is due 2027-03-27. What can be built and run today is under [Building](#building).

## Why

Encrypted traffic recorded today can be decrypted once large quantum computers exist ("harvest now, decrypt later"). NIST finalised post-quantum standards in 2024 and plans to deprecate RSA and ECC by 2030. Lattice-based algorithms cost far more compute and energy per handshake, so migration is easy for hyperscalers and painful for everyone else. SlotShield aims to make post-quantum TLS affordable in throughput and watts on a mid-range, low-power, flash-based FPGA.

## Architecture

System block diagram: [`docs/contest/SlotShield_Block_Diagram.pdf`](docs/contest/SlotShield_Block_Diagram.pdf)

- **PCIe Gen2 x4 endpoint with scatter-gather DMA:** command and completion rings in host memory.
- **ML-KEM-768 engine cluster:** NTT/INTT datapaths, polynomial arithmetic, CBD samplers, compression. The engine count scales to fill the fabric.
- **Keccak farm:** parallel SHA-3/SHAKE cores.
- **Hybrid handshakes:** the card offloads the ML-KEM-768 half of hybrid X25519MLKEM768 TLS 1.3 handshakes. The host CPU does the classical X25519 half and supplies randomness, so the whole fabric goes to lattice maths. (The proposal planned to use PolarFire's hardened crypto processor and TRNG for these, but the kit's MPF300T is not an "S" device and lacks them.)
- **DDR4-backed job queues** and a **power telemetry** block that exports joules-per-operation counters.
- **ML-DSA-65 (FIPS 204)** signatures are a stretch goal.

Full design rationale: [`docs/contest/SlotShield_Proposal.md`](docs/contest/SlotShield_Proposal.md).

## Targets

| Objective | Target |
|-----------|--------|
| Throughput | ≥ 100,000 ML-KEM-768 ops/s over PCIe |
| Latency | < 150 µs end to end at low load |
| Energy | ≥ 10× lower J/handshake than a server CPU core, measured on the kit |
| Correctness | Bit-exact on all NIST FIPS 203 Known-Answer Tests, in simulation and on hardware |
| Side channels | Constant-time: no secret-dependent branches or memory indexing |
| Integration | Stock nginx serving hybrid X25519MLKEM768 TLS 1.3 through the card |

**Measured on the kit so far** (2027-01-01, [runs 748–818](docs/hw/runs/hw-748-818.md)): 136,159 ops/s for an equal mix of keygen, encaps and decaps, and 64 to 102 µs at the median for a lone call. About 0.3% of lone calls took longer than 150 µs. The two figures were measured separately. Energy isn't measured yet.

## Verification

Every RTL change is gated on the NIST FIPS 203 Known-Answer Tests. They run in a **SystemVerilog UVM** testbench on **RyuSim** and are checked against a golden model. All simulation logs are kept as evidence.

## Toolchain

- **[Subaya](https://subaya-dev.com):** CLI-driven FPGA development platform (`suya`), used for simulation and builds.
- **RyuSim:** SystemVerilog simulator, run through Subaya.
- **Microchip Libero SoC:** synthesis, place-and-route and IP generation for PolarFire.

SlotShield also serves as a real-world proving ground for Subaya and RyuSim.

## Building

Everything here runs from a clone of this repository. Some steps need
[Subaya](https://subaya-dev.com), the platform we build and simulate on, and some
don't:

| Step | With Subaya | Without Subaya |
|------|-------------|----------------|
| Simulate | yes: RyuSim runs on Subaya | no: RyuSim + UVM is our only simulator, and it runs on Subaya |
| Build a bitstream | yes | yes, with your own Libero SoC |
| Program the kit | yes, remotely, on our kit | yes, with FlashPro Express, on your kit |

### What you need

- A Microchip PolarFire **Splash Kit** (MPF300T-1FCG484E).
- **Libero SoC 2026.1** with a licence that covers the MPF300T (a Silver licence
  is enough), and **FlashPro Express**, which installs with it. Only needed to build
  or program without Subaya.
- To use Subaya: an account, and `suya` at least at the version in
  [`ci/suya.version`](ci/suya.version); plus `git`, `jq` and a POSIX shell.

### Simulate

Every simulation is a job in [`ci/jobs.toml`](ci/jobs.toml), run on Subaya by
`ci/run`. Before the first run:

- log in with `suya auth login` (`suya auth whoami` shows who you are);
- your Subaya account needs access to the project this repo is bound to, whose
  id is in [`ci/subaya.project`](ci/subaya.project). Without that access, `ci/run`
  can't start a job: Subaya projects are per organisation.

`ci/run` uploads the commit at `HEAD`, so commit first. A simulation needs no
push; a bitstream build does (below).

    ci/run --list              # every job: name, lane, catalogue (jobs or negative), sets
    ci/run plain-smoke         # one job: seconds to a few minutes
    ci/run --set pr            # the set every pull request runs as GitHub checks: about 5 minutes

Each job writes `ci/out/<job>/result.json`. **It is overwritten by the next run
of that job**, including one inside a set, so note what you will cite first. It
holds the `verdict` (`pass` or `fail`), and the four things a pull request cites
in its description for each run it relies on: the Subaya `run_id`, the `commit`,
the RyuSim version (`ryusim_pin`) and the log's `log_sha256`. `ci/run` also
prints `suya sim report <id>`, which shows any run (sim, lint or host) on Subaya.
[`ci/README.md`](ci/README.md) explains the lanes, the sets and how a run is judged.

### Build a bitstream

Each FPGA image is a Subaya *App*: a directory under `fpga/` with its top level,
its constraints and its Microchip IP *configuration* (`components/*.tcl`; Libero
generates the cores from it during the build, so no generated IP is in the repo).

| App | Job | Directory | Top | What it is |
|-----|-----|-----------|-----|------------|
| `bringup` | `bringup` | `fpga/bringup` | `SsBringupTop` | the bring-up image: heartbeat LED, UART banner and echo at 115200 8N1, printing the commit it was built from |
| `pcie-regen` | `pcie-regen` | `fpga/pcie` | `SsPcieTop` | the PCIe Gen2 x4 endpoint and its clocking |
| `keccak-core` | `libero-keccak-core` | `fpga/keccak-core` | `SsKeccakMeasureTop` | one Keccak core, built to measure its area and speed |
| `poly-synth` | `libero-poly-synth` | `fpga/poly-synth` | `SsPolySynthTop` | the polynomial-arithmetic units, built to measure area and speed |
| `libero-smoke` | `libero-smoke` | `fpga/smoke` | `counter` | an 8-bit counter that proves the build flow |

**With Subaya.** Libero runs on our build box, one build at a time, about 17
minutes each. Push first: Subaya builds the commit GitHub has.

    git push -u origin HEAD
    ci/run bringup                 # waits up to 14 minutes, then prints the build id
    ci/run --follow <build id>     # if it is still running

The `.job` programming file lands in `ci/out/bringup/bitstream.job`. Place and
route never runs on pull requests: Libero jobs are run on demand.

**Without Subaya.** Each App's Libero flow is committed as
`fpga/<app>/flow/build.tcl`. Subaya generated it from the App's own files, and
`ci/run` fails any build whose flow no longer matches the committed copy. Run it
from the App's directory:

    cd fpga/bringup
    mkdir -p out
    SS_BUILD_COMMIT=$(git rev-parse --short=8 HEAD) libero SCRIPT:flow/build.tcl LOGFILE:out/libero.log

The programming file is `out/SsBringupTop.job`. Four edits make Subaya's output
standalone. `ci/flow` makes them, and each file's header lists the ones that
apply to it:

- `export_prog_job -export_dir` was the build machine's own work directory; it is `./out`.
- `bringup` stamps its commit into the bitstream. Subaya wrote the commit in as a
  literal; the committed flow reads it from `SS_BUILD_COMMIT` instead (8 hex
  digits, `00000000` if unset). The other Apps have no commit stamp, so they
  need only the `libero` line.
- Sources from outside the App directory (`rtl/keccak` for `keccak-core`,
  `rtl/poly` for `poly-synth`, `rtl/dma` for `pcie-regen`) were copied into the
  App's `_shared/` directory on the build machine; the committed flow names them
  by their repo paths (`../../rtl/...`), so run it from a full clone.
- Subaya's own end-of-flow marker (`.subaya_flow_done`) is dropped.

The job `bringup-flow` runs exactly these commands on our build box, and its
bitstream is programmed and checked on the kit (`docs/public/audit.md`, "env 4.B:
public-ready"), which is how we know they work.

### Program the kit

**Ours: remotely, through Subaya.** Our kit sits on a bench host that Subaya
drives, and nobody needs to be at the bench:

    suya hw run --runner polarfire-bench-1 --board splash-a --build <bringup build id> \
      --program splash-a \
      --uart-expect 'SLOTSHIELD BRINGUP v1' --uart-expect 'build <first 8 hex of the commit, upper case>' \
      --uart-timeout 120 --wait

It programs and verifies the FPGA with FlashPro Express. The run then passes
only if the UART prints the banner and the build's own commit. The evidence of a
programming run is its run id plus the UART capture's sha256 (`suya hw fetch <run id>`).
[`docs/hw/runs/`](docs/hw/runs/) records each one.

**Yours: FlashPro Express on your own host.** Connect the kit's USB port for the
embedded FlashPro5, and set the board up as Microchip's *PolarFire Splash Kit User
Guide* (UG0786) describes. Then, in FlashPro Express:

1. create a job project from the `.job` file;
2. check that the chain shows the MPF300T;
3. run the `PROGRAM` action.

On Ubuntu releases newer than Libero supports, [`fpga/prog/fpexpress`](fpga/prog/fpexpress)
explains the two library problems we hit and works around them. [`fpga/prog/scan-chain.tcl`](fpga/prog/scan-chain.tcl)
checks the programming chain without programming anything.

### Check that it runs

Open the kit's UART at 115200 8N1. Straight after reset the bring-up image
prints `SLOTSHIELD BRINGUP v1`, then once a second a status line
`count <n> build <commit>`, with `<n>` counting up in hex from `00000000`. The
first byte you send stops both for good, and from then on the image echoes every
byte back. To judge a saved capture:

    fpga/prog/uart-check <capture> <8 hex digits of the commit, upper case> <minimum status lines>

On our path, the `--uart-expect` patterns above pass or fail the run themselves.

### Host software

The Linux driver is in [`sw/driver/`](sw/driver/README.md), the library in
[`sw/lib/`](sw/lib/README.md) and the OpenSSL provider in
[`sw/provider/`](sw/provider/README.md); each README says how to build it. The provider has
run only on a fake card so far. The steps for a whole server go here when it has served TLS
on the kit.

## Repository layout

```
rtl/            synthesisable product RTL (SystemVerilog)
verif/          simulation: result contracts, UVM envs, golden model, KAT vectors, vendored uvm-core
fpga/           Libero Tcl, IP configuration, constraints, programming scripts
ci/             the Subaya seam: ci/run, ci/jobs.toml (see ci/README.md)
sw/driver/      Linux kernel driver (GPL-2.0-only OR Apache-2.0)
sw/lib/         userspace library
sw/provider/    OpenSSL 3 provider
docs/           contest documents (as submitted), hardware notes, coding standard
```

Each directory's README says what belongs there. Contributing:
[`CONTRIBUTING.md`](CONTRIBUTING.md). Third-party material:
[`THIRD_PARTY.md`](THIRD_PARTY.md) and [`NOTICE`](NOTICE).

## AI disclosure

Per contest rule §13, SlotShield is developed with **Claude (Anthropic)** through Claude Code. Claude writes the RTL, testbenches, driver, OpenSSL provider and documentation. The team sets requirements, reviews and approves every architectural decision and every merged change, performs all hardware bring-up and measurement, and owns the design. Nothing merges without passing the NIST Known-Answer Tests.

## Team

- **David Stonely:** lead, FPGA and review
- **Tige Kinsey:** team member

## Licence

[Apache License 2.0](LICENSE).
