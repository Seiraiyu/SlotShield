// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_timeline: when must each answer leave? (design 1828; plan 7.B). Jobs overlap, so an answer's time depends
// on the jobs before it. This works it out, to the cycle, from public things only: when each request's last
// beat was taken, each job's op and rho (through the model's job_cycles), whether its packet was bad, and
// the cycles its answer was held back. If the engine's timing depended on a secret, of this job or of the
// one before it, the prediction would be wrong. That is the constant-time claim with overlap, checked on every job.
// The rules are SsMlkemSeq's, SsMlkemBanks' and SsMlkemSend's:
//   first FETCH   F = 1 + max(request in + LAT_FULL, the sequencer idle, the job's output bank wiped)
//   RESPOND       R = F + job_cycles                       (a bad packet: F + 1)
//   idle again    R + LAT_NEXT                             (a bad packet: R + LAT_NEXT_ERR)
//   sender starts S = 1 + max(R + 1, the last answer's last beat + 1)
//   last beat     L = S + LAT_SEND_C + words - 1 + stalls
//   bank wiped    L + LAT_BANK; the two output banks take turns
// Feed it every packet in order; flush() after a reset, which drops every job inside.
class ss_mlkem_timeline;
  longint unsigned idle, last_l;
  longint unsigned bank_free[2];
  bit              b;
  longint unsigned last_f;      // the last job's first FETCH, for the occupancy report

  function void flush();
    idle      = 0;
    last_l    = 0;
    bank_free = '{0, 0};
    b         = 1'b0;
    last_f    = 0;
  endfunction

  protected function longint unsigned max2(longint unsigned x, longint unsigned y);
    return (x > y) ? x : y;
  endfunction

  // The cycle of the last response beat.
  function longint unsigned next(longint unsigned req_done, bit bad, longint unsigned job_cycles, int unsigned words,
                                 longint unsigned stalls);
    longint unsigned f, r, s, l;
    f = 1 + max2(max2(req_done + ssMlkemPkg::LAT_FULL, idle), bank_free[b]);
    r = bad ? f + 1 : f + job_cycles;
    s = 1 + max2(r + 1, last_l + 1);
    l = s + ssMlkemPkg::LAT_SEND_C + words - 1 + stalls;
    idle         = r + (bad ? ssMlkemPkg::LAT_NEXT_ERR : ssMlkemPkg::LAT_NEXT);
    last_l       = l;
    bank_free[b] = l + ssMlkemPkg::LAT_BANK;
    b            = !b;
    last_f       = f;
    return l;
  endfunction
endclass
