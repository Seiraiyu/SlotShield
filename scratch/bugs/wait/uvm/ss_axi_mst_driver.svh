// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_axi_mst_driver: drives BAR0 as PF_PCIE's AXI master does, one burst at a time (SsDmaRegs takes
// one write and one read burst at a time), with the plain bench's handshake: AW, then each W beat,
// then B; or AR, then every R beat. Drives at negedges and sees a handshake through the interface's
// *_fire. Fills in the item's response: rsp_id, resp, read data, rlast_ok.
// stalls (off by default) adds 0-3 idle cycles before AW and AR, before every W beat (WVALID low),
// before BREADY and before every R beat (RREADY low between beats), as ss_pcie_resp_tb's bursts
// scenario did for SsPcieAxiResp (plan 4.B Task 4).
class ss_axi_mst_driver extends uvm_driver #(ss_axi_item);
  `uvm_component_utils(ss_axi_mst_driver)
  virtual ss_axi_if vif;
  bit               stalls = 1'b0;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual ss_axi_if)::get(this, "", "vif", vif))
      `uvm_fatal("NOVIF", "ss_axi_mst_driver: no 'vif' in uvm_config_db")
  endfunction

  protected task gap();
    if (stalls) begin longint t0; t0 = $time; repeat ($urandom_range(3, 0)) @(negedge vif.clk); $display("WAIT axi %0d", $time - t0); end
  endtask

  protected task do_write(ss_axi_item it);
    gap();
    vif.awvalid = 1'b1;
    vif.awid    = it.id;
    vif.awaddr  = it.addr;
    vif.awlen   = 8'(it.data.size() - 1);
    vif.awsize  = 3'd3;
    vif.awburst = it.burst;
    do @(negedge vif.clk); while (vif.aw_fire !== 1'b1);
    vif.awvalid = 1'b0;
    foreach (it.data[i]) begin
      if (stalls) begin
        vif.wvalid = 1'b0;
        vif.wlast  = 1'b0;
        gap();
      end
      vif.wvalid = 1'b1;
      vif.wdata  = it.data[i];
      vif.wstrb  = it.strb[i];
      vif.wlast  = (i == it.data.size() - 1);
      do @(negedge vif.clk); while (vif.w_fire !== 1'b1);
    end
    vif.wvalid = 1'b0;
    vif.wlast  = 1'b0;
    gap();
    vif.bready = 1'b1;
    do @(negedge vif.clk); while (vif.b_fire !== 1'b1);
    vif.bready = 1'b0;
    it.rsp_id = vif.b_id_q;
    it.resp   = vif.b_resp_q;
  endtask

  protected task do_read(ss_axi_item it);
    gap();
    vif.arvalid = 1'b1;
    vif.arid    = it.id;
    vif.araddr  = it.addr;
    vif.arlen   = it.len;
    vif.arsize  = 3'd3;
    vif.arburst = it.burst;
    do @(negedge vif.clk); while (vif.ar_fire !== 1'b1);
    vif.arvalid = 1'b0;
    vif.rready  = 1'b1;
    it.data.delete();
    it.resp     = 2'b00;
    it.rlast_ok = 1'b1;
    for (int unsigned i = 0; i <= it.len; i++) begin
      if (stalls) begin
        vif.rready = 1'b0;
        gap();
        vif.rready = 1'b1;
      end
      do @(negedge vif.clk); while (vif.r_fire !== 1'b1);
      it.data.push_back(vif.r_data_q);
      it.rsp_id = vif.r_id_q;
      if ((vif.r_resp_q != 2'b00) && (it.resp == 2'b00)) it.resp = vif.r_resp_q;
      if (vif.r_last_q !== (i == it.len)) it.rlast_ok = 1'b0;
    end
    vif.rready = 1'b0;
  endtask

  virtual task run_phase(uvm_phase phase);
    vif.awvalid = 1'b0;
    vif.wvalid  = 1'b0;
    vif.wlast   = 1'b0;
    vif.bready  = 1'b0;
    vif.arvalid = 1'b0;
    vif.rready  = 1'b0;
    vif.awid    = '0;
    vif.awaddr  = '0;
    vif.awlen   = '0;
    vif.awsize  = 3'd3;
    vif.awburst = 2'b01;
    vif.wdata   = '0;
    vif.wstrb   = '0;
    vif.arid    = '0;
    vif.araddr  = '0;
    vif.arlen   = '0;
    vif.arsize  = 3'd3;
    vif.arburst = 2'b01;
    wait (vif.rst_n === 1'b1);
    @(negedge vif.clk);
    forever begin
      seq_item_port.get_next_item(req);
      if (req.write) do_write(req);
      else do_read(req);
      seq_item_port.item_done();
    end
  endtask
endclass
