# RyuSimAlt #965 against ss-5b's wipe checker (scratch, never merged)

Uses the real SsMlkemLeakyWrap, SsMlkemTop, ss_mlkem_wipe_check and ss_mlkem_axis_if from ss-5b 3ff202a.
Predictions, written before the first run, from IEEE 1800-2017 4.4.2, 4.5, 9.4.2 and 10.4: the Active
region empties before the next NBA region, so at the clock edge that samples i_clr the check's
"posedge clk" pass runs first and the "negedge rst_n" pass (rst_e_n_q falls by NBA) runs after it,
reading the n_wipes the first pass wrote; and a process waiting on owed sees both changes.

A wipe is counted 514 edges after the edge that sampled the clr. W = both counts before the step.
- gap 2: owed W+1 then W in one slot; then one wipe: W+1.   gap 3, 513: the same end.
- gap 514: n_wipes becomes W+1 in the slot the reset falls, so owed = W+1 (an old n_wipes gives W); end W+2.
- gap 515 and more: end W+2.

| Case | port, assign, direct must print |
|---|---|
| reset, gap2, gap3, gap513, gap514, gap515, single, badpacket | wipes = owed = 1, 2, 3, 4, 6, 8, 9, 10 |
| history of owed | 1 2 1 2 3 2 3 4 3 4 5 6 7 8 9 10 |
| sweep, gaps 1-6 and 505-530 | 59 / 59 |
| model | 0 mismatching cycles |

Sweep: 6 + 9 (505-513) gaps add 1 each, 17 (514-530) add 2 each: 10 + 15 + 34 = 59.
Control (inside, hier, none): s = 1 1 3 3 5. #965 says 2.4.2 prints 0 0 2 2 4 for inside and hier.
"direct" is a diagnostic: no real bench waits on the registers themselves.

Round 1 (17b1bfe): port, assign and direct didn't compile (sims 28174, 28172, 28173: a stringify operator
used outside a macro, our mistake). r965_control (28171) printed 0 0 2 2 4 for all three cases, but its
"none" case shares clock k with waiting cases, so it is no baseline.
r965_control_none is the isolated one, written before its first run: s must be 1 1 3 3 5, on 2.4.2 as well
if #965 needs a waiting process. The predictions above are unchanged.

## Two instances (written before the first run)

r965_twin is ss_mlkem_ni_tb.sv's shape: two engines, two wipe checkers, one block waiting on the four
nets at the checkers' output ports. Both twins get the same soft resets, so by the same argument each
must print the table above, A and B alike: counts 1 2 3 4 6 8 9 10, the same history, sweep 59/59,
0 mismatching cycles against each twin's model, 0 cycles where the twins' counts differ, 0 lockstep errors.
r965_twin_skew is a diagnostic: twin B's soft resets come 7 cycles later, so a value taken from the
wrong instance would show. Each twin must still print the same counts and history and 0 mismatching
cycles; the twins' counts must differ in some cycles.

## Rerun on RyuSim 2.4.3-88c1df4 (2026-12-28, commit 7daa1bf)

2.4.3 doesn't fix #965, so the same results as on 2.4.2 were expected, and that is what came back. Every run's `ran_digest` is `cf7d8f4f…ec631`.

| Case | Sim | Result | Log sha256 |
|---|---|---|---|
| r965_control | 28865 | fails as #965 says: 3 checks, 3 errors | `f68ac12feb5e69339bf5949be0f906c29c0cdc9c27f5b998902fd0f8400e796c` |
| r965_control_none | 28868 | 1 check, 0 errors | `9b36ac7192a83c7134ee343ccfebe0a30ec84a1b9c02b63ad0f9a652d959e427` |
| r965_port | 28867 | 42 checks, 0 errors | `b31cd73c0ee63db25c086154cc2ccb82964272a7573a28370952d784c049c6ef` |
| r965_assign | 28910 | 42 checks, 0 errors | `2203c5358098fb9eaa30e83944846586f68c41e6fbd665d73a9380272f866a57` |
| r965_direct | 28911 | 42 checks, 0 errors | `85ebcd7504858e5cae39cc2ba0ffeb4b6c8227b67d9e3612913999ae1cf710d4` |
| r965_twin | 28912 | 86 checks, 0 errors | `8aa42fefb3c4dabe4b468eac006f676af1ec343027598834991050de7124ab64` |
| r965_twin_skew | 28917 | 86 checks, 0 errors | `062532e9ad09e1f408b34689a0ebbc588ed592a7e61ae3e56fbd395fa29e6436` |
