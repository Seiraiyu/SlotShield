// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsKeccakRound: one Keccak-p[1600] round, Rnd(A, ir) = iota(chi(pi(rho(theta(A)))), ir), FIPS 202
// 3.2 and 3.3, as combinational wires (design 1630 "Datapath and control"). Lane (x, y) is
// bits [64(x + 5y) +: 64] of the state (FIPS 202 B.1: lanes are little-endian, byte j of a lane is
// bits [8j+7:8j]). Bit z of a lane is bit z of its 64-bit word, so FIPS 202's
// "A[x, y, (z - k) mod 64]" is a left rotation by k.
// Every signal carrying state is secret (_sec). The round index is public: it only selects RC.
`default_nettype none
module SsKeccakRound (
  input  var logic [4:0]    i_round,
  input  var logic [1599:0] i_state_sec,
  output var logic [1599:0] o_state_sec
);
  import ssKeccakPkg::*;

  logic [63:0] a_sec [25];   // the input, lane x + 5y
  logic [63:0] c_sec [5];    // theta step 1: C[x], the parity of column x
  logic [63:0] d_sec [5];    // theta step 2: D[x] = C[x - 1] ^ rot(C[x + 1], 1)
  logic [63:0] b_sec [25];   // after theta, rho and pi, lane x + 5y
  logic [63:0] e_sec [25];   // after chi and iota
  logic [63:0] rc;           // RC[ir]: public

  assign rc = RC[i_round];

  generate
    // theta, Algorithm 1 steps 1 and 2.
    for (genvar gx = 0; gx < 5; gx++) begin: l_col
      localparam int unsigned XM = (gx + 4) % 5;   // x - 1 mod 5
      localparam int unsigned XP = (gx + 1) % 5;   // x + 1 mod 5
      assign c_sec[gx] = a_sec[gx] ^ a_sec[gx + 5] ^ a_sec[gx + 10] ^ a_sec[gx + 15] ^ a_sec[gx + 20];
      assign d_sec[gx] = c_sec[XM] ^ {c_sec[XP][62:0], c_sec[XP][63]};
    end

    // theta step 3, rho (Algorithm 2) and pi (Algorithm 3), as wiring. pi: output lane (x, y) is
    // input lane ((x + 3y) mod 5, x). That input lane gets theta's D, then rho's rotation RHO[SRC].
    for (genvar gi = 0; gi < 25; gi++) begin: l_lane
      localparam int unsigned X   = gi % 5;
      localparam int unsigned Y   = gi / 5;
      localparam int unsigned SRC = ((X + 3 * Y) % 5) + 5 * X;
      localparam int unsigned ROT = RHO[SRC];
      logic [63:0]  t_sec;    // theta(A)[SRC]
      logic [127:0] tt_sec;   // two copies: a left rotation by ROT is the 64 bits ending at 127 - ROT
      assign a_sec[gi] = i_state_sec[64 * gi +: 64];
      assign t_sec     = a_sec[SRC] ^ d_sec[SRC % 5];
      assign tt_sec    = {t_sec, t_sec};
      assign b_sec[gi] = tt_sec[127 - ROT -: 64];
    end

    // chi (Algorithm 4): A[x, y] ^ (~A[x + 1, y] & A[x + 2, y]); then iota (Algorithm 6) on lane (0, 0).
    for (genvar gi = 0; gi < 25; gi++) begin: l_chi
      localparam int unsigned X  = gi % 5;
      localparam int unsigned Y  = gi / 5;
      localparam int unsigned N1 = ((X + 1) % 5) + 5 * Y;
      localparam int unsigned N2 = ((X + 2) % 5) + 5 * Y;
      localparam bit          IOTA = (gi == 0);
      assign e_sec[gi] = b_sec[gi] ^ (~b_sec[N1] & b_sec[N2]) ^ (rc & {64{IOTA}});
    end
  endgenerate

  assign o_state_sec = {e_sec[24], e_sec[23], e_sec[22], e_sec[21], e_sec[20],
                        e_sec[19], e_sec[18], e_sec[17], e_sec[16], e_sec[15],
                        e_sec[14], e_sec[13], e_sec[12], e_sec[11], e_sec[10],
                        e_sec[9],  e_sec[8],  e_sec[7],  e_sec[6],  e_sec[5],
                        e_sec[4],  e_sec[3],  e_sec[2],  e_sec[1],  e_sec[0]};
endmodule
`default_nettype wire
