// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_axi_monitor: turns one AXI4 port back into bursts and publishes each finished one on ap: a read
// at its last R beat, a write at its B. Samples only the interface's registered handshakes at
// negedges. AXI4 rules it relies on (and that ss_axi4_sva checks): W beats come in AW order with no
// interleaving; R beats of one ID come in AR order; B of one ID in AW order.
class ss_axi_monitor extends uvm_monitor;
  `uvm_component_utils(ss_axi_monitor)
  virtual ss_axi_if vif;
  uvm_analysis_port #(ss_axi_item) ap;
  int unsigned n_bursts;

  protected ss_axi_item aw_q[$];     // writes in AW order; data filled as W beats arrive
  protected int unsigned w_burst;    // index into aw_q of the burst the next W beat belongs to
  protected bit [63:0]   w_data[$];  // W beats that arrived before their AW
  protected bit [7:0]    w_strb[$];
  protected bit          w_last[$];
  protected ss_axi_item  ar_q[$];    // reads in AR order

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual ss_axi_if)::get(this, "", "vif", vif))
      `uvm_fatal("NOVIF", "ss_axi_monitor: no 'vif' in uvm_config_db")
  endfunction

  // Hand W beats that are waiting to the oldest write still short of its beats.
  protected function void fill_w();
    while ((w_data.size() > 0) && (w_burst < aw_q.size())) begin
      ss_axi_item it = aw_q[w_burst];
      it.data.push_back(w_data.pop_front());
      it.strb.push_back(w_strb.pop_front());
      if (w_last.pop_front()) begin
        if (it.data.size() != int'(it.len) + 1)
          `uvm_error("AXI_MON", $sformatf("WLAST after %0d beats of %s", it.data.size(), it.convert2string()))
        w_burst++;
      end
    end
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(negedge vif.clk);
      if (vif.rst_n !== 1'b1) begin
        aw_q.delete();
        ar_q.delete();
        w_data.delete();
        w_strb.delete();
        w_last.delete();
        w_burst = 0;
        continue;
      end
      if (vif.aw_fire === 1'b1) begin
        ss_axi_item it = ss_axi_item::type_id::create("aw");
        it.write = 1'b1;
        it.id    = vif.aw_id_q;
        it.addr  = vif.aw_addr_q;
        it.len   = vif.aw_len_q;
        it.burst = vif.aw_burst_q;
        aw_q.push_back(it);
      end
      if (vif.w_fire === 1'b1) begin
        w_data.push_back(vif.w_data_q);
        w_strb.push_back(vif.w_strb_q);
        w_last.push_back(vif.w_last_q);
      end
      fill_w();
      if (vif.b_fire === 1'b1) begin
        int found = -1;
        for (int i = 0; i < w_burst; i++)
          if (aw_q[i].id == vif.b_id_q) begin
            found = i;
            break;
          end
        if (found < 0) begin
          `uvm_error("AXI_MON", $sformatf("B (id %0d) for no complete write", vif.b_id_q))
        end else begin
          ss_axi_item it = aw_q[found];
          it.resp   = vif.b_resp_q;
          it.rsp_id = vif.b_id_q;
          aw_q.delete(found);
          w_burst--;
          n_bursts++;
          ap.write(it);
        end
      end
      if (vif.ar_fire === 1'b1) begin
        ss_axi_item it = ss_axi_item::type_id::create("ar");
        it.write = 1'b0;
        it.id    = vif.ar_id_q;
        it.addr  = vif.ar_addr_q;
        it.len   = vif.ar_len_q;
        it.burst = vif.ar_burst_q;
        ar_q.push_back(it);
      end
      if (vif.r_fire === 1'b1) begin
        int found = -1;
        foreach (ar_q[i])
          if (ar_q[i].id == vif.r_id_q) begin
            found = i;
            break;
          end
        if (found < 0) begin
          `uvm_error("AXI_MON", $sformatf("R beat (id %0d) for no read", vif.r_id_q))
        end else begin
          ss_axi_item it = ar_q[found];
          bit         last;
          it.data.push_back(vif.r_data_q);
          it.rsp_id = vif.r_id_q;
          if ((vif.r_resp_q != 2'b00) && (it.resp == 2'b00)) it.resp = vif.r_resp_q;
          last = (it.data.size() == int'(it.len) + 1);
          if (vif.r_last_q !== last) it.rlast_ok = 1'b0;
          if (last) begin
            ar_q.delete(found);
            n_bursts++;
            ap.write(it);
          end
        end
      end
    end
  endtask
endclass
