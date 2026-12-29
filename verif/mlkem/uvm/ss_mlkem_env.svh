// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_env: the agent, ss 1's KAT scoreboard and latency check (unchanged), the cycle check, and
// the raw packet FIFOs the error tests read (plan 5.B).
class ss_mlkem_env extends uvm_env;
  `uvm_component_utils(ss_mlkem_env)
  ss_mlkem_agent       agent;
  ss_kat_scoreboard    sb;
  ss_kat_latency_check lat;
  ss_mlkem_cycle_check cyc;
  uvm_tlm_analysis_fifo #(ss_mlkem_item) raw_req_fifo;
  uvm_tlm_analysis_fifo #(ss_mlkem_item) raw_rsp_fifo;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    agent        = ss_mlkem_agent::type_id::create("agent", this);
    sb           = ss_kat_scoreboard::type_id::create("sb", this);
    lat          = ss_kat_latency_check::type_id::create("lat", this);
    cyc          = ss_mlkem_cycle_check::type_id::create("cyc", this);
    raw_req_fifo = new("raw_req_fifo", this);
    raw_rsp_fifo = new("raw_rsp_fifo", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    agent.drv.sent_ap.connect(sb.sent_fifo.analysis_export);
    agent.req_mon.ap.connect(cyc.req_imp);
    agent.rsp_mon.ap.connect(cyc.rsp_imp);
    agent.req_mon.ap.connect(sb.req_fifo.analysis_export);
    agent.rsp_mon.ap.connect(sb.rsp_fifo.analysis_export);
    agent.req_mon.raw_ap.connect(raw_req_fifo.analysis_export);
    agent.rsp_mon.raw_ap.connect(raw_rsp_fifo.analysis_export);
    sb.lat = lat;
  endfunction
endclass
