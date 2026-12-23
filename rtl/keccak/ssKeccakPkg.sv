// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ssKeccakPkg: the Keccak core's modes and constants (design 1630 "Architecture"; FIPS 202).
// One definition for the RTL, the benches and ss 5/7. The tables are pasted from the output of
// verif/keccak/tools/keccak_consts.py, which derives them from FIPS 202 Algorithms 2, 5 and 6 and
// checks them against NIST's SHAKE128("") before printing. Everything here is public.
`default_nettype none
package ssKeccakPkg;

  // The four FIPS 202 functions FIPS 203 uses. The codes are the SSKH files' mode byte and the golden
  // model's SS_MODE_* (verif/golden/ss_golden_pkg.sv).
  typedef enum logic [1:0] {
    MODE_SHA3_256 = 2'd0,
    MODE_SHA3_512 = 2'd1,
    MODE_SHAKE128 = 2'd2,
    MODE_SHAKE256 = 2'd3
  } mode_e;

  localparam int unsigned ROUNDS = 24;        // Keccak-f[1600]: 12 + 2l rounds, l = 6
  localparam int unsigned PERM_CYCLES = 24;   // SsKeccakF1600: o_done 24 cycles after i_start

  // The rate in 64-bit lanes (FIPS 202 6.1, 6.2): 1600 - 2 * (digest or security bits), over 64.
  function automatic logic [4:0] f_rate_lanes(input mode_e mode);
    case (mode)
      MODE_SHA3_512: return 5'd9;    //  72 bytes
      MODE_SHAKE128: return 5'd21;   // 168 bytes
      default:       return 5'd17;   // 136 bytes: SHA3-256, SHAKE256
    endcase
  endfunction

  // The most rate lanes any mode has (SHAKE128). Lanes MAX_RATE_LANES..24 are capacity: the core never
  // absorbs into them or squeezes them out, so its lane logic covers only lanes 0..20 (design 1630
  // budget finding, build 823).
  localparam int unsigned MAX_RATE_LANES = 21;

  // The first padding byte: the domain bits and pad10*1's first 1, LSB first (FIPS 202 B.2).
  // SHA3: 01 then 1 = 0x06. SHAKE: 1111 then 1 = 0x1F.
  function automatic logic [7:0] f_domain(input mode_e mode);
    case (mode)
      MODE_SHAKE128, MODE_SHAKE256: return 8'h1F;
      default:                      return 8'h06;
    endcase
  endfunction

  // Round constants RC[ir], FIPS 202 Algorithms 5 and 6.
  localparam bit [63:0] RC [24] = '{
    64'h00000000_00000001,  // ir = 0
    64'h00000000_00008082,  // ir = 1
    64'h80000000_0000808A,  // ir = 2
    64'h80000000_80008000,  // ir = 3
    64'h00000000_0000808B,  // ir = 4
    64'h00000000_80000001,  // ir = 5
    64'h80000000_80008081,  // ir = 6
    64'h80000000_00008009,  // ir = 7
    64'h00000000_0000008A,  // ir = 8
    64'h00000000_00000088,  // ir = 9
    64'h00000000_80008009,  // ir = 10
    64'h00000000_8000000A,  // ir = 11
    64'h00000000_8000808B,  // ir = 12
    64'h80000000_0000008B,  // ir = 13
    64'h80000000_00008089,  // ir = 14
    64'h80000000_00008003,  // ir = 15
    64'h80000000_00008002,  // ir = 16
    64'h80000000_00000080,  // ir = 17
    64'h00000000_0000800A,  // ir = 18
    64'h80000000_8000000A,  // ir = 19
    64'h80000000_80008081,  // ir = 20
    64'h80000000_00008080,  // ir = 21
    64'h00000000_80000001,  // ir = 22
    64'h80000000_80008008   // ir = 23
  };

  // rho offsets, FIPS 202 Algorithm 2, by lane x + 5y.
  localparam int unsigned RHO [25] = '{
    0,  1,  62, 28, 27,  // y = 0, x = 0..4
    36, 44, 6,  55, 20,  // y = 1, x = 0..4
    3,  10, 43, 25, 39,  // y = 2, x = 0..4
    41, 45, 15, 21, 8,   // y = 3, x = 0..4
    18, 2,  61, 56, 14   // y = 4, x = 0..4
  };

endpackage
`default_nettype wire
