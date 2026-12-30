// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_cycle_check: every job against the program interpreter (ss_mlkem_model_pkg), and the
// dynamic backstop's layers 1 and 2 (design 1738, "The dynamic backstop"; plan 5.B):
//   - the whole response packet equals the model's, word for word: the header (magic, version, op,
//     tag echo), the status, sample_cycles and job_cycles (the cycle model, exactly), and the outputs;
//   - the last response beat comes in the cycle ss_mlkem_timeline predicts from public data, for every packet,
//     overlapped or not, good or bad;
//   - the model ran with no program fault.
// It also sets the response's public_cycles to that whole predicted latency, so what ss_kat_latency_check
// has left is 0 for every job of every op (SlotShield #20, route A, from values the engine can't touch).
// check_pair() is public: the raw tests call it, once for every packet and in order. After a soft reset,
// call flush().
`uvm_analysis_imp_decl(_mreq)
`uvm_analysis_imp_decl(_mrsp)

class ss_mlkem_cycle_check extends uvm_component;
  `uvm_component_utils(ss_mlkem_cycle_check)
  uvm_analysis_imp_mreq #(ss_kat_item, ss_mlkem_cycle_check) req_imp;
  uvm_analysis_imp_mrsp #(ss_kat_item, ss_mlkem_cycle_check) rsp_imp;
  ss_mlkem_item reqs[$];
  ss_mlkem_timeline line;
  int unsigned  n_checks;
  int unsigned  n_jobs;
  bit           by_tag;    // a cluster (plan 7.D): answers in any order, and no time line, which is one engine's

  function new(string name, uvm_component parent);
    super.new(name, parent);
    req_imp = new("req_imp", this);
    rsp_imp = new("rsp_imp", this);
    line    = new();
    line.flush();
  endfunction

  // A reset dropped every job inside: none of them answers, and the time line starts again.
  function void flush();
    reqs.delete();
    line.flush();
  endfunction

  function void write_mreq(ss_kat_item t);
    ss_mlkem_item m;
    if (!$cast(m, t)) `uvm_fatal("MLKEM_CYCLES", "a request that is not an ss_mlkem_item")
    reqs.push_back(m);
  endfunction

  function void write_mrsp(ss_kat_item t);
    ss_mlkem_item r;
    if (!$cast(r, t)) `uvm_fatal("MLKEM_CYCLES", "a response that is not an ss_mlkem_item")
    one(reqs.size() != 0, "a response arrived with no request outstanding", "MLKEM_CYCLES");
    if (by_tag) begin
      foreach (reqs[i]) if (reqs[i].tag == r.tag) begin
        ss_mlkem_item q = reqs[i];
        reqs.delete(i);
        if (r.status != ssMlkemPkg::ST_ENGINE_FAULT) check_pair(q, r);
        return;
      end
      one(1'b0, $sformatf("a response with tag 'h%08h, which no request has", r.tag));
    end else if (reqs.size() != 0) check_pair(reqs.pop_front(), r);
  endfunction

  protected function void one(bit ok, string what, string id = "MLKEM_CYCLES");
    n_checks++;
    if (!ok) `uvm_error(id, what)
  endfunction

  // Request q and response r, both as seen at the ports.
  function void check_pair(ss_mlkem_item q, ss_mlkem_item r);
    ss_mlkem_model_pkg::model_req_t mq = '0;
    ss_mlkem_model_pkg::model_rsp_t mr;
    int          nb;
    int unsigned nw, bad = 0;
    bit [63:0]   e;
    string       who = $sformatf("job tag 'h%08h op %0d (%0d request words)", q.tag, q.words[0][31:24], q.words.size());
    n_jobs++;
    one(q.words.size() <= ss_mlkem_model_pkg::SS_MODEL_REQ_BYTES / 8, {who, ": too long for the model"});
    for (int i = 0; i < q.words.size() && i < ss_mlkem_model_pkg::SS_MODEL_REQ_BYTES / 8; i++)
      mq[64*i +: 64] = q.words[i];
    nb = ss_mlkem_model_job(mq, 8 * q.words.size(), mr);
    nw = nb / 8;
    one(ss_mlkem_model_faults() == 0, {who, ": the program interpreter saw a fault"});
    one(r.words.size() == nw, $sformatf("%s: %0d response words, the model's %0d", who, r.words.size(), nw));
    for (int unsigned i = 0; i < nw && i < r.words.size(); i++) begin
      e = mr[64*i +: 64];
      if (r.words[i] == e) continue;
      bad++;
      if (bad > 4) continue;
      if (i == 0)
        `uvm_error("MLKEM_HEADER", $sformatf("%s: header word 0 'h%016h, the model's 'h%016h (tag, op, version, magic)",
                                             who, r.words[0], e))
      else if (i == 1)
        `uvm_error("MLKEM_CYCLES", $sformatf("%s: word 1: status 'h%02h sample_cycles %0d job_cycles %0d; the model's 'h%02h %0d %0d",
                                             who, r.words[1][7:0], r.words[1][31:8], r.words[1][63:32], e[7:0], e[31:8], e[63:32]))
      else
        `uvm_error("MLKEM_DATA", $sformatf("%s: output word %0d 'h%016h, the model's 'h%016h", who, i, r.words[i], e))
    end
    one(bad == 0, $sformatf("%s: %0d response words differ from the model's", who, bad), "MLKEM_DATA");
    if (by_tag) begin        // how long a job waits depends on its neighbours: not this check's to judge
      r.public_cycles = r.t_rsp_done - q.t_req_done - r.rsp_stalls;
    end else if (nw >= 2) begin
      longint unsigned want = line.next(q.t_req_done, mr[64 +: 8] >= 8'h80, longint'(mr[64+32 +: 32]), nw, r.rsp_stalls);
      one(r.t_rsp_done == want,
          $sformatf("%s: the last response beat came at cycle %0d, %0d after the request; the time line says %0d", who,
                    r.t_rsp_done, r.t_rsp_done - q.t_req_done, want), "MLKEM_TIMELINE");
      r.public_cycles = want - q.t_req_done - r.rsp_stalls;
    end
  endfunction

  virtual function void check_phase(uvm_phase phase);
    if (reqs.size() != 0)
      `uvm_error("MLKEM_CYCLES", $sformatf("%0d requests never got a response", reqs.size()))
  endfunction
endclass
