// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// SsMlkemBuf, VERIFICATION ONLY, NEVER PRODUCT RTL: rtl/mlkem's memory, but a wiped bank is full of random words
// instead of zeros (cluster-junk, plan 7.D). An engine's reset can move a RAM's address so late that a word is
// lost, in a bank that is being wiped or is free (rtl/cluster/README.md, "What a late address can do"). That is
// harmless if no job reads a word of its banks that it didn't write itself. Here every word is lost after every wipe, so a
// job that did would give a wrong answer.
//   a wipe     512 writes of zero to 0, 1, ... 511, which no request and no answer can look like
//   word 0     an input bank's is the header, an output bank's is never sent: also replaced when written
// +junk_live=1 also replaces word 5 whenever it is written. That word is used, so the bench must fail
// (neg-cluster-junk-live): it shows that what is put in here reaches the answers.
// The seed files, 32 deep, are left as they are.
`default_nettype none
module SsMlkemBuf #(
  parameter int unsigned DEPTH = 512,
  parameter int unsigned AW    = 9
) (
  input  var logic          i_clk,
  input  var logic          i_wr_en,
  input  var logic [AW-1:0] i_wr_addr,
  input  var logic [63:0]   i_wr_data_sec,
  input  var logic [AW-1:0] i_rd_addr,
  output var logic [63:0]   o_rd_data_sec
);
  logic [63:0] mem_sec [DEPTH];
  logic [63:0] rd_sec_q;
  logic [63:0] rd2_sec_q;
  int unsigned zeros = 0, fills = 0, live;

  initial if (!$value$plusargs("junk_live=%d", live)) live = 0;

  always @(posedge i_clk) begin
    if (i_wr_en) begin
      mem_sec[i_wr_addr] <= i_wr_data_sec;
      if (DEPTH == 512) begin
        if ((i_wr_addr == 0) || (live != 0 && i_wr_addr == 5)) mem_sec[i_wr_addr] <= {$urandom, $urandom};
        if (i_wr_data_sec != '0) zeros = 0;
        else if (i_wr_addr == 0) zeros = 1;
        else if (32'(i_wr_addr) == zeros) zeros = zeros + 1;
        else zeros = 0;
        if (zeros == DEPTH) begin
          for (int unsigned i = 0; i < DEPTH; i++) mem_sec[i] <= {$urandom, $urandom};
          zeros = 0;
          fills = fills + 1;
          if (fills == 2) $display("JUNK %m: filled again after a job");
        end
      end
    end
    rd_sec_q  <= mem_sec[i_rd_addr];
    rd2_sec_q <= rd_sec_q;
  end

  assign o_rd_data_sec = rd2_sec_q;
endmodule
`default_nettype wire
