# Bench runs of ss 8.C: hybrid TLS on the kit

**Hybrid TLS works on the card.** An unmodified nginx on bc2 served 41,000 X25519MLKEM768 handshakes to four different clients, 1,000 of them from Ubuntu's own nginx and OpenSSL. None failed, none fell back to software, and the driver counted exactly one card job per handshake, plus the provider's self-tests.

**Does the card save the server CPU time? Not shown, and the figures point the other way.** On this image, one engine at 100 MHz, an encapsulation costs the server 11.8 µs of CPU with the card and 7.7 µs with liboqs, the best software. With four processes it is 24.2 against 8.1 µs. The card's figures are lower bounds.

**How fast is it? Level with liboqs at best.** One server core reached 4,735 handshakes/s with the card and 4,798 with liboqs. The card needed four nginx workers for that and liboqs one, and the driver's threads used about 3% of a core that isn't counted here.

**What if something breaks?** With killed workers, reloads, 200 card resets and the card taken away under load, nginx kept running. With `on_card_failure = software` no handshake was lost to the card. One limit has an exception: a caller whose signals use `SA_RESTART` can wait up to about 1 s for a card that doesn't answer, not 150 ms.

| | |
|---|---|
| Image | build 1050: **one engine at 100 MHz**, `.job` sha256 `3c59da3d92a12f539de67d4dc860160ce2f94ce442ef8e0cab730f6e107736c6`. ss 7's image has more engines and must be measured again |
| Scripts | sessions 0 and 1: 4fd4a6b (tag `evidence/ss-8c-kit`). Session 2's failed runs: 99d5f7d (`-3`), after an independent review with 14 findings on the first version and three more on the second. Slot 2b: d933ff3 (`-4`), reviewed again. The sleep test and session 3: 33451cb (`-5`), reviewed again. The reviewers were independent Claude sessions |
| Archive | nginx 1.30.9, OpenSSL 3.5.10, liboqs 0.17.0 and our provider, built on Subaya and given to each run with `--input host:<run>:stack`. Sessions 0 and 1: run 35099, `STACK_SUMS` `6b546789e25f988815353520cbcb95b3ec3e5d2d34ac153683f0bd29ec67b802`. Session 2's failed runs: run 35146, `062bab41c982f6e0b7e71bded448c2618257f25c8657bf20fdaa190e384dcb93`. Slot 2b: run 35209, `5940b9ac5493e9899ea60b7f18f7fe0462734e1412b078e83ab45b9d3ec8656f`. The sleep test and session 3: run 35300, `0db79f45a4b156fa43fb76a37ca3baba8d3a64a0354959de931c5af9af592fa5` |
| Host | bc2: Intel Core Ultra 5 250K Plus, performance cores 0–5, efficiency cores 6–17, AVX2; glibc 2.43; its own OpenSSL is 3.5.5 |
| Clock and sleep | governor `powersave`, preference `performance`, 0.8–5.3 GHz, turbo on. Idle states C1, C2 and C3 take 1, 127 and 1,048 µs to wake from, by the kernel's figures. Nothing was changed |
| Placement | nginx on core 1, clients on cores 2–5, `nice` 10. The driver's two threads can't be pinned without root |

**The three sides.** **A** is the card. **B** is liboqs with AVX2, in a provider that is ours except for the ML-KEM code: the software baseline. **C** is OpenSSL's own ML-KEM, which is what a server gets today without us.

## Session 0: the machine (2026-12-30)

| Run | What | Result | bench.log sha256 |
|---|---|---|---|
| 580, 581 | preflight | pass. 581 repeated 580 because my script had lost its output | |
| 582 | `tls-probe` | pass, 4 of 4 checks: the archive runs here, AVX2 is there, port 8443 is free | `aa5b9c6cc6bf4b33c607339e1f2c14131e58167ccb628fdd3a480ae9d4e7707c` |

## Session 1: does it work? (2026-12-30, 13:05 to 13:10:41 UTC)

| Run | What | Result | bench.log sha256 |
|---|---|---|---|
| 584 | `tls-nist` | pass: 167 NIST cases and 1,000 random chains through OpenSSL; the driver and the provider both count 5,253 jobs | `caf4c65cff49c58cec799973fe9acb2b407b78eb63d9be0010187b841a6aef7d` |
| 586 | `tls-hands` | pass: 10,000 handshakes each from `ss-tlsload`, OpenSSL's `s_client`, Go 1.27.5 and oqs-provider 0.12.0; the gate accepts all four | `336fa532162b9ef1894cf9b442b68305ab0846fc2260416c0db971c82553d673` |
| 587, 588 | preflight | **refused** by `kit-ready.sh`: another program was loading bc2's disk (`io_full` 34% and 35%, limit 20%; `mem_full` 3.08% and 1.05%, limit 1%). Nothing was started | |
| 590 | `tls-ubuntu` | pass: 1,000 handshakes with Ubuntu's nginx 1.28.3-2ubuntu1.16 and OpenSSL 3.5.5, neither built by us | `1488eec3a645ceecf7de3c9cc657f6e8dca30ace9faad87bba1722721564be2d` |

583, 585 and 589 are the preflights that passed. No run had a reset, a timeout, a bad kernel line or a PCIe error. The logs also print handshake rates. Don't quote them: the box was shared.

## Session 2: what does it cost, and how fast is it?

| Run | What | Result | Host load | bench.log sha256 |
|---|---|---|---|---|
| 592 | `tls-cost` | **fail**: the baseline check (below) | 0.00 before, 0.97 after | `0d5b2428aa798ac8e169858c7e463d205c06d634def8338b429b3d572b4cab2e` |
| 601 | `tls-cost`, slot 2b | pass, 33 checks | 0.18 before, 1.08 after | `63e20e81f36c8a6420926fa8e62f7efd07ef2856e471a5a10ca4d8cfd7dc8b8f` |
| 594 | `tls-load` | **fail**: the cores' load couldn't be measured (below) | 0.64 before, 1.75 after | `23f14ae114a84129e3de14cd74e9b7168f116c7e07295fbaf488442af7eca9dd` |
| 603 | `tls-load`, slot 2b | pass, 88 checks | 0.92 before, 2.87 after | `a76f1eb294377ce080f39dd76ad758b63cc70e4de3f4a07c75e0ae0924e4ecc7` |
| 611 | `tls-sleep` | pass, 27 checks | 0.42 before, 0.11 after | `c5710013e664ecbb8fbede6c64f116bcfc61ba8066afc8a62b0b3bac4fdd21e2` |

Slot 2b ran from 14:53:25 to 15:00:44 UTC. Nobody else used bc2, no card reset or bad kernel line came, and the driver was unloaded after each run. The same holds for run 611, 15:48:48 to 15:50:23 UTC.

The sha256 is that of the capture `bench.log`, as `suya hw fetch` returns it. For the failed runs 592 and 594, `suya hw logs` prints two more lines at the end (`failed: step_failed: script`), so its output has another hash.

### Run 592: a failed run, and what it showed

`tls-cost`, 14:04 to 14:07 UTC, bc2 quiet (load 0.00 before it). **It failed one check of three rounds: liboqs needed 40,874 to 41,101 cycles, and the limit is 35,000.** Everything else passed: no failures, both driver threads counted, no reset, no bad kernel line. Nanoseconds of CPU per encapsulation, the mean of three rounds (lowest to highest):

| Side | Processes | `host_ns` | `net_ns` |
|---|---|---|---|
| A, the card | 1 | 11,939 (11,796–12,159) | 9,917 (5,250–15,750) |
| A, the card | 4 | 25,414 (25,408–25,417) | 21,667 (20,750–22,250) |
| B, liboqs | 1 | 7,739 (7,723–7,764) | 7,792 (7,750–7,825) |
| B, liboqs | 4 | 8,131 (8,059–8,226) | 8,188 (8,113–8,282) |

**The rule below, which was committed before the run (3cd8002), says "not shown": no saving can be claimed.** A's `net_ns` is below its `host_ns` in five of six rounds, so the machine's figure is too coarse to be a bound. The sixth says that the card costs more. The figures themselves point against the card: 1.5 times B with one process, 3.1 times with four.
- **Why `net_ns` is so coarse for A isn't known.** The kernel may count busy time in ticks and miss short wake-ups. That is a guess; nobody has tested it.
- **B's gap was at most 1.2%,** so the box was quiet.
- **The clock was right:** 5.29 GHz against the core's fastest, 5.3.

**Outside the rule, for information: C, OpenSSL's own ML-KEM.** The two process counts point in opposite directions, so neither may be quoted alone:

| Processes | A, the card | C, OpenSSL |
|---|---|---|
| 1 | 11,939 ns | 19,487 ns (19,456–19,515) |
| 4 | 25,414 ns | 20,211 ns (20,185–20,239) |

### Slot 2b: is the baseline as fast as it should be?

**What was wrong with the check.** The 35,000 comes from design 1829, which took it from SUPERCOP's 26,306 to 31,235 cycles on recent Intel cores. Those are figures for the bare library call. Run 592 timed the whole path: OpenSSL reads the key in, our provider runs, `getrandom()` is called, and only then liboqs. So `tls-cost` now times both on the same core with the same liboqs: the bare call with `ss-kemraw`, the whole path as before. **The limit's value doesn't change.** It is held against the bare call.

**This is a reading of the design, chosen after run 592 had failed.** Rule 4 says "B must reach at most 35,000 cycles", and B is the whole provider. For the bare call speak the rule's source, SUPERCOP, and the design's own table of kit figures ("liboqs within the 35,000-cycle rule"). The coxswain accepted this reading on 2026-12-30, before the bare call was timed on bc2. The reasons: SUPERCOP's figures are for the bare call, the check exists to catch a slow library, and A goes through OpenSSL and our provider too. Design 1829 has a dated note with the same words. By the literal reading, run 592's path is 17% over the limit, and this record says so whatever slot 2b shows.

**The difference between the two is a figure of its own:** the whole path took about 8,000 cycles, 1.5 µs, more than the bare call. That is less than 1% of the 210 µs that a whole handshake costs the server's core. What it goes to wasn't measured. By reading the code, the candidates are OpenSSL's own part (finding the algorithm, setting up the operation) and ours: reading the key in, allocating and wiping its object, and `getrandom()`. A goes through the same steps.

**How the result will be read, decided before the measurement:**

| Bare liboqs call | Meaning | Then |
|---|---|---|
| at most 35,000 cycles in all three rounds, by the AVX2 code, with the clock right | the library is within the design's limit; run 592's check compared two different things | the baseline stands. The rest of the whole path's cycles is outside the bare call. How much of it A pays too wasn't measured |
| more than 35,000 in any round, by the AVX2 code | the library is slower here than the published figures | **A and B aren't compared.** Find the cause, fix it, and repeat side B of `tls-cost` and `tls-load` |
| any, but not by the AVX2 code | the baseline isn't what design 1829 asks for | the same |
| any, but the clock reads below 0.85 of the core's fastest (4.5 GHz on bc2) in any round | nothing: cycles are time multiplied by the clock, so a clock that reads low gives a false pass | the baseline isn't shown, and A and B aren't compared until the clock is settled |
| no figure, because `ss-kemraw` failed | nothing | the baseline isn't shown, and A and B aren't compared |

**The result: the baseline stands** (run 601). The bare call took 32,944, 32,944 and 33,023 cycles in the three rounds, by the AVX2 code (liboqs calls it `x86_64`), at 5.29 to 5.30 GHz against the core's fastest, 5.3. The whole path took 41,072, 40,935 and 40,993.

**If the baseline stands, A is compared with B's whole path, not with the bare call,** because A goes through OpenSSL and our provider too. The new `tls-cost` run is judged by the rule below, unchanged. Run 592 stays in this record as failed, with both ways of applying the limit.

**What slot 2b probably can't settle.** `net_ns` still comes from `/proc/stat`, because a normal user has no better source for the hard interrupts' time. So A's gap will probably be below zero again, and the rule will say "not shown" again. The slot settles the baseline, not the size of A's hidden cost: **the interrupts' share stays unmeasured for an ordinary user**. It can't produce a false saving while A's `host_ns` is above B's.

### CPU time per encapsulation

`ss-kemcost` does what TLS does with a client's share, reading the key and encapsulating, through OpenSSL and without TLS around it. Nanoseconds of CPU per encapsulation, the mean of three rounds, with the lowest and highest in brackets:

| Side | Processes | the process (`user` + `sys`) | the driver's threads | **`host_ns`** | `net_ns` | clock |
|---|---|---|---|---|---|---|
| A, the card | 1 | 5,292 | 6,488 | **11,781** (11,690–11,843) | 11,250 (8,250–14,750) | 5.29 GHz |
| A, the card | 4 | 17,804 | 6,410 | **24,213** (24,038–24,539) | 20,500 (20,250–20,750) | 5.10 GHz |
| B, liboqs | 1 | 7,747 | – | **7,747** (7,733–7,760) | 7,767 (7,725–7,800) | 5.29 GHz |
| B, liboqs | 4 | 8,109 | – | **8,109** (8,085–8,147) | 8,165 (8,144–8,200) | 5.13 GHz |
| C, OpenSSL | 1 | 19,474 | – | **19,474** (19,429–19,498) | 19,558 (19,500–19,600) | 5.29 GHz |
| C, OpenSSL | 4 | 20,218 | – | **20,218** (20,191–20,246) | 20,261 (20,238–20,281) | 5.13 GHz |

- **`host_ns`** adds up the process and the driver's two threads.
- **`net_ns`** is what the whole machine did more during the run than in a pause of the same length after it. It holds everything, a neighbour's work too.
- **Is B a fair baseline?** Yes: the bare liboqs call needed at most 33,023 cycles, and the limit is 35,000 (above).

**The rule below says "not shown", for one process and for four.** A's gap is below zero in five of the six rounds, so the machine's figure is too coarse to be a bound. The sixth, round 1 with one process, says that the card costs more. B's gap was at most 0.8%, so the box was quiet. Run 592 gave the same verdict and nearly the same figures.

**Outside the rule, for information:** against C, OpenSSL's own code, the card's `host_ns` is lower with one process (11.8 against 19.5 µs) and higher with four (24.2 against 20.2). Neither may be quoted alone.

**Why does the caller's own share grow with four processes?** The driver's threads cost the same, but the callers go from 5.3 to 17.8 µs per job. From the code: neither our provider nor libslotshield polls or spins; a job is one call to submit it and one that sleeps until it is done. The driver's mutex can make the kernel spin briefly, which wasn't measured. **A longer sleep is enough to explain most of the jump**, about 512 µs instead of 140: a test of its own (run 611) showed that liboqs, too, gets 10 to 11 µs dearer when it sleeps that long before each operation. Whether that is colder caches, a deeper idle state or a slower clock after waking wasn't separated, and the driver may still add a share. See "What does sleeping cost?" below.

**How to read it, decided before the measurement.** One process and four are judged separately, and each round by itself. **A's gap** is its `net_ns` minus its `host_ns`: the hard interrupts, and whatever else `host_ns` can't see.

| In this order | Then the round says |
|---|---|
| A's gap is below zero | nothing: the machine's figure is too coarse to be a bound. **Not shown**, until that is explained |
| A's `host_ns` plus its gap (its `net_ns`) is below B's `host_ns` | the card saves the server CPU time, on this image. Point 1 below stays beside it: the kernel's way into and out of idle is in neither figure |
| A's `host_ns` is below B's, but by less than the gap | **not shown** |
| A's `host_ns` is above B's by less than the gap | **no saving shown**. This isn't a draw that might go the card's way: `host_ns` leaves out part of A's cost and none of B's. What leans against A is that its clock may drop while it sleeps, and that its threads may run on efficiency cores |
| A's `host_ns` is above B's by more than the gap | the card costs the server CPU time, on this image |

- **All three rounds must say the same.** Otherwise the answer is "not shown".
- **B's gap says whether the box was quiet.** B never sleeps and causes no interrupts, so its `net_ns` and `host_ns` should agree. If they differ by more than 10% of `host_ns` in any round, the box wasn't quiet: the run is repeated once, and both are reported.
- **A round whose pause was busier than its run** (`net_ns` below zero) isn't averaged in: the run is repeated. That didn't happen. Every round's `idle_ns`, the pause's share, for one process and for four: A 0, 500, 250 and 500, 250, 750; B 75, 25, 0 and 6, 0, 0; C 75, 50, 25 and 12, 19, 12
- **The clock comes first.** If B with one process says `clock=low` or `unknown`, the 35,000-cycle check proves nothing, even when it passes. That is settled before A and B are compared.

**What must stand beside these numbers:**

1. **A's `host_ns` is a lower bound.** The hard interrupt is only in `net_ns`, and the kernel's way into and out of idle is in neither. So `net_ns` stands beside it.
2. **A small difference shows nothing.** Within the gap between `host_ns` and `net_ns`, a saving is "not shown", as in the table above.
3. **There is no cycle count for A.** Its threads may have run on another type of core at another clock.
4. **Only the sum of `user` and `sys` is reliable.** The kernel estimates how it splits.
5. **We don't know which cores the driver's threads ran on.** An efficiency core needs more time for the same work.
6. **The two sides meet the processor in different states.** A sleeps while the card works, so its clock may drop and its caches may cool; B runs in a tight loop that keeps its caches warm. What A's sleeps cost a busy server's caches wasn't measured.
7. **CPU time isn't energy.** These figures don't say which side needs fewer joules; ss 9 measures that. They hold for one engine at 100 MHz, build 1050.

### Handshakes per second

Run 603. Every worker shares one server core. Each side's best line, and what set the rate:

| Side | Workers | Clients | Handshakes/s | p50 / p99 | Server core busy | Set by |
|---|---|---|---|---|---|---|
| A, the card | 4 | 8 | 4,735 | 1.6 / 2.9 ms | 99% | the server's core |
| B, liboqs | 1 | 12 | 4,798 | 2.5 / 2.7 ms | 100% | the server's core |
| C, OpenSSL | 1 | 6 | 4,467 | 1.3 / 1.5 ms | 100% | the server's core |

- **The card is level with liboqs at best:** 1.3% behind it, and 6% ahead of OpenSSL's own code. **Its rate for one core is slightly flattering.** The driver's two threads aren't in the server core's load, unless they ran on that core. At 6.4 µs a job they used about 3% of a core elsewhere, which B and C didn't need.
- **The card needs four workers, B and C one.** A worker sends one job and sleeps until it is done. One worker stopped at 2,861/s with the core 59% busy, and two at 3,956/s with 82%.
- **The latencies can't be compared,** because the client counts differ.
- **The engine was 60% used** at the card's best rate, so the server's core was the limit, not the engine.

All lines, handshakes/s and what set the rate (`s` server, `c` clients, so "at least", `w` waiting):

| Side | Workers | 1 client | second | third | most clients |
|---|---|---|---|---|---|
| A | 1 | 903 c | 2,692 c | 2,855 c | 2,861 w |
| A | 2 | 926 c | 2,773 c | 3,931 c | 3,956 w |
| A | 4 | 919 c | 2,001 c | 3,411 c | 4,735 s |
| B | 1 | 1,003 c | 3,794 c | 4,784 s | 4,798 s |
| B | 2 | 1,037 c | 3,726 c | 4,729 s | 4,783 s |
| B | 4 | 1,048 c | 2,507 c | 4,247 c | 4,735 s |
| C | 1 | 1,003 c | 3,353 c | 4,467 s | 4,424 s |
| C | 2 | 1,006 c | 3,300 c | 4,320 s | 4,354 s |
| C | 4 | 1,008 c | 2,400 c | 4,061 – | 4,395 s |

The client counts are 1, 3, 6 and 12 with one and two workers, and 1, 2, 4 and 8 with four. The line marked – falls under the range rule below: its limit isn't quoted, its rate is.

**Run 594 failed, so none of its rates are quoted.** All 27 loads ran without a failed handshake, and the gate passed the card's nine. But on 7 lines the window over which the cores' load was taken didn't match the client's run: by up to 5.9 s in runs of about 10 s, mostly with a single client. The window was right around the client, so `/proc/stat` seems to have miscounted time while cores slept. Two changes for slot 2b:
- **The window comes from a clock, and a core's load from the scheduler's own count** (`/proc/schedstat`). If bc2 doesn't have that count, or it stands still, the step fails; it doesn't go back to `/proc/stat`. Each line also prints the window by `/proc/stat`, which tests the explanation. **Run 603 bears it out:** the new windows were all within 13 ms of the client's run. `/proc/stat` gave B and C with a single client 12.9 to 15.9 s where the clock said about 10.
- **Twelve clients with 1 and 2 workers, eight with 4.** Six and four left open whether more would raise the rate. All clients stay on performance cores 2–5, the same for A, B and C.

**What sets a rate, decided before the measurement.** Run 594 said `clients` on every line, even where the server's core was 99% busy: the script did look for a full server core, but then its question about the clients overwrote the answer. Now, in this order:

| `limit=` | When | What it means |
|---|---|---|
| `server` | the server's core ran something at least 95% of the time | the core is full: this is the server's rate |
| `clients` | the clients' cores were at least 80% busy, or the rate is at least 5% above the line with fewer clients, or it is the first line | more or faster clients might give more: the rate is "at least" |
| `card` (A only) | neither, and the rate is at least 90% of 7,819/s, what this one engine did alone (run 557) | the rate is within 10% of the engine's own |
| `waiting` | none of these | neither group of cores was full, and more clients gave less than 5% more. **The cause isn't shown.** On A, waiting for the card is a likely one: the engine's 118 µs, the transfer, the interrupt and the wake-up |

A rate that falls with more clients also ends up in `card` or `waiting`: the line before it then has the better rate, and that one is quoted.

**When a line's `limit=` isn't quoted.** The window is a little longer than the client's run, because it includes the client's start and end. That lowers a core's load: 90 ms in a run of 2.1 s turn 99% into 94%. The step itself fails only above 500 ms. So for each line, with the window `m`, the client's time `s` and a measured load `v`, the load during the client's run lies between `(v·m − (m − s)) / s` and `v·m / s`, at most 100%. If the ends of these ranges, for the server's core and the clients' cores, don't all give the same word, `limit=` and both loads aren't quoted. The rate still is.

**The step's own check covers the server's core only.** If the scheduler's count stood still on one of the clients' cores, their load would read too low without an error. So the clients' load is compared across A, B and C, and doubted if it stands out.

**More processes than the design allows.** Design 1829 and plan 1847 say at most 8. Twelve clients with 2 workers make 16: the clients, their parent, nginx's master and its 2 workers, besides a few shells. Four workers with 8 clients make 14. The coxswain agreed to 16 on 2026-12-30, for slot 2b's lines with 12 clients only, on a box that nobody else uses during the slot. Most of them wait at any moment, and the free memory is logged.

A's lines also give `card_used=`, the rate as a share of 7,819/s. The scheduler's count leaves out an interrupt that finds a core idle, so A's core load is a little too low.

- **Who did the work was checked each time:** A passes the gate, B's provider counted one encapsulation by liboqs per handshake, and C had no provider of ours.
- **Client and server share this machine,** and so its power limit. ss 9 needs its client on another one.

### What does sleeping cost?

**Run 611: a longer sleep is enough to explain most of the jump from one process to four.** All three rounds say so by the rule below, which was committed before the run. `user` + `sys` per encapsulation in µs:

| | Round 1 | Round 2 | Round 3 |
|---|---|---|---|
| A, one process, no added sleep | 5.3 | 5.7 | 5.5 |
| A, four processes, no added sleep | 18.9 | 17.9 | 17.9 |
| **The jump** | **13.5** | **12.3** | **12.5** |
| B, one process, no sleep (for comparison) | 7.7 | 7.8 | 7.8 |
| B, one process, 140 µs | 9.4 | 9.4 | 9.7 |
| B, one process, 512 µs | 20.1 | 20.2 | 19.9 |
| **B's step**, as a share of the jump | **10.7** (79%) | **10.8** (88%) | **10.2** (82%) |
| A, one process, 140 µs | 5.5 | 5.4 | 5.4 |
| A, one process, 512 µs | 22.2 | 21.8 | 21.7 |
| **A's step** | **16.7** | **16.4** | **16.3** |
| B, four processes, 140 and 512 µs (beside the verdict) | 9.4, 21.0 | 9.5, 21.0 | 9.4, 20.8 |

- **The sleeps were as long as they should be:** 141 to 143 µs and 531 to 610 µs. Every line with one process says `clock=ok`.
- **A's step is bigger than the whole jump.** An added sleep isn't the same as a longer wait for the card: the job still sleeps for its own 140 µs or more afterwards, and its median time rises from 141 to about 234 µs. So the step shows that A's caller gets dearer too, not by how much with four processes.
- **What it means for a server:** whoever waits longer between operations pays more CPU time for each, with the card and with software. A design that makes a caller wait longer, such as answers collected into batches, is likely to raise the caller's own cost.

**What was tested:** does a caller's CPU time per encapsulation grow because it sleeps longer? `ss-kemcost` sleeps 140 or 512 µs before each encapsulation, as long as a card's job takes with one process and with four. The software side needs no card, so it shows what sleeping alone can cost.

**How to read it, decided before the measurement.** All figures are `user` + `sys` per encapsulation, in the same round, 4,000 per process:

- **The jump** is A with four processes minus A with one, neither with an added sleep. In run 601 it was 12.5 µs. Below 6 µs in a round, the jump wasn't reproduced, and the round says nothing.
- **B's step** is B with one process at 512 µs minus the same at 140 µs. Both make the same calls and differ only in how long they sleep.
- **A's step** is the same difference for A with one process.

| B's step, as a share of the jump | A's step | Then the round says |
|---|---|---|
| at least two thirds | at least one third of the jump | a longer sleep is enough to explain most of the jump |
| at least two thirds | less | a longer sleep makes software dearer. **For the card's caller that isn't shown** |
| at most one third | less than one third | a longer sleep explains little of the jump, as far as software can show it. Look at what else changes with four callers: the driver's mutex, the moves between cores, and the pinning (below) |
| at most one third | at least one third of the jump | the card's caller gets dearer after a longer sleep, though software doesn't. Part of the jump is shown. The place to look is what the card's path does after waking |
| between them | any | it may explain a part |

- **All three rounds must say the same,** or the answer is "not shown".
- **A round without a verdict:** if one of its lines fails, or a line with one process doesn't say `clock=ok`, the round says nothing, and so the answer is "not shown".
- **The sleeps are checked first.** The real length isn't printed. It is 1,000,000 × processes / `per_s` minus the time of one encapsulation (`p50_us`), in µs. A sleep never ends early, but it can end late by the time the core needs to wake, 127 µs from C2 by the kernel's figure. So the short one must be 140 to 270 µs long and the long one 512 to 700, in each line that a step uses. Otherwise the round says nothing. The real lengths are quoted with the verdict.

**What it can't show, whatever comes out:**

- **It doesn't clear the driver.** A dearer B shows that sleeping alone can cost this much, not that nothing else adds to A's jump.
- **B's step can be too big for A.** liboqs runs about 7.7 µs of AVX2 code after waking, on a clock that is still rising, with cold tables, and perhaps while the core powers its wide vector units up. The card's caller runs mostly other code.
- **A's step can be too small.** Its job sleeps twice, and only the part before the submit follows the long sleep. The part after the answer still follows a wait of about 140 µs.
- **The two sleeps aren't the same kind.** The kernel knows when a timer ends and picks the idle state by it. It can't know when the card's interrupt comes. And B is woken by a timer on its own core, A by the driver's thread, usually from another core. So for the same 512 µs they may sleep in different idle states.
- **The jump also contains a change of place.** A with one process is pinned to core 1; A with four may move between cores 2–5. B with four processes, asleep for 140 and 512 µs, is measured the same way and stands beside the verdict without changing it.
- **Which part of the price is caches, idle state or clock.** The clock is measured in a busy loop, so it doesn't show how slow a core is just after waking. The idle states that the cores really used aren't recorded.

## Session 3: what if something breaks? (2026-12-30, 19:15:04 to 19:18:05 UTC)

**nginx kept running through every fault tried here.** The policy `on_card_failure` decides what happens while there is no card: `software` lost no handshake, and `fail` refused every one, as it is meant to.

| Run | What | Result | bench.log sha256 |
|---|---|---|---|
| 635 | `tls-nist` | pass, 4 checks | `a1c2db75e0eec1acffeee793add67bb7047e69c4825e21a00fe0c864eced2630` |
| 637 | `tls-kills` | pass, 10 checks | `4699998748054643f0ac0c79f3c001570878e13a2ab388bc83f1b5ab192ae739` |
| 639 | `tls-reloads` | pass, 7 checks | `54b3ea4a9f54c821e21f78541fe423f3df10ecf492629fb66d6adb75f71ed387` |
| 641 | `tls-resets`, debug driver | pass, 17 checks | `c9cdffa8dcd155626003d96075ca86b3e85a8099512b9a42f5eb317496baaf78` |
| 643 | `tls-limit`, debug driver | pass, 13 checks | `cab0170e0562ecbf7d4e829be0d5c6b6b97a28eb6dc9a514f941d6b919598369` |
| 645 | `tls-gone` | pass, 30 checks | `8208a8e0d01c946ab123ed3cbae181f5436988fef7920d50df0190be7ed391a6` |
| 647 | `tls-nist` again | pass, 4 checks | `4f8152cfdc046609a1e1357f9b7a2009f6129aad7b903519e67566b4e3275b24` |

The even runs between them, and 648 at the end, are preflights that passed. The scripts are 33451cb (`-5`) and the archive is run 35300's, as in the sleep test. bc2 had the same boot id throughout. After each run the driver was unloaded, the card's bus mastering was off, and there was no bad kernel line, IOMMU fault or PCIe error.

Load came from `ss-tlsload` with three connections at a time, against nginx with four workers. After each fault a clean run of 1,000 handshakes followed, and the gate accepted it: one card job per handshake, no fallback, no retry. The nginx was the one that had just met the fault, except after `tls-gone` (below).

| Fault, under load | Handshakes done | Lost | Slowest | What the provider did |
|---|---|---|---|---|
| 100 workers killed with `SIGKILL` | 22,468 | 32, at most one per connection and kill allowed | 2.6 ms | nothing unusual. The driver made no reset |
| nginx reloaded 20 times | 23,000 | 0 | 5.8 ms | nothing unusual |
| 100 card resets, `fail` | 7,500 | 0 | 4.7 ms | 37 retries |
| 100 card resets, `software` | 7,500 | 0 | 4.4 ms | 39 retries, no fallback |
| card taken away, `fail` | 701 | 5,299, **as intended**: this policy refuses to go on without the card | 2.6 ms | an error for each lost handshake |
| card taken away, `software` | 7,500 | 0 | 7.3 ms | 6,834 fallbacks, 20 of them for the check below |

- **Killed workers:** a handshake is lost when its own worker dies. The jobs that a dead worker left on the card disturbed nobody else.
- **Resets:** jobs were on the card at 33 and 38 of the 100 resets. The provider sends such a job again with the same seeds.
- **All 200 resets happened, though the kernel log has only 20 lines about them** (`card_reset_lines=20`). The driver limits how often it writes that line, so that a card resetting in a loop can't flood the log: at most 10 lines in 5 s, the kernel's default. Each batch of 100 took well under 5 s, so each left 10 lines, counting 1 to 10 and 101 to 110. What counts every reset is the driver's own counter, `resets 200` in `slotshield-tool info` after the step. `slotshield-tool nudge` also reports `resets=100` for each batch.
- **Card taken away:** the kernel removed the PCI device (`remove`), and a rescan brought it back. Nobody pulled a card. Without it, 20 handshakes took 1 ms each or less. With `fail` the client gets the alert "illegal parameter"; with `software` all 20 succeeded, and the gate rejected that run because there was no card. An nginx started without a card behaves the same way.
- **Card back:** the nginx that was started without a card used it as soon as it was back. **Not tried on the kit:** the nginx that lost its card under load was stopped before the card returned. On the fake card, a process whose card stopped answering uses it again a second later (`tls-negative`, `prov-kat`).

**How long can a card that doesn't answer hold up a caller?** The debug driver stopped the card from answering, and the driver reset it after its 1 s deadline. The provider's own limit is 150 ms per operation, retries included.

| Caller | Slowest operation | Limit of the check |
|---|---|---|
| `ss-kemcost`, no signals | 102 ms | 170 ms |
| `ss-kemcost`, signals without `SA_RESTART` | 104 ms | 170 ms |
| `ss-kemcost`, signals with `SA_RESTART` | **1,007 ms** | 1,500 ms |
| nginx, `SIGUSR1` again and again (below) | 102 ms (whole handshake) | 200 ms |

**The 150 ms promise has an exception: a caller whose signal handlers use `SA_RESTART` can wait up to about 1 s.** The kernel starts the wait again at each signal, so only the driver's 1 s deadline ends it. This was known and is in `sw/provider/README.md`; now it is measured. nginx's handlers don't use `SA_RESTART`.

**How often nginx got the signal wasn't measured.** The loop in `kit-tls.sh` sleeps 10 ms each time, and before each signal it also searches `/proc` for the workers. So the interval is longer than 10 ms, by how much isn't known.

**The order differed from the plan's, decided before the session.** The plan had `tls-gone` third of the five faults. It ran last of them, because it takes the card off the bus: had the card not come back, the other faults could not have been tried. `tls-nist` ran first as well as last, so that a card already in a bad state would show before any fault.

## For ss 9

- **The CPU time of the card's hard interrupts.** An ordinary user can't measure it on bc2. A privileged counter could, for example the kernel's own interrupt times or the CPU's performance counters; that needs David.
- **The client on another machine.** Here client and server share a CPU and its power limit.
- **The gate's own CPU time.** Its checks run on this host too, so energy must be measured without them.
- **Cost and rate again on ss 7's image,** with one worker and with several.

## What this doesn't show

- An nginx that loses the card under load and then gets it back, on the kit. Only a card that stopped answering, on the fake card.
- What happens to traffic at the very moment when the card returns: no load ran then.
- **Known in 8.C's provider; fixed with 8.D (plan 1854, Task 11):** a process that did no job while the card was away notices only at its first job afterwards. It then takes the returned card for lost and refuses for one more second (with `software` it uses the CPU). Found by reading `ss_prov_card.c`, and shown on the fake card by host run 35959, where 8.D's new test fails on 8.C's provider. It wasn't measured on the kit.
- Any figure for ss 7's image, or energy (ss 9).
- A client on another machine, or a server for real users.
- HAProxy and OpenVPN, which use threads (8.D).
