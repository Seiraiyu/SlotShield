# What HAProxy 3.4.11 and OpenVPN 2.7.10 do with the provider: notes for plan 8.D (2026-12-30)

Two draft runs on Subaya's host lane, on the card fake, as an ordinary user. Script: `ci/host/tls-apps-probe.sh` on branch `draft/ss-8d-apps`, not for main.

| Run | Commit | Log sha256 | Use |
|---|---|---|---|
| 35306 | ed69da1 | `cad223be180e4c0557c3a087066bd58a5651739bfb5ee6af13247be706836c4f` | the builds, HAProxy's first gate run, and OpenVPN without renegotiation. **Its other HAProxy results are void:** old processes were still running and shared the port |
| 35316 | 1a5d94c | `331818ee9e028b921efce633187dff0fb7f0ba4f23436d55e1eeb6385c52322e` | everything below, unless it says otherwise |

## Builds
- HAProxy builds in about 100 s with `TARGET=linux-glibc USE_OPENSSL=1`, without PCRE, zlib or Lua. It needs `libcrypt.so.1` from the system. Not checked on bc2; if it isn't there, try the build without it.
- OpenVPN builds in about 40 s with LZO, LZ4, DCO and plugins off. It needs libcap-ng.
- libcap-ng 1.0's GitHub archive needs autotools, and the lane has none. The probe compiled its two C files by hand. The plan must choose: that way, or a release archive with a ready `configure`. sha256 of the archive used: `c6d1d1bff16023846300bf73b6b06339a1c0753a9c0557500bc3d71e7764f865`.

## HAProxy
- **Group:** `ssl-default-bind-curves X25519MLKEM768` works. A client that offers only X25519 gets a handshake-failure alert.
- **Its log names the group,** but our load client sends no request, so HAProxy logs each of its handshakes through `error-log-format`. `%[ssl_fc_curve]` works there too: 400 of 400 lines.
- **The gate passes unchanged:** 400 handshakes with 4 threads, 400 card encaps, 404 driver jobs.
- **Self-tests:** one when the provider loads and one per thread that does a handshake.
- **Reload** (`-W`, `SIGUSR2`): 3 reloads under load, 3,000 handshakes, none failed. The master keeps its process ID and the workers are its children, which is what the gate looks for. The gate itself wasn't run across a reload.
- **Many threads at the default time limits:** 800 handshakes with 1, 4 and 8 threads, none failed. With 16 threads 3 failed, with 32 threads 13. The provider counted them as `failures`, not as `busy` or `slow`. Likely the fake: it computes one job at a time, about 400 a second, so the last of 32 waits about 75 ms. The same thing used up 150 ms in host run 34506. Not proven here.
- **At start:** it comes up in every case. A missing `slotshield.so` and a broken `openssl.cnf` both give handshakes on the CPU without a word in its log. No card under `fail`, or a bad setting: every handshake fails, and our line says why. No card under `software`: 4 of 4 by fallback. `slotshield-provcheck` exits 1 for the missing module and for no card under `fail`; the other cases weren't tried.
- **`chroot`:** can't be shown on today's fake, because it opens no device file. Handshakes worked after a `chroot` there, which says nothing about the card. The fake needs a stand-in file to open, or it's a kit test.

## OpenVPN
- **A session runs as an ordinary user** with `dev null` and `tls-groups X25519MLKEM768`.
- **Both ends log the group** in their "Control Channel" line, once per handshake (seen at `verb 4`): 7 lines, 7 encaps.
- **Card at both ends:** 7 handshakes gave 7 encaps at the server, and 7 keygens and 7 decaps at the client. Each end had a fake card of its own.
- **Renegotiation:** by default the other end refuses it for the first 60 s ("refusing premature incoming renegotiation request"); that time is its `hand-window`. With `hand-window 2` at both ends and `reneg-sec 5`, 32 s gave 7 handshakes. So the design's 200 handshakes would take about 15 minutes in one session. The plan needs several sessions at a time, or many short ones.
- **The gate can't be used yet:** it wants a client that prints `TLS_RESULT`, and it compares encaps only.
- **At start:** as HAProxy. No card under `fail`: it sends the alert `illegal parameter`, logs "slotshield: encaps: the card couldn't do it", and restarts the connection by itself every 2 s.
- **`chroot`:** not tried.

## What must run again on ss 7's image
7.C may change how a thread waits for the card, and 7.D changes how many engines answer.

| 8.D test | Again? | Why |
|---|---|---|
| HAProxy, 10,000 handshakes with 8 threads | yes | many threads waiting at once is what 7.C changes |
| HAProxy, more threads at the default time limits | yes | the limits are about waiting |
| HAProxy, 20 reloads under load | yes | threads end while jobs are on the card |
| OpenVPN, card at both ends | yes | two processes share the card, with all three operations |
| A reset and a lost card, both programs | yes | the waiting thread must be woken with an error |
| Builds, groups, logs, start-up without module or configuration, `chroot` | no | the driver's waiting isn't involved |

If 8.D's kit session can wait for ss 7's image, all of these run once instead of twice.
