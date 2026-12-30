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
| `test/` | the card fake behind the driver's real ring core (`ss_fake.c`), `ss-ring-test`, `ss-lib-test` |
| `tools/` | `slotshield-tool` (info, kat, chains, statuses, loop, rate, latency, cycles, procs, recover, reset, kill) and the checks it shares with `ss-lib-test` |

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
