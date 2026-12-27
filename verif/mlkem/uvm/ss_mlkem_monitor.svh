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

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap     = new("ap", this);
    raw_ap = new("raw_ap", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual ss_mlkem_axis_if)::get(this, "", vif_name, vif))
      `uvm_fatal("NOVIF", $sformatf("ss_mlkem_monitor: no '%s' in uvm_config_db", vif_name))
  endfunction

  protected function ss_mlkem_item decode(const ref bit [63:0] w[$]);
    ss_mlkem_item t  = ss_mlkem_item::type_id::create(is_rsp ? "rsp" : "req");
    int unsigned  op = w[0][31:24];
    t.words = w;
    t.op    = ss_kat_op_e'(op);
    t.tag   = w[0][63:32];
    if (!is_rsp) begin
      if (w.size() != req_words_of(op)) return t;   // a framing error: words only
      case (op)
        1: begin t.d  = pull_words(w, 1, 0, 32); t.z = pull_words(w, 1, 32, 32); end
        2: begin t.ek = pull_words(w, 1, 0, SS_EK_BYTES); t.m = pull_words(w, 1, SS_EK_BYTES, 32); end
        3: begin t.dk = pull_words(w, 1, 0, SS_DK_BYTES); t.ct = pull_words(w, 1, SS_DK_BYTES, SS_CT_BYTES); end
        4: t.ek = pull_words(w, 1, 0, SS_EK_BYTES);
        default: t.dk = pull_words(w, 1, 0, SS_DK_BYTES);
      endcase
    end else begin
      if (w.size() < 2) return t;
      t.status        = w[1][7:0];
      t.sample_cycles = w[1][31:8];
      t.job_cycles    = w[1][63:32];
      t.out_ok        = (w[1][7:0] == ssMlkemPkg::ST_OK);
      if (w.size() != rsp_words_of(op)) return t;
      case (op)
        1: begin t.out_ek = pull_words(w, 2, 0, SS_EK_BYTES); t.out_dk = pull_words(w, 2, SS_EK_BYTES, SS_DK_BYTES); end
        2: begin t.out_ct = pull_words(w, 2, 0, SS_CT_BYTES); t.out_k = pull_words(w, 2, SS_CT_BYTES, SS_K_BYTES); end
        3: t.out_k = pull_words(w, 2, 0, SS_K_BYTES);
        default: ;
      endcase
    end
    return t;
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
        if (vif.fire_last === 1'b1) begin
          t = decode(w);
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
