// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_sys_host: ss 4's host model, posting job packets instead of random ones. The answer's length
// comes from the program model, so step() posts as many C2H buffers as the answers need.
class ss_mlkem_sys_host extends ss_dma_host;
  `uvm_object_utils(ss_mlkem_sys_host)

  function new(string name = "ss_mlkem_sys_host");
    super.new(name);
  endfunction

  // One request over k descriptors of random lengths (k <= free slots), as post_packet splits.
  function void post_job(const ref bit [63:0] w[$], input int unsigned k, input bit kat);
    ss_mlkem_sys_sb s;
    ss_mlkem_model_pkg::model_req_t mq = '0;
    ss_mlkem_model_pkg::model_rsp_t mr;
    bit [63:0]   rsp[$];
    int unsigned left = w.size(), at = 0;
    int          nb;
    if (!$cast(s, sb)) `uvm_fatal("SYS_HOST", "the scoreboard is not an ss_mlkem_sys_sb")
    if (k > left) k = left;
    for (int unsigned i = 0; i < k; i++) begin
      int unsigned     n = (i == k - 1) ? left : urange(1, left - (k - 1 - i));
      longint unsigned a = alloc(1'b0, n * 8);
      bit [63:0]       part[$];
      for (int unsigned j = 0; j < n; j++) begin
        mem.wr64(1'b0, a + 8 * j, w[at + j]);
        part.push_back(w[at + j]);
      end
      put_desc(1'b0, h_tail, a, n * 8, i == k - 1);
      s.post_req(a, n * 8, i == k - 1, part);
      h_tail++;
      at   += n;
      left -= n;
    end
    foreach (w[i]) mq[64*i +: 64] = w[i];
    nb = ss_mlkem_model_job(mq, 8 * w.size(), mr);
    for (int i = 0; i < nb / 8; i++) rsp.push_back(mr[64*i +: 64]);
    s.post_job(rsp, kat);
    tot_bytes += nb;
  endfunction
endclass
