// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_tb_defs.svh: check macros for ss_tb_pkg (design 1536). `include it; the
// job lists verif/common in include and sources. Each use counts one check;
// a failure reports "CHECK FAILED <file>:<line>" with $error and counts one error.
`ifndef SS_TB_DEFS_SVH
`define SS_TB_DEFS_SVH

`define SS_CHECK(cond, msg) \
  ss_tb_pkg::check((cond), (msg), `__FILE__, `__LINE__);

`define SS_CHECK_EQ(got, exp, msg) \
  ss_tb_pkg::check(((got) === (exp)), \
    $sformatf("%s: got 'h%0h, expected 'h%0h", (msg), (got), (exp)), `__FILE__, `__LINE__);

`endif
