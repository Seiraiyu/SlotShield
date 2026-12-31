// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_regs_test (dma-regs): the register map through the model's frontdoor. First uvm_reg's
// built-in reset and bit-bash sequences, straight after reset with both channels off, minus the
// registers decision 19 lists; then every rule the fields can't express, as ss_dma_tb's regs
// scenario checks them: strobes, aliasing, read-only and unmapped words, IRQ_EN/IRQ_PEND (v3), RING_BASE and RING_LOG2
// drops, writes dropped while enabled, TAIL as a doorbell, a halt, soft reset, INCR and FIXED bursts,
// and the bursts again with the BAR0 master stalling (ss_pcie_resp_tb's checks; plan 4.B Task 4).
class ss_dma_regs_test extends ss_dma_base_test;
  `uvm_component_utils(ss_dma_regs_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // One raw burst, its ID echo, OKAY response and RLAST checked.
  protected task burst(bit write, bit [31:0] addr, bit [1:0] kind, bit [7:0] len, bit [63:0] d[$],
                       bit [7:0] s[$], output bit [63:0] q[$]);
    ss_axi_burst_seq b = ss_axi_burst_seq::type_id::create("b");
    b.write = write;
    b.addr  = addr;
    b.burst = kind;
    b.len   = len;
    b.data  = d;
    b.strb  = s;
    b.start(env.bar.sqr);
    ss_check(b.it.rsp_id == b.it.id, $sformatf("BAR0 burst at %08h: ID echoes", addr));
    ss_check(b.it.resp == 2'b00, $sformatf("BAR0 burst at %08h: OKAY", addr));
    ss_check(b.it.rlast_ok, $sformatf("BAR0 burst at %08h: RLAST on the last beat only", addr));
    q = b.it.data;
  endtask

  protected task raw_rd(bit [31:0] addr, output bit [63:0] v);
    bit [63:0] d[$], q[$];
    bit [7:0]  s[$];
    burst(1'b0, addr, 2'b01, 8'd0, d, s, q);
    v = q[0];
  endtask

  protected task raw_wr(bit [31:0] addr, bit [63:0] v);
    bit [63:0] d[$], q[$];
    bit [7:0]  s[$];
    d.push_back(v);
    s.push_back(8'hFF);
    burst(1'b1, addr, 2'b01, 8'd0, d, s, q);
  endtask

  virtual task body();
    ss_dma_host          h = env.host;
    ss_dma_reg_block     rm = env.rm;
    uvm_reg_hw_reset_seq rs;
    uvm_reg_bit_bash_seq bb;
    uvm_report_server    srv = uvm_report_server::get_server();
    int unsigned         e0 = srv.get_severity_count(UVM_ERROR);
    uvm_reg_data_t       v, v2;
    bit [63:0]           d[$], q[$];
    bit [7:0]            s[$];
    rs = uvm_reg_hw_reset_seq::type_id::create("rs");
    rs.model = rm;
    rs.start(null);
    ss_check(srv.get_severity_count(UVM_ERROR) == e0, "uvm_reg_hw_reset_seq: every reset value");
    bb = uvm_reg_bit_bash_seq::type_id::create("bb");
    bb.model = rm;
    bb.start(null);
    ss_check(srv.get_severity_count(UVM_ERROR) == e0, "uvm_reg_bit_bash_seq: every bit of every bashed register");
    // Strobes (the bit-bash writes whole words), through a raw burst: a register write has no strobes.
    h.wr(rm.scratch, 64'h0123_4567_89AB_CDEF);
    h.expect_reg(rm.scratch, 64'h0123_4567_89AB_CDEF, "SCRATCH full write");
    d.push_back(64'hFFFF_FFFF_FFFF_FFFF); s.push_back(8'h0F);
    burst(1'b1, 32'h008, 2'b01, 8'd0, d, s, q);
    h.expect_reg(rm.scratch, 64'h0123_4567_FFFF_FFFF, "SCRATCH honours byte strobes");
    d.delete(); s.delete();
    // Aliasing: only address bits [11:3] decode.
    raw_rd(32'h0000_1008, v);
    ss_check(v == 64'h0123_4567_FFFF_FFFF, "the 4 KiB window aliases (0x1008 is SCRATCH)");
    raw_rd(32'hFFFF_F008, v);
    ss_check(v == 64'h0123_4567_FFFF_FFFF, "the 4 KiB window aliases (0xFFFFF008)");
    // Read-only and unmapped.
    raw_wr(32'h000, 64'd0);
    h.expect_reg(rm.id, ssDmaPkg::ID_VALUE, "ID is read-only");
    raw_wr(32'h118, 64'd5);
    h.expect_reg(rm.h2c.head, 0, "HEAD is read-only");
    raw_wr(32'h0F8, 64'hDEAD);
    raw_rd(32'h0F8, v);
    ss_check(v == 64'd0, "an unmapped offset reads 0 and drops writes");
    // v3 (ss 6.B): IRQ_EN keeps bits [1:0]; IRQ_PEND can't be set by a write. dma-irq covers the rest.
    raw_wr(32'h038, 64'hFFFF_FFFF_FFFF_FFFF);
    raw_rd(32'h038, v);
    ss_check(v == 64'h3, "IRQ_EN (0x038) keeps bits [1:0]");
    raw_wr(32'h038, 64'h0);
    raw_wr(32'h040, 64'hFFFF_FFFF_FFFF_FFFF);
    raw_rd(32'h040, v);
    ss_check(v == 64'h0, "IRQ_PEND (0x040) is not set by a write");
    // ss 7.D: ENG_RESET pulses each bit written as 1 for one cycle and reads 0. ENG_EN keeps to the engines
    // there are (six in ss_dma_twin) and honours the strobe.
    raw_wr(32'h318, 64'hFFFF_FFFF_FFFF_FF05);
    raw_wr(32'h318, 64'h0000_0000_0000_0004);
    raw_rd(32'h318, v);
    ss_check(v == 64'd0, "ENG_RESET (0x318) reads 0");
    for (int unsigned k = 0; k < 8; k++)
      ss_check(env.mem.eng_rst_count(k) == ((k == 0) ? 1 : ((k == 2) ? 2 : 0)),
               $sformatf("ENG_RESET bit %0d: %0d cycles high", k, env.mem.eng_rst_count(k)));
    raw_wr(32'h308, 64'hFFFF_FFFF_FFFF_FFD5);
    raw_rd(32'h308, v);
    ss_check(v == 64'h15, "ENG_EN (0x308) shows the image's engines only");
    // RING_BASE and RING_LOG2 rules.
    h.wr(rm.h2c.base, 64'h0000_0012_3456_7ABC);
    h.expect_reg(rm.h2c.base, 0, "RING_BASE with bits above the DMA address width is dropped");
    h.wr(rm.h2c.base, 64'h1000_0ABC);
    h.expect_reg(rm.h2c.base, 64'h1000_0000, "RING_BASE's low 12 bits read 0");
    h.wr(rm.h2c.log2, 0);
    h.expect_reg(rm.h2c.log2, 1, "RING_LOG2 = 0 is dropped");
    h.wr(rm.h2c.log2, 13);
    h.expect_reg(rm.h2c.log2, 1, "RING_LOG2 = 13 is dropped");
    h.wr(rm.h2c.log2, 12);
    h.expect_reg(rm.h2c.log2, 12, "RING_LOG2 = 12 is taken");
    h.wr(rm.h2c.log2, 3);
    h.wr(rm.ctrl, 64'h1);
    h.expect_reg(rm.ctrl, 64'h1, "CTRL H2C enable");
    h.wr(rm.h2c.base, 64'h1000_2000);
    h.expect_reg(rm.h2c.base, 64'h1000_0000, "RING_BASE write while enabled is dropped");
    h.wr(rm.h2c.log2, 5);
    h.expect_reg(rm.h2c.log2, 3, "RING_LOG2 write while enabled is dropped");
    // TAIL is the doorbell: taken while enabled. Slot 0 is all zero, so H2C halts on ERR_LEN. That's
    // a fault on purpose, with no packet posted, so the scoreboard's wire checks are off for it.
    env.sb.wire_on = 1'b0;
    for (int unsigned i = 0; i < 4; i++) h.mem_wr(ss_dma_host::HRING + 8 * i, 64'd0);
    h.h_log2 = 3;
    h.wr(rm.h2c.tail, 1);
    h.expect_reg(rm.h2c.tail, 1, "TAIL write while enabled is taken");
    h.expect_halt(1'b0, ssDmaPkg::ERR_LEN, 0, "zeroed descriptor");
    h.soft_reset();
    h.expect_reg(rm.h2c.base, 64'h1000_0000, "soft reset keeps RING_BASE");
    h.expect_reg(rm.h2c.log2, 3, "soft reset keeps RING_LOG2");
    h.expect_reg(rm.eng_en, 6'h15, "soft reset keeps ENG_EN");
    // Bursts: INCR read of 4 words, FIXED read of SCRATCH, INCR write over SCRATCH and LINK.
    burst(1'b0, 32'h000, 2'b01, 8'd3, d, s, q);
    ss_check(q[0] == ssDmaPkg::ID_VALUE, "INCR read beat 0: ID");
    ss_check(q[1] == 64'h0123_4567_FFFF_FFFF, "INCR read beat 1: SCRATCH");
    ss_check(q[2] == 64'h11, "INCR read beat 2: LINK");
    ss_check(q[3] == 64'd0, "INCR read beat 3: unmapped");
    burst(1'b0, 32'h008, 2'b00, 8'd2, d, s, q);
    ss_check((q[0] == q[1]) && (q[1] == q[2]) && (q[0] == 64'h0123_4567_FFFF_FFFF), "FIXED read repeats SCRATCH");
    d.push_back(64'hAAAA_5555_AAAA_5555); s.push_back(8'hFF);
    d.push_back(64'h1F);                  s.push_back(8'hFF);
    burst(1'b1, 32'h008, 2'b01, 8'd0, d, s, q);
    h.expect_reg(rm.scratch, 64'hAAAA_5555_AAAA_5555, "INCR write beat 0 to SCRATCH");
    h.expect_reg(rm.link, 64'h11, "INCR write beat 1 to LINK is dropped");
    h.rd(rm.cycles, v);
    h.rd(rm.cycles, v2);
    ss_check(v2 > v, "CYCLES counts");
    // The same bursts with the master stalling: 0-3 idle cycles before each address, W beat, B and
    // R beat (ss_axi_mst_driver.stalls). These are ss_pcie_resp_tb's bursts checks, which retired
    // with SsPcieAxiResp (plan 4.B Task 4).
    env.bar.drv.stalls = 1'b1;
    d.delete(); s.delete();
    d.push_back(64'h1111); s.push_back(8'hFF);
    d.push_back(64'h2222); s.push_back(8'hFF);
    d.push_back(64'h3333); s.push_back(8'hFF);
    burst(1'b1, 32'h000, 2'b01, 8'd0, d, s, q);
    d.delete(); s.delete();
    burst(1'b0, 32'h000, 2'b01, 8'd3, d, s, q);
    ss_check(q[0] == ssDmaPkg::ID_VALUE, "stalled INCR read beat 0: ID, read-only");
    ss_check(q[1] == 64'h2222, "stalled INCR read beat 1: SCRATCH took the write burst's beat 1");
    ss_check(q[2] == 64'h11, "stalled INCR read beat 2: LINK, read-only");
    ss_check(q[3] == 64'd0, "stalled INCR read beat 3: unmapped");
    burst(1'b0, 32'h008, 2'b00, 8'd2, d, s, q);
    ss_check((q[0] == 64'h2222) && (q[1] == 64'h2222) && (q[2] == 64'h2222),
             "stalled FIXED read repeats SCRATCH");
    for (int k = 0; k < 20; k++) begin
      bit [63:0] r = {$urandom, $urandom};
      raw_wr(32'h008, r);
      raw_rd(32'h008, v);
      ss_check(v == r, $sformatf("stalled SCRATCH round trip %0d", k));
    end
    env.bar.drv.stalls = 1'b0;
  endtask
endclass
