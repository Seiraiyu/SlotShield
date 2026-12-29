// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_sys_sb: ss 4's DMA scoreboard, told what the engine must answer. In a loopback the C2H
// stream is the H2C stream; here post_req() queues a job's request words for the H2C checks and
// post_job() queues the program model's answer for the C2H ones, so every wire, status and memory
// check of ss_dma_scoreboard runs unchanged on real jobs. Then:
//   - each answer is put back together from the C2H buffers in host memory (c2h_buf) and compared word
//     for word with what the engine sent at the seam;
//   - that copy, the one a host would read, goes to ss 1's KAT scoreboard. The seam's monitors supply
//     only its cycle stamps, which host memory can't.
// Raw packets (framing errors) take the same path but skip the KAT scoreboard.
`uvm_analysis_imp_decl(_sreq)
`uvm_analysis_imp_decl(_srsp)

class ss_mlkem_sys_sb extends ss_dma_scoreboard;
  `uvm_component_utils(ss_mlkem_sys_sb)
  uvm_analysis_imp_sreq #(ss_kat_item, ss_mlkem_sys_sb) sreq_imp;  // requests at the seam
  uvm_analysis_imp_srsp #(ss_kat_item, ss_mlkem_sys_sb) srsp_imp;  // responses at the seam
  uvm_analysis_port #(ss_kat_item) kat_req_ap, kat_rsp_ap;
  int unsigned  n_posted, n_sreq, n_done;   // jobs posted, seen at the engine, back in host memory
  bit [7:0]     last_status;
  protected bit           kat_req_q[$], kat_rsp_q[$];  // is this job the KAT scoreboard's?
  protected ss_mlkem_item seam_q[$];
  protected bit [63:0]    pkt[$];

  function new(string name, uvm_component parent);
    super.new(name, parent);
    sreq_imp   = new("sreq_imp", this);
    srsp_imp   = new("srsp_imp", this);
    kat_req_ap = new("kat_req_ap", this);
    kat_rsp_ap = new("kat_rsp_ap", this);
  endfunction

  // After ss_dma_host::init: the soft reset dropped every job in flight.
  function void jobs_restart();
    n_posted = 0; n_sreq = 0; n_done = 0;
    kat_req_q.delete(); kat_rsp_q.delete(); seam_q.delete(); pkt.delete();
  endfunction

  // One H2C descriptor of a request: post_h2c without the loopback's expectation.
  function void post_req(longint unsigned addr, int unsigned len, bit eop, const ref bit [63:0] w[$]);
    hq_len.push_back(len);
    hq_eop.push_back(eop);
    wh_addr.push_back(addr);
    wh_len.push_back(len);
    wh_eop.push_back(eop);
    foreach (w[i]) wr_w.push_back(w[i]);
    h_posted++;
  endfunction

  // The whole job: the answer the C2H stream must carry.
  function void post_job(const ref bit [63:0] rsp[$], input bit kat);
    foreach (rsp[i]) begin
      exp_w.push_back(rsp[i]);
      exp_last.push_back(i == rsp.size() - 1);
      wc_w.push_back(rsp[i]);
      wc_last.push_back(i == rsp.size() - 1);
    end
    kat_req_q.push_back(kat);
    kat_rsp_q.push_back(kat);
    n_posted++;
  endfunction

  function void write_sreq(ss_kat_item t);
    n_sreq++;
    if (kat_req_q.size() == 0) chk(1'b0, "SYS_SEAM", "a request reached the engine that nobody posted");
    else if (kat_req_q.pop_front()) kat_req_ap.write(t);
  endfunction

  function void write_srsp(ss_kat_item t);
    ss_mlkem_item m;
    if (!$cast(m, t)) `uvm_fatal("SYS_SEAM", "a response that is not an ss_mlkem_item")
    seam_q.push_back(m);
  endfunction

  protected virtual function void c2h_buf(const ref bit [63:0] w[$], input bit eop);
    ss_mlkem_item s, m;
    bit           kat;
    int unsigned  bad = 0;
    foreach (w[i]) pkt.push_back(w[i]);
    if (!eop) return;
    chk(seam_q.size() != 0 && kat_rsp_q.size() != 0, "SYS_SEAM", "an answer in host memory that the engine never sent");
    if (seam_q.size() != 0 && kat_rsp_q.size() != 0) begin
      s   = seam_q.pop_front();
      kat = kat_rsp_q.pop_front();
      m   = ss_mlkem_decode(pkt, 1'b1);
      chk(m.words.size() == s.words.size(), "SYS_SEAM",
          $sformatf("the answer is %0d words in host memory, %0d at the engine", m.words.size(), s.words.size()));
      for (int i = 0; i < m.words.size() && i < s.words.size(); i++) if (m.words[i] != s.words[i]) bad++;
      chk(bad == 0, "SYS_SEAM", $sformatf("tag 'h%08h: %0d words differ between the engine and host memory", m.tag, bad));
      m.t_rsp_done    = s.t_rsp_done;
      m.rsp_stalls    = s.rsp_stalls;
      m.public_cycles = s.public_cycles;   // set by ss_mlkem_cycle_check when the seam saw it
      last_status     = m.status;
      if (kat) kat_rsp_ap.write(m);
      n_done++;
    end
    pkt.delete();
  endfunction
endclass
