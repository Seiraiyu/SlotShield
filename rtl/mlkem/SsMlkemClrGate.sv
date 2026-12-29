// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemClrGate: the engine's two stream controls, held low while its reset is (PR #84, finding 1).
// The soft reset reaches the engine as an asynchronous clear, through rst_e_n_q in SsMlkemTop, but the
// DMA that samples these controls clears synchronously, one cycle earlier. In the cycle rst_e_n_q is
// low the DMA is already running again, so o_tvalid must be low by that cycle's end. Without this gate
// it falls only through the clear pin of the response FIFO's counter, a path that timing analysis
// doesn't follow (it breaks paths at asynchronous pins). A late fall would hand the DMA a beat of the
// dropped answer. i_run is rst_e_n_q itself, so the path through this gate is an ordinary timed one.
// By logic alone the gate is redundant: the counter is zero whenever i_run is low. So a synthesis tool
// may remove it, or fold it into the logic around it, and the attributes forbid both. Libero's
// netlist after place-and-route must show it (ci/README.md, "ss 5.C results").
// Public signals only: handshakes and the reset.
`default_nettype none
(* syn_hier = "hard" *)
module SsMlkemClrGate (
  input  var logic i_run,          // rst_e_n_q: low for the one cycle after i_clr
  input  var logic i_eng_tready,
  output var logic o_tready,
  input  var logic i_eng_tvalid,
  output var logic o_tvalid
);
  (* syn_keep = 1 *) logic tready_g;
  (* syn_keep = 1 *) logic tvalid_g;

  assign tready_g = i_eng_tready && i_run;
  assign tvalid_g = i_eng_tvalid && i_run;
  assign o_tready = tready_g;
  assign o_tvalid = tvalid_g;
endmodule
`default_nettype wire
