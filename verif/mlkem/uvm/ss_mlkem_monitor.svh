// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_mlkem_monitor: turns the packets on one port back into ss_mlkem_items (plan 5.B). is_rsp selects
// the response layout. A packet ends at tlast. A request item gets t_req_done, the cycle its last beat
// was taken; a response item gets t_rsp_done and rsp_stalls, the cycles it was offered and held back
// since the previous response. With raw_mode set (the error tests) every packet goes to raw_ap and the
// KAT scoreboard sees nothing. A reset or soft reset drops a part-seen packet.
class ss_mlkem_monitor extends uvm_monitor;
  `uvm_component_utils(ss_mlkem_monitor)
  virtual ss_mlkem_axis_if vif;
  bit    is_rsp;
  bit    raw_mode;
  string vif_name = "req_vif";
  uvm_analysis_port #(ss_kat_item)   ap;
  uvm_analysis_port #(ss_mlkem_item) raw_ap;
  uvm_analysis_port #(ss_mlkem_item) head_ap;   // the packet's first two words, as soon as they are there (plan 7.D)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap     = new("ap", this);
    raw_ap = new("raw_ap", this);
    head_ap = new("head_ap", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual ss_mlkem_axis_if)::get(this, "", vif_name, vif))
      `uvm_fatal("NOVIF", $sformatf("ss_mlkem_monitor: no '%s' in uvm_config_db", vif_name))
  endfunction

  virtual task run_phase(uvm_phase phase);
    longint unsigned cyc = 0, stalls = 0;
    bit [63:0]       w[$];
    ss_mlkem_item    t;
    forever begin
      @(negedge vif.clk);
      cyc++;
      if (vif.rst_n !== 1'b1 || vif.clr_q === 1'b1) begin
        w.delete();
        stalls = 0;
        continue;
      end
      if (vif.stall === 1'b1) stalls++;
      if (vif.fire === 1'b1) begin
        w.push_back(vif.fire_data);
        if (is_rsp && w.size() == 2) head_ap.write(ss_mlkem_decode(w, 1'b1));
        if (vif.fire_last === 1'b1) begin
          t = ss_mlkem_decode(w, is_rsp);
          if (is_rsp) begin
            t.t_rsp_done = cyc;
            t.rsp_stalls = stalls;
          end else
            t.t_req_done = cyc;
          if (raw_mode) raw_ap.write(t);
          else ap.write(t);
          w.delete();
          stalls = 0;
        end
      end
    end
  endtask
endclass
