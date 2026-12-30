// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_driver: frames each item into a job packet on the request port (plan 5.B). A KAT item gets
// the next tag and its packet from req_packet; a raw item's words go out as they are. Random tvalid
// gaps (+gap_pct=<n>, default 10) between beats: the latency is measured from the last request beat,
// so gaps never change it. An item with a twin also drives tdata_b, the lockstep twin's data, beat
// for beat with the same handshake (ss_mlkem_ni_tb). soft_reset() pulses clr for one cycle and drops the
// packet on the port, if there is one, as the DMA does.
class ss_mlkem_driver extends uvm_driver #(ss_kat_item);
  `uvm_component_utils(ss_mlkem_driver)
  virtual ss_mlkem_axis_if vif;
  uvm_analysis_port #(ss_kat_item) sent_ap;
  int unsigned gap_pct = 10;
  bit [31:0]   next_tag = 32'h5100_0000;
  bit          sending;       // a packet is on the port
  protected bit drop;         // soft_reset() wants it gone

  function new(string name, uvm_component parent);
    super.new(name, parent);
    sent_ap = new("sent_ap", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual ss_mlkem_axis_if)::get(this, "", "req_vif", vif))
      `uvm_fatal("NOVIF", "ss_mlkem_driver: no 'req_vif' in uvm_config_db")
    void'($value$plusargs("gap_pct=%d", gap_pct));
  endfunction

  virtual task run_phase(uvm_phase phase);
    vif.tvalid  = 1'b0;
    vif.tdata   = '0;
    vif.tdata_b = '0;
    vif.tlast   = 1'b0;
    vif.clr     = 1'b0;
    wait (vif.rst_n === 1'b1);
    @(negedge vif.clk);
    forever begin
      seq_item_port.get_next_item(req);
      send(req);
      seq_item_port.item_done();
    end
  endtask

  protected task send(ss_kat_item it);
    ss_mlkem_item m;
    bit [63:0]    w[$], wb[$];
    if ($cast(m, it) && m.raw) begin
      w  = m.words;
      wb = m.words;
    end else begin
      req_packet(it, next_tag, w);
      wb = w;
      if ($cast(m, it) && m.twin != null) req_packet(m.twin, next_tag, wb);
      next_tag++;
      sent_ap.write(it);
    end
    drop    = 1'b0;
    sending = 1'b1;
    foreach (w[i]) begin
      while (!drop && $urandom_range(99) < gap_pct) begin
        vif.tvalid = 1'b0;
        @(negedge vif.clk);
      end
      if (drop) break;
      vif.tvalid  = 1'b1;
      vif.tdata   = w[i];
      vif.tdata_b = wb[i];
      vif.tlast   = (i == w.size() - 1);
      do @(negedge vif.clk); while (!drop && vif.fire !== 1'b1);
      if (drop) break;
    end
    vif.tvalid = 1'b0;
    vif.tlast  = 1'b0;
    sending    = 1'b0;
  endtask

  // The soft reset (SsDmaTop's o_clr): one cycle, at any time. A packet on the port ends with it: the driver takes
  // tvalid away in the cycle after, when the engine is in reset and takes nothing.
  task soft_reset();
    @(negedge vif.clk);
    vif.clr = 1'b1;
    @(negedge vif.clk);
    drop    = 1'b1;
    vif.clr = 1'b0;
    @(negedge vif.clk);
    while (sending) @(negedge vif.clk);
  endtask
endclass
