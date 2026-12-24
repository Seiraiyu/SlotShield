// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_kat_stub_pkg: SsKatStub's byte framing (plan ss 1.B, decision 6), shared by the
// stub and its UVM agent so the two can't disagree. Stub-only: the card's job
// descriptor is ss 6's.
//   request   op byte (ss_kat_op_e, 1-5), then the op's inputs in FIPS 203 byte order
//   response  the op byte again, then the op's outputs
//     keygen  d z    -> ek dk          encaps   ek m -> c k
//     decaps  dk c   -> k              ekcheck  ek   -> verdict (1 byte, 1 = pass)
//                                      dkcheck  dk   -> verdict
package ss_kat_stub_pkg;
  import ss_golden_pkg::*;

  localparam int unsigned REQ_MAX = SS_DK_BYTES + SS_CT_BYTES;  // 3488, decaps
  localparam int unsigned RSP_MAX = SS_EK_BYTES + SS_DK_BYTES;  // 3584, keygen

  // Payload bytes after the op byte; 0 for an unknown op.
  function automatic int unsigned req_bytes(int unsigned op);
    case (op)
      1: return 2 * SS_SEED_BYTES;
      2: return SS_EK_BYTES + SS_SEED_BYTES;
      3: return SS_DK_BYTES + SS_CT_BYTES;
      4: return SS_EK_BYTES;
      5: return SS_DK_BYTES;
      default: return 0;
    endcase
  endfunction

  function automatic int unsigned rsp_bytes(int unsigned op);
    case (op)
      1: return SS_EK_BYTES + SS_DK_BYTES;
      2: return SS_CT_BYTES + SS_K_BYTES;
      3: return SS_K_BYTES;
      4, 5: return 1;
      default: return 0;
    endcase
  endfunction

  // The stub's fixed compute delay per op, in cycles. Any constants would do; distinct
  // values make the kinds easy to tell apart in a log or a waveform.
  function automatic int unsigned delay_of(int unsigned op);
    case (op)
      1: return 100;
      2: return 120;
      3: return 140;
      4: return 20;
      default: return 30;
    endcase
  endfunction
endpackage
