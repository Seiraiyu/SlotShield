# verif/kat: the KAT harness

This directory checks an ML-KEM-768 implementation against NIST's Known-Answer
Tests (FIPS 203) and against our golden model (`verif/golden/`). Every check
runs on RyuSim through `ci/run` ([`ci/README.md`](../../ci/README.md)). Design
1595 sets out what to check and why. Plans 1598 (ss 1.A) and 1621 (ss 1.B) say
how it was built.

## What is here

| Path | Holds |
|------|-------|
| `vectors/` | NIST ACVP ML-KEM-768 and SHA-3/SHAKE vectors, converted to hex. They are vendored, and `VENDOR.md` records where they came from. `kat-regen` (a `pr` check) re-derives them from NIST's JSON and fails on any drift |
| `tools/acvp2hex.py` | the converter from ACVP JSON to these hex files |
| `common/ss_kat_vec_pkg.sv` | the ML-KEM vector reader. Both benches use it, so they read the files the same way |
| `common/ss_kat202_vec_pkg.sv` | the FIPS 202 vector reader (ss 2.A) |
| `tb/ss_golden_kat_tb.sv` | the plain-SystemVerilog bench that checks the golden model against NIST. It is what makes the golden model trustworthy as an oracle for everything else |
| `uvm/ss_kat_pkg.sv` | the DUT-independent UVM parts: the job item, the NIST and random sequences, the scoreboard and the latency check |
| `uvm/stub/` | `SsKatStub`, a stand-in DUT that computes with the golden model, together with its agent, env, tests and bench top. It proves the environment before any real engine exists. It is not product RTL |

## What the UVM environment checks

Each job (keygen, encaps, decaps, ekcheck or dkcheck) is checked in three ways:

1. **Against the golden model.** Every output byte has to match what
   `ss_golden_pkg` computes from the same inputs.
2. **Against NIST**, for jobs taken from a vector file. Every output byte has to
   match the vector's expected value.
3. **Against itself, in time.** Every job of one kind has to take the same
   number of cycles (see "How latency is defined"). This is the constant-time
   rule from CLAUDE.md, measured from outside the DUT.

The random test (`ss_kat_stub_rand_test`, `+kat_rand=N`) runs chains of four
jobs: keygen, encaps, decaps, and decaps with one random ciphertext bit
flipped. Normal decaps has to return the encaps `K`. Tampered decaps has to
return something else, which proves the implicit-rejection path ran, and it has
to take exactly as long as normal decaps. The sequence prints a `SEQ_SIG` line
that hashes every job it generated. Two runs with the same `+seed` must print the
same signature.

A run that makes no checks fails (`ss_tb_pkg`), so a sequence that sends
nothing can't pass.

## How to add a DUT

The sequences, the scoreboard and the latency check don't know about the DUT.
A new DUT, such as the ML-KEM engine in ss 5, brings only three things:

1. **An agent** like `ss_kat_stub_agent` in `uvm/stub/ss_kat_stub_uvm_pkg.sv`.
   It has three analysis ports:
   - the driver's `sent_ap`, which carries the item it was asked to send;
   - a request monitor's `ap`, which carries what actually crossed the request
     interface and stamps `t_req_done`;
   - a response monitor's `ap`, which carries the decoded outputs and stamps
     `t_rsp_done` and `rsp_stalls`.

   The driver and monitors are the only DUT-specific code, because they know
   the DUT's framing.
2. **An env and tests** that connect those ports to `ss_kat_scoreboard`'s
   `sent_fifo`, `req_fifo` and `rsp_fifo`. They also hand the scoreboard an
   `ss_kat_latency_check`. Copy `ss_kat_stub_env` and the stub's tests.
3. **Jobs** in `ci/jobs.toml`, copied from the `kat-uvm-stub-*` blocks with
   their `sources`, `dpi` and `uvm_dpi` keys. Plusarg lists use `:` and never
   `,` (for example `+kat_vectors=a.hex:b.hex`), because `ci/lib/toml.sh`
   splits TOML arrays on every comma.

If a kind's timing legitimately depends on public data, the DUT's response
monitor fills in `ss_kat_item.public_cycles`, and the latency check subtracts
it. For a sub-unit whose timing isn't meant to be constant, the test calls
`lat.set_policy("<kind>", SS_LAT_REPORT_ONLY)`. The latency check then prints
that kind's latencies without checking them. The design that adds such a kind
says why.

## Jobs

| Job | Set | What it runs |
|-----|-----|--------------|
| `golden-kat-keygen`, `-encaps`, `-decaps`, `-ekcheck`, `-dkcheck` | `nightly` (`-dkcheck` is the golden model's `pr` smoke) | the golden model against NIST, plain SV |
| `kat-uvm-stub-nist` | `nightly` | every NIST ML-KEM-768 case through the stub: 167 jobs, 898 checks |
| `kat-uvm-stub-rand` | `nightly` | 200 random jobs (50 chains) through the stub, `+seed=1`: 655 checks |
| `kat-uvm-lat-unit` | `nightly` | a unit test of the latency check alone, with no DUT |
| `neg-golden-kat-corrupt`, `neg-golden-kat-novectors` | `manual` | the plain bench fails on a corrupted vector and on a missing file |
| `neg-kat-uvm-flip`, `-leak`, `-nocheck`, `-proto`, `-lat-unit` | `manual` | the UVM env fails on a wrong output, a timing leak, a run with no checks, a protocol violation, and unequal latencies in the unit test |

The negative jobs are in `ci/jobs.negative.toml`. `ci/run` passes each one only
if it fails with its expected message. Under lean CI (CLAUDE.md), the UVM KAT
jobs stay in `nightly` until stage ss VR. A PR that changes RTL cites green runs
of them.

## How latency is defined

    latency = t_rsp_done - t_req_done - rsp_stalls - public_cycles

The terms are:

- **`t_req_done`:** the cycle the last request beat is accepted.
- **`t_rsp_done`:** the cycle the last response beat is accepted.
- **`rsp_stalls`:** the cycles in which the DUT offered a response beat but the
  bench's random `ready` held it back. `ss_stream_if` registers this as
  `stall`. Without this subtraction the bench's own back-pressure would make the
  latencies differ, and the check could never pass.
- **`public_cycles`:** cycles the DUT declares as depending only on public data.
  It is 0 unless a DUT sets it.

At the end of the run, every kind checked under `SS_LAT_EQUAL` must show
exactly one latency. Decaps and tampered decaps must also share one latency.
Each `LATENCY` line in the log gives a kind's latency, or lists the different
latencies it saw, with one example job for each.
