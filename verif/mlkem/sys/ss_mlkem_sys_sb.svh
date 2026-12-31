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
// The cluster answers in any order (plan 7.D). ss_dma_scoreboard compares words in the order they leave the
// engines, so post_job() keeps each answer by its tag, and write_head(), called at the answer's second word
// and so before any of it is written to memory, queues it for the C2H checks. The KAT scoreboard pairs in
// request order: finished answers wait in done_q until their turn. With may_fault set, a raw job may be answered with
// ST_ENGINE_FAULT instead.
// Raw packets (framing errors) take the same path but skip the KAT scoreboard.
`uvm_analysis_imp_decl(_sreq)
`uvm_analysis_imp_decl(_srsp)
`uvm_analysis_imp_decl(_head)

class ss_mlkem_sys_sb extends ss_dma_scoreboard;
  `uvm_component_utils(ss_mlkem_sys_sb)
  uvm_analysis_imp_sreq #(ss_kat_item, ss_mlkem_sys_sb) sreq_imp;  // requests at the seam
  uvm_analysis_imp_srsp #(ss_kat_item, ss_mlkem_sys_sb) srsp_imp;  // responses at the seam
  uvm_analysis_imp_head #(ss_mlkem_item, ss_mlkem_sys_sb) head_imp; // responses' first two words
  uvm_analysis_port #(ss_kat_item) kat_req_ap, kat_rsp_ap;
  int unsigned  n_posted, n_sreq, n_done;   // jobs posted, seen at the engine, back in host memory
  bit [7:0]     last_status;
  bit           may_fault;
  int unsigned  n_fault, n_overtook;        // ST_ENGINE_FAULT answers; answers that left before an older job's
  typedef bit [63:0] words_t[$];
  protected bit           kat_req_q[$];     // is this job the KAT scoreboard's?
  protected words_t       want[bit [31:0]]; // the answers still to come
  protected bit [31:0]    order_q[$];       // tags of the KAT scoreboard's jobs, in request order
  protected bit [31:0]    age_q[$];         // tags of every job, in request order
  protected ss_mlkem_item done_q[bit [31:0]];
  protected ss_mlkem_item seam_q[$];
  protected bit [63:0]    pkt[$];

  function new(string name, uvm_component parent);
    super.new(name, parent);
    sreq_imp   = new("sreq_imp", this);
    srsp_imp   = new("srsp_imp", this);
    head_imp   = new("head_imp", this);
    kat_req_ap = new("kat_req_ap", this);
    kat_rsp_ap = new("kat_rsp_ap", this);
  endfunction

  // After ss_dma_host::init: the soft reset dropped every job in flight.
  function void jobs_restart();
    n_posted = 0; n_sreq = 0; n_done = 0;
    kat_req_q.delete(); want.delete(); order_q.delete(); age_q.delete(); done_q.delete(); seam_q.delete(); pkt.delete();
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
    bit [31:0] t = rsp[0][63:32];
    chk(!want.exists(t), "SYS_SEAM", $sformatf("tag 'h%08h is posted twice", t));
    want[t] = rsp;
    age_q.push_back(t);
    if (kat) order_q.push_back(t);
    kat_req_q.push_back(kat);
    n_posted++;
  endfunction

  function void write_head(ss_mlkem_item m);
    words_t w;
    chk(want.exists(m.tag), "SYS_SEAM", $sformatf("an answer with tag 'h%08h, which no job waits for", m.tag));
    if (!want.exists(m.tag)) return;
    w = want[m.tag];
    want.delete(m.tag);
    if (age_q[0] != m.tag) n_overtook++;
    foreach (age_q[i]) if (age_q[i] == m.tag) begin
      age_q.delete(i);
      break;
    end
    if (m.status == ssMlkemPkg::ST_ENGINE_FAULT) begin
      chk(may_fault, "SYS_FAULT", $sformatf("tag 'h%08h: ENGINE_FAULT, but no engine was reset", m.tag));
      w = {w[0], 64'(ssMlkemPkg::ST_ENGINE_FAULT)};
      n_fault++;
    end
    foreach (w[i]) begin
      exp_w.push_back(w[i]);
      exp_last.push_back(i == w.size() - 1);
      wc_w.push_back(w[i]);
      wc_last.push_back(i == w.size() - 1);
    end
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
    int unsigned  bad = 0;
    foreach (w[i]) pkt.push_back(w[i]);
    if (!eop) return;
    chk(seam_q.size() != 0, "SYS_SEAM", "an answer in host memory that the engine never sent");
    if (seam_q.size() != 0) begin
      s   = seam_q.pop_front();
      m   = ss_mlkem_decode(pkt, 1'b1);
      chk(m.words.size() == s.words.size(), "SYS_SEAM",
          $sformatf("the answer is %0d words in host memory, %0d at the engine", m.words.size(), s.words.size()));
      for (int i = 0; i < m.words.size() && i < s.words.size(); i++) if (m.words[i] != s.words[i]) bad++;
      chk(bad == 0, "SYS_SEAM", $sformatf("tag 'h%08h: %0d words differ between the engine and host memory", m.tag, bad));
      m.t_rsp_done    = s.t_rsp_done;
      m.rsp_stalls    = s.rsp_stalls;
      m.public_cycles = s.public_cycles;   // set by ss_mlkem_cycle_check when the seam saw it
      last_status     = m.status;
      done_q[m.tag] = m;
      while (order_q.size() != 0 && done_q.exists(order_q[0])) kat_rsp_ap.write(done_q[order_q.pop_front()]);
      n_done++;
    end
    pkt.delete();
  endfunction
endclass
