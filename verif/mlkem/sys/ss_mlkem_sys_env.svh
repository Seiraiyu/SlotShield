// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_sys_env: ss 4's env (with the job-posting host and scoreboard put in by the factory), two
// passive ss_mlkem_monitors on the streams between the DMA and the engine, and ss 1's KAT scoreboard,
// latency check and 5.B's cycle check.
class ss_mlkem_sys_env extends uvm_env;
  `uvm_component_utils(ss_mlkem_sys_env)
  ss_dma_env           dmae;
  ss_mlkem_sys_sb      sb;       // dmae.sb and dmae.host, by their real types
  ss_mlkem_sys_host    host;
  ss_kat_sequencer     sqr;
  ss_mlkem_sys_driver  drv;
  ss_mlkem_monitor     req_mon, rsp_mon;
  ss_kat_scoreboard    kat_sb;
  ss_kat_latency_check lat;
  ss_mlkem_cycle_check cyc;
  localparam string KINDS[6] = '{"keygen", "encaps", "decaps", "decaps-tampered", "ekcheck", "dkcheck"};

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ss_dma_scoreboard::type_id::set_type_override(ss_mlkem_sys_sb::get_type());
    ss_dma_host::type_id::set_type_override(ss_mlkem_sys_host::get_type());
    dmae    = ss_dma_env::type_id::create("dmae", this);
    sqr     = ss_kat_sequencer::type_id::create("sqr", this);
    drv     = ss_mlkem_sys_driver::type_id::create("drv", this);
    req_mon = ss_mlkem_monitor::type_id::create("req_mon", this);
    rsp_mon = ss_mlkem_monitor::type_id::create("rsp_mon", this);
    rsp_mon.is_rsp   = 1'b1;
    rsp_mon.vif_name = "rsp_vif";
    kat_sb  = ss_kat_scoreboard::type_id::create("kat_sb", this);
    lat     = ss_kat_latency_check::type_id::create("lat", this);
    cyc     = ss_mlkem_cycle_check::type_id::create("cyc", this);
    cyc.by_tag = 1'b1;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    if (!$cast(sb, dmae.sb) || !$cast(host, dmae.host))
      `uvm_fatal("SYS_ENV", "the factory overrides did not take")
    drv.host = host;
    drv.sb   = sb;
    drv.seq_item_port.connect(sqr.seq_item_export);
    drv.sent_ap.connect(kat_sb.sent_fifo.analysis_export);
    req_mon.ap.connect(cyc.req_imp);
    rsp_mon.ap.connect(cyc.rsp_imp);
    req_mon.ap.connect(sb.sreq_imp);
    rsp_mon.ap.connect(sb.srsp_imp);
    rsp_mon.head_ap.connect(sb.head_imp);
    sb.kat_req_ap.connect(kat_sb.req_fifo.analysis_export);
    sb.kat_rsp_ap.connect(kat_sb.rsp_fifo.analysis_export);
    kat_sb.lat = lat;
    // In a cluster a job's wait depends on its neighbours, so equal latencies can't be asked for here: they are
    // printed and not counted as a check. cyc still compares each job's own cycle counts with the model.
    foreach (KINDS[i]) lat.set_policy(KINDS[i], SS_LAT_REPORT_ONLY);
  endfunction
endclass
