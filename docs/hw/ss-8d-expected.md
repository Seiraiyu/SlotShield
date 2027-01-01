# What ss 8.D's full kit session should show about resets

Written on 2027-01-01 before the session, so that the result can't shape the expectation. The record is [`runs/hw-ss-8d.md`](runs/hw-ss-8d.md).

*Added after the session:* HAProxy's figure was 25 and 25. OpenVPN's is missing: this page took for granted that the step prints it, and it didn't. Everything below is as written before.

**Most of HAProxy's 200 resets will probably meet an empty card.** `tls-happens` and `tls-vpnpens` each reset the card 100 times per policy, at random moments 5 to 50 ms apart (`slotshield-tool nudge`). `nudge` prints how many resets found a job on the card (`with_jobs_in_flight`), but it has no lower limit for it. An engine of ss 7 is about twice as fast as the one that nginx's resets met in run 641, so a job is there for a shorter time. That there are eight engines hardly matters, because three connections have at most three jobs on the card.

| Step | Load during the resets | Expected `with_jobs_in_flight`, of 100 per policy | Why |
|---|---|---|---|
| run 641 (done, for comparison) | nginx, 3 connections, build 1050 | 33 and 38, measured | about 2,700 jobs a second, each there for about 140 µs |
| `tls-happens` | HAProxy, 3 connections, build 1086 | **about 17; 10 to 25** | about 2,700 a second, each there for about 70 µs (a lone encapsulation's median in run 741): 0.19 jobs on average |
| `tls-vpnpens` | another program, one job after the other | **about 85; 70 to 95** | 70 µs on the card, then 5 to 15 µs until the next job |

The rates are estimates: no run has measured HAProxy with three connections and a debug driver.

**An OpenVPN handshake will very likely meet none of the 200 resets beside it.** About 80 handshakes with one job each, 70 µs long, give an expected 0.02 hits or so.

## How the result will be read

- Only the resets that found a job count as "a reset under load". The record gives that number, not 400.
- HAProxy's `retries` are a second sign: each is a job that came back from a reset and was sent again. They should be about as many as the resets that found a job, or a few more.
- Under 5 of 100 for a policy: the record says that the step did not show resets under load for it, and a repeat is decided then.
- A share outside the range above isn't a failure of the card. It means that this estimate was wrong, and the record says so.
- No reset will have met eight busy engines. That is ss 7.E's to show.
