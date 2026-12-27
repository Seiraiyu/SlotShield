// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_cycle_check: every job against the program interpreter (ss_mlkem_model_pkg), and the
// dynamic backstop's layers 1 and 2 (design 1738, "The dynamic backstop"; plan 5.B):
//   - the whole response packet equals the model's, word for word: the header (magic, version, op,
//     tag echo), the status, sample_cycles and job_cycles (the cycle model, exactly), and the outputs;
//   - end to end, the last response beat comes job_cycles + words + LAT_E2E_C cycles after the last
//     request beat, less the cycles the bench held the response back (good jobs);
//   - the model ran with no program fault.
// It also sets the response's public_cycles to the model's sample_cycles, so ss_kat_latency_check
// subtracts SampleNTT's rho-only time (SlotShield #20, route A) from a value the engine can't touch.
// check_pair() is public: the error tests call it on raw packets.
`uvm_analysis_imp_decl(_mreq)
`uvm_analysis_imp_decl(_mrsp)

class ss_mlkem_cycle_check extends uvm_component;
  `uvm_component_utils(ss_mlkem_cycle_check)
  uvm_analysis_imp_mreq #(ss_kat_item, ss_mlkem_cycle_check) req_imp;
  uvm_analysis_imp_mrsp #(ss_kat_item, ss_mlkem_cycle_check) rsp_imp;
  ss_mlkem_item reqs[$];
  int unsigned  n_checks;
  int unsigned  n_jobs;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    req_imp = new("req_imp", this);
    rsp_imp = new("rsp_imp", this);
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
    if (reqs.size() != 0) check_pair(reqs.pop_front(), r);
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
    r.public_cycles = mr[64+8 +: 24];
    if (nw >= 2 && mr[64 +: 8] < 8'h80) begin
      longint unsigned got = r.t_rsp_done - q.t_req_done - r.rsp_stalls;
      longint unsigned want = longint'(mr[64+32 +: 32]) + nw + ssMlkemPkg::LAT_E2E_C;
      one(got == want, $sformatf("%s: end to end %0d cycles, the model's job_cycles + words + %0d = %0d",
                                 who, got, ssMlkemPkg::LAT_E2E_C, want));
    end
  endfunction

  virtual function void check_phase(uvm_phase phase);
    if (reqs.size() != 0)
      `uvm_error("MLKEM_CYCLES", $sformatf("%0d requests never got a response", reqs.size()))
  endfunction
endclass
