# sw/provider

The OpenSSL 3 provider that sends ML-KEM-768 to the card (design 1829, plan 8.A). Apache-2.0.

OpenSSL's default provider does the X25519MLKEM768 key exchange and asks libcrypto for its
ML-KEM-768 half. `slotshield.so` answers that request, so nginx and other programs need no change.
X25519 stays on the CPU. ML-KEM's seeds come from `getrandom()` and travel in each job, because the
card has no random source.

**A production server wants `on_card_failure = software`.** The default, `fail`, fails the handshake
when the card can't do it, so that a benchmark never measures the CPU by accident.

**A missing or broken `slotshield.so` puts ML-KEM on the CPU without a word.** OpenSSL carries on when
it can't load a provider, even with `config_diagnostics = 1`, and nothing of ours is loaded then to
object. (Once loaded, our provider never drops out: with a bad setting, or with no card under `fail`,
it stays and refuses every operation. A card that turns up later is used once it passes the image
and known-answer checks.)

So **run `slotshield-provcheck` from the service's start step**, such as systemd's `ExecStartPre=`, with
the server's `OPENSSL_CONF` and the same OpenSSL libraries. It exits 1 unless OpenSSL's own lookup of
ML-KEM-768 returns our provider and it is ready. It looks once, before the start. **Under
`on_card_failure = software` it also passes with no card**, because the CPU will do the work: its "ok"
means the server will run as configured, not that the card is in use. Afterwards the proof
that the card does the work is the counters: `slotshield-provstat`, and the driver's own count.

| Path | Holds |
|------|-------|
| `ss_prov.c` | entry point, settings, teardown |
| `ss_prov_keymgmt.c`, `ss_prov_kem.c` | ML-KEM-768 keys; encapsulate and decapsulate |
| `ss_prov_card.c` | jobs on the card through libslotshield, one context per thread; retries, time limits and the failure policy |
| `ss_prov_soft.c` | `on_card_failure = software`: OpenSSL's own ML-KEM with the same seeds |
| `ss_prov_swref.c` | `slotshield_swref.so`, the software twin: liboqs in the card's place, ss 9's CPU baseline |
| `ss_prov_stats.c`, `slotshield_provstat.c` | the counters, and `slotshield-provstat <file>`, which prints them |
| `slotshield_provcheck.c` | `slotshield-provcheck`: exits 0 only if ML-KEM-768 goes to a provider that is ready |
| `ss_prov_selftest.h` | the known answer each new card context must give; written by `gen_selftest.py` from a NIST case |
| `conf/openssl-card.cnf`, `conf/nginx.conf`, `conf/haproxy.cfg` | example configurations for OpenSSL, nginx and HAProxy |
| `conf/openvpn-server.conf`, `conf/openvpn-client.conf` | the two ends of a test tunnel |
| `tools/slotshield-start.sh` | `slotshield-start.sh <server> [argument...]` starts a server only if `slotshield-provcheck` passes |
| `tools/vpn-load.sh` | OpenVPN's load client: new sessions and renegotiations, counted from its log |
| `tools/ss_tlsload.c` | `ss-tlsload`, the load client: full TLS 1.3 handshakes from several processes, checking the certificate and the group in each. Its rate counts from when all processes are ready to the end of the last handshake |
| `tools/ss_kemraw.c` | `ss-kemraw`: the bare liboqs call in cycles, without OpenSSL or our provider, from the same library file as the software twin |
| `tools/ss_kemcost.c` | `ss-kemcost`: CPU time per encapsulation through OpenSSL, the driver's threads included, and how long one can take when signals arrive |
| `tools/tls-serve.sh`, `tools/kit-tls.sh` | start and question a server (nginx, HAProxy or OpenVPN); every check that runs on the kit (`run-driver.sh tls-<step>`), rehearsed on the fake card by `ci/host/tls-kit.sh` |
| `tools/tls-gate.sh` | did the card do the work of this run? See below |
| `tools/tls-certs.sh` | a test CA and server certificate, ECDSA P-384 |
| `test/` | `ss-prov-test`; the fake card with faults to switch on, and `ss-fakectl`, which switches them from a shell; the interoperability clients (`go/`, `s_client.sh`, `ss_oqs_interop.c`); `bad_share.py` |

### nginx

Unmodified nginx (1.30.9 is what we test) uses the card when it starts with `OPENSSL_CONF` naming a
filled-in copy of `conf/openssl-card.cnf`. `conf/nginx.conf` offers X25519MLKEM768 only. nginx's workers
wait while the card works, so give it about twice as many as it has cores. If root starts it, its workers
need the driver's group: `user nobody slotshield;`.

**`tls-gate.sh` proves that the card did a run's work.** It wraps a client, and passes only if three
counts from three places agree: the client's handshakes, all with X25519MLKEM768; the provider's encaps on
the card, with no fallback; and the driver's own job count. The driver counts every process's jobs, so
the card must have no other user during the run. A run in which the driver reset the card is rejected too,
even if the provider's retry hid it from the client.

```
SS_GATE_STATS=<stats file> SS_GATE_SERVER=<nginx master's pid> SS_GATE_INFO="slotshield-tool info" \
  tls-gate.sh ss-tlsload -C ca.crt -n 10000 -P 4
```

### HAProxy and OpenVPN

Both run unmodified (HAProxy 3.4.11 and OpenVPN 2.7.10 are what we test), with the same `OPENSSL_CONF`. Neither
says anything when `slotshield.so` is missing, so start them through `slotshield-start.sh`, or with
`slotshield-provcheck` in the service's start step.

- **HAProxy** is one process with many threads, and a thread sleeps while the card does its job. So `nbthread`
  has to be larger than the number of cores.
- **HAProxy's log can't count handshakes.** It drops a line when another thread is writing one. Use the counters.
- **A server should need no restart when a lost card comes back,** and that goes for nginx too. A process that did
  nothing while the card was away finds the new one at its first job, and logs `the card was away; it is back and gave
  a right answer`, at most once a minute. On the kit, nginx, HAProxy and OpenVPN used the returned card with the same processes
  ([`hw-ss-8d.md`](../../docs/hw/runs/hw-ss-8d.md)). OpenVPN's servers had got a SIGUSR1, its
  soft restart, while the card was away.
- **When a lost card comes back**, one thread tests it, and the policy still serves the others until the test has
  passed. So a few handshakes at that moment can fail, or run on the CPU with `software`.
- **OpenVPN** does its TLS in one thread, one handshake at a time. Its client can use the card too; then the card
  also does the client's key generation and decapsulation.

**Many new threads at once can run out of time.** A thread's first handshake is two jobs, a self-test and its own,
and both must fit into the time of one operation (150 ms by default, below), of which a job may wait 50 ms for a
free slot. If more threads start at the same moment than the card can serve in that time, some of them fail their
first handshake (or, with `software`, do it on the CPU), counted as `slow` or `busy`. One engine at 100 MHz does
about 7,800 jobs a second, which by calculation is enough for roughly 400 new threads or workers at the same moment.
That limit hasn't been measured, but 256 new threads at once had no failure (run 710, `docs/hw/runs/hw-ss-8d.md`).
A server with more needs a larger `slot_wait_ms` and `answer_wait_ms`.

**The same happens later if the load stays above what the card can do.** Every job then waits behind too many others,
not only a thread's first. The card fake shows it, and it is far slower than the card, 2 to 3 ms a job: with 64 threads
that all kept asking, 271 to 382 of 800 handshakes failed at the default limits, so several per thread (`tls-apps`,
three runs). Longer waits help against a short rush. Against a load that stays too high, only fewer handshakes or
`on_card_failure = software` do.

**With a `chroot`, the device must be visible inside it.** A thread opens `/dev/slotshield0` on its first handshake,
after the server has changed its root. `slotshield-provcheck` runs before that and can't notice. Under `fail` every
handshake then fails, and the log says `card down (No such file or directory)`.

### Settings

They go in the provider's section of the OpenSSL configuration (`conf/openssl-card.cnf`). With a bad
value the provider refuses every operation.

| Setting | Default | Meaning |
|---------|---------|---------|
| `on_card_failure` | `fail` | `fail` or `software` |
| `slot_wait_ms` | 50 | how long a job may wait for a free slot (1 to 10000) |
| `answer_wait_ms` | 100 | how long it may wait for its answer (70 to 10000; the last 20 are a look at whether the card still works) |
| `device` | `/dev/slotshield0` | the driver's device node |
| `stats` | none | a file for the counters, shared by all processes and never reset. The first process to start makes it, mode 0644, so all of them must run as one user, in a directory that others can't write to and, if the counts are nobody's business, can't enter. Several programs may use one at the same time. If another program keeps it locked for a second, the provider refuses every operation and logs why |
| `require_avx2` | 0 | software twin only: refuse every operation on a CPU without AVX2 |

The counters tell a card that couldn't (`failures`, `fallbacks`, `busy`, `slow`, `downs`) from a
client whose key was bad (`refused`). libssl sends the same alert for both. Logs and counters never
hold keys, seeds, ciphertexts or addresses.

One operation, retries included, keeps to the two limits together (150 ms by default):
no new try starts with less than 65 ms left. **It has two tries at most:** the second comes after a reset, or on a
new context when the card had been away. So if the card returns and is reset in that same moment, the operation
fails, counted in `failures` (or, with `software`, runs on the CPU). A third try would only help in those few
milliseconds. **These are the provider's tries.** When an engine on the card fails (`ENGINE_FAULT`), libslotshield
sends that job once more by itself, within the same time. So an operation can be up to four jobs on the card, and
the provider counts only its own second try, in `retries`. `tls-gate.sh` therefore rejects a run in which an engine
failed, because the driver has more jobs than it should. That run needs a look. Only what runs through the gate is
checked like this: a load beside resets, or while the card is away, isn't, and there the driver's counters have to be read. If the provider's second try fails too, the policy
decides, and the card isn't marked down. The check at start-up may take a second. A card that is
only busy is never marked down, except at start-up, where "ready" means that it gave a right answer.
One exception to the limit: a signal whose handler was installed with `SA_RESTART`. The kernel then
restarts the driver's wait itself, with its full time, so the limit doesn't hold: the wait can then last
until the driver's own 1 s deadline. Measured on the kit with a card that doesn't answer (build 1050, run 643):
1,007 ms with `SA_RESTART`, 104 ms with other signals, 102 ms with none. Without `SA_RESTART`, the library
takes the time already waited off.

One process sends one job and sleeps until it is done, so a server needs several to keep the card busy. On
build 1050 (one engine at 100 MHz) four nginx workers on one core were the best of 1, 2 and 4; one worker reached 2,861
handshakes/s and four 4,735 (run 603, `docs/hw/runs/hw-ss-8c.md`). Another image needs its own measurement.

### Differences from OpenSSL's own ML-KEM-768

- A key can't be imported from its 64-byte `seed` alone; give the private key. (Keygen takes a `seed`.)
- `EVP_PKEY_check` makes FIPS 203's checks on each half, but doesn't notice a private key whose public
  half belongs to another key.

### Build and test

`OPENSSL_DIR=<built OpenSSL 3.5 tree> sh sw/provider/build.sh [test]`, with `OQS_DIR=<liboqs build
tree>` for the twin. On Subaya: `ci/run prov-kat`, `prov-secrets`, and with nginx `tls-smoke`,
`tls-interop`, `tls-negative`, `tls-apps` (HAProxy and OpenVPN) and `tls-stack` (which builds the archive for the bench host).
`ci/host/prov-deps.sh` fetches everything from outside by checksum.
