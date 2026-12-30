// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_sys_driver: the KAT sequencer's driver, through the rings. feed() turns each item into a job
// in host memory, at most `depth` jobs ahead of the answers, so the engine runs back to back. pump()
// is the only thread that touches BAR0: doorbells, C2H buffers of cmin..cmax bytes, reaping
// (ss_dma_host::step). A test that wants BAR0 to itself calls hold() first and go() after.
class ss_mlkem_sys_driver extends uvm_driver #(ss_kat_item);
  `uvm_component_utils(ss_mlkem_sys_driver)
  uvm_analysis_port #(ss_kat_item) sent_ap;
  ss_mlkem_sys_host host;                 // set by the env
  ss_mlkem_sys_sb   sb;
  int unsigned mink = 1, maxk = 3;        // H2C descriptors per request
  int unsigned depth = 8, cmin = 64, cmax = 4096;
  bit [31:0]   next_tag = 32'h5C00_0000;
  protected bit held = 1'b1, parked, ring;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    sent_ap = new("sent_ap", this);
  endfunction

  function bit idle();
    return !ring && (sb.n_done == sb.n_posted) && (sb.h_done == host.h_tail);
  endfunction

  task hold();
    held = 1'b1;
    host.cycles(1);
    while (!parked) host.cycles(1);
  endtask

  function void go();
    held = 1'b0;
  endfunction

  task wait_idle();
    while (!idle() || !parked) host.cycles(8);
  endtask

  protected function void post(ss_kat_item it);
    ss_mlkem_item m;
    bit [63:0]    w[$];
    int unsigned  k = host.urange(mink, maxk);
    if ($cast(m, it) && m.raw) begin
      w = m.words;
      host.post_job(w, k, 1'b0);
    end else begin
      req_packet(it, next_tag, w);
      next_tag++;
      sent_ap.write(it);
      host.post_job(w, k, 1'b1);
    end
    ring = 1'b1;
  endfunction

  protected task feed();
    forever begin
      seq_item_port.get_next_item(req);
      while (held || (host.h_size() - (host.h_tail - sb.h_done) < maxk) || (sb.n_posted - sb.n_done >= depth))
        host.cycles(1);
      post(req);
      seq_item_port.item_done();
    end
  endtask

  protected task pump();
    forever begin
      if (held || idle()) begin
        parked = 1'b1;
        host.cycles(1);
      end else begin
        bit r = ring;
        parked = 1'b0;
        ring   = 1'b0;
        host.step(cmin, cmax, r);
      end
    end
  endtask

  virtual task run_phase(uvm_phase phase);
    fork
      feed();
      pump();
    join
  endtask
endclass
