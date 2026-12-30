// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_model_pkg: the SystemVerilog face of ss_mlkem_prog_dpi.c, the program interpreter as a
// job model (plan 5.B Task 2). A job lists ss_mlkem_prog_dpi.c and ss_mlkem_prog_exec.c in `dpi`,
// beside the golden model's three files. VERIFICATION ONLY.
package ss_mlkem_model_pkg;
  localparam int unsigned SS_MODEL_REQ_BYTES = 3496;   // 8 * REQ_WORDS_DECAPS, the longest request
  localparam int unsigned SS_MODEL_RSP_BYTES = 3600;   // 8 * RSP_WORDS_KEYGEN, the longest response
  typedef bit [8*SS_MODEL_REQ_BYTES-1:0] model_req_t;
  typedef bit [8*SS_MODEL_RSP_BYTES-1:0] model_rsp_t;

  // One job packet (req_bytes long) through the interpreter: returns the response length in bytes.
  import "DPI-C" function int ss_mlkem_model_job(input model_req_t req, input int req_bytes, output model_rsp_t rsp);
  import "DPI-C" function int ss_mlkem_model_faults();
  // Micro-op pc's unit cycles, start to done, and the counters a job of op reports, both for this rho.
  import "DPI-C" function int ss_mlkem_model_unit(input int pc, input bit [255:0] rho);
  import "DPI-C" function int ss_mlkem_model_cycles(input int op, input bit [255:0] rho,
                                                    output int sample_cycles, output int job_cycles);
endpackage
