# Bench runs of ss 8.C: hybrid TLS on the kit

> **Draft.** Sessions 0 and 1 are done. Session 2's final figures are missing (`…`), and how they will be judged was written
> down before they were measured. Session 3 hasn't run.

**Hybrid TLS works on the card.** An unmodified nginx on bc2 served 41,000 X25519MLKEM768 handshakes to four different clients, 1,000 of them from Ubuntu's own nginx and OpenSSL. None failed, none fell back to software, and the driver counted exactly one card job per handshake, plus the provider's self-tests.

**Does the card save the server CPU time?** … (A: … ns of CPU per encapsulation; B, the best software: … ns)

| | |
|---|---|
| Image | build 1050: **one engine at 100 MHz**, `.job` sha256 `3c59da3d92a12f539de67d4dc860160ce2f94ce442ef8e0cab730f6e107736c6`. ss 7's image has more engines and must be measured again |
| Scripts | sessions 0 and 1: 4fd4a6b (tag `evidence/ss-8c-kit`). Sessions 2 and 3: 99d5f7d (tag `evidence/ss-8c-kit-3`), after an independent review: 14 findings on the first version, three more on the second |
| Archive | nginx 1.30.9, OpenSSL 3.5.10, liboqs 0.17.0 and our provider, built on Subaya and given to each run with `--input host:<run>:stack`. Sessions 0 and 1: run 35099, `STACK_SUMS` `6b546789e25f988815353520cbcb95b3ec3e5d2d34ac153683f0bd29ec67b802`. Sessions 2 and 3: run 35146, `062bab41c982f6e0b7e71bded448c2618257f25c8657bf20fdaa190e384dcb93` |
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
| … | `tls-cost`, slot 2b | … | … | … |
| 594 | `tls-load` | **fail**: the cores' load couldn't be measured (below) | 0.64 before, 1.75 after | `23f14ae114a84129e3de14cd74e9b7168f116c7e07295fbaf488442af7eca9dd` |
| … | `tls-load`, slot 2b | … | … | … |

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

**The difference between the two is a figure of its own:** the whole path took … cycles more than the bare call. If that is much, this record says which part is ours and could be made cheaper, because that would help A too.

**How the result will be read, decided before the measurement:**

| Bare liboqs call | Meaning | Then |
|---|---|---|
| at most 35,000 cycles in all three rounds, by the AVX2 code, with the clock right | the library is within the design's limit; run 592's check compared two different things | the baseline stands. The rest of the whole path's cycles is outside the bare call. How much of it A pays too wasn't measured |
| more than 35,000 in any round, by the AVX2 code | the library is slower here than the published figures | **A and B aren't compared.** Find the cause, fix it, and repeat side B of `tls-cost` and `tls-load` |
| any, but not by the AVX2 code | the baseline isn't what design 1829 asks for | the same |
| any, but the clock reads below 0.85 of the core's fastest (4.5 GHz on bc2) in any round | nothing: cycles are time multiplied by the clock, so a clock that reads low gives a false pass | the baseline isn't shown, and A and B aren't compared until the clock is settled |
| no figure, because `ss-kemraw` failed | nothing | the baseline isn't shown, and A and B aren't compared |

**If the baseline stands, A is compared with B's whole path, not with the bare call,** because A goes through OpenSSL and our provider too. The new `tls-cost` run is judged by the rule below, unchanged. Run 592 stays in this record as failed, with both ways of applying the limit.

**What slot 2b probably can't settle.** `net_ns` still comes from `/proc/stat`, because a normal user has no better source for the hard interrupts' time. So A's gap will probably be below zero again, and the rule will say "not shown" again. The slot settles the baseline, not the size of A's hidden cost: **the interrupts' share stays unmeasured for an ordinary user**. It can't produce a false saving while A's `host_ns` is above B's.

### CPU time per encapsulation

`ss-kemcost` does what TLS does with a client's share, reading the key and encapsulating, through OpenSSL and without TLS around it. Nanoseconds of CPU per encapsulation, the mean of three rounds, with the lowest and highest in brackets:

| Side | Processes | the process (`user` + `sys`) | the driver's threads | **`host_ns`** | `net_ns` | clock |
|---|---|---|---|---|---|---|
| A, the card | 1 | … | … | **…** | … | … |
| A, the card | 4 | … | … | **…** | … | … |
| B, liboqs | 1 | … | – | **…** | … | … |
| B, liboqs | 4 | … | – | **…** | … | … |
| C, OpenSSL | 1 | … | – | **…** | … | … |
| C, OpenSSL | 4 | … | – | **…** | … | … |

- **`host_ns`** adds up the process and the driver's two threads.
- **`net_ns`** is what the whole machine did more during the run than in a pause of the same length after it. It holds everything, a neighbour's work too.
- **Is B a fair baseline?** the bare liboqs call must need at most 35,000 cycles: … (clock … GHz, the core's fastest … GHz).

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
- **A round whose pause was busier than its run** (`net_ns` below zero) isn't averaged in: the run is repeated. Every round's `idle_ns`, the pause's share, is given: …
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

Every worker shares one server core. Each side's best worker count, and what set the rate:

| Side | Workers | Clients | Handshakes/s | p50 / p99 | Server core busy | Set by |
|---|---|---|---|---|---|---|
| A, the card | … | … | … | … | … | … |
| B, liboqs | … | … | … | … | … | … |
| C, OpenSSL | … | … | … | … | … | … |

**Run 594 failed, so none of its rates are quoted.** All 27 loads ran without a failed handshake, and the gate passed the card's nine. But on 7 lines the window over which the cores' load was taken didn't match the client's run: by up to 5.9 s in runs of about 10 s, mostly with a single client. The window was right around the client, so `/proc/stat` seems to have miscounted time while cores slept. Two changes for slot 2b:
- **The window comes from a clock, and a core's load from the scheduler's own count** (`/proc/schedstat`). If bc2 doesn't have that count, or it stands still, the step fails; it doesn't go back to `/proc/stat`. Each line also prints the window by `/proc/stat`, which tests the explanation.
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

## Session 3: what if something breaks?

Not run yet.

## For ss 9

- **The CPU time of the card's hard interrupts.** An ordinary user can't measure it on bc2. A privileged counter could, for example the kernel's own interrupt times or the CPU's performance counters; that needs David.

## What this doesn't show

- Any figure for ss 7's image, or energy (ss 9).
- A client on another machine, or a server for real users.
- HAProxy and OpenVPN, which use threads (8.D).
