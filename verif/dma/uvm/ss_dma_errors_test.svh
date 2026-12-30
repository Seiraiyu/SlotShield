// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_dma_errors_test (dma-errors): ss_dma_tb's errors scenario. Every descriptor error on H2C (length
// 0, 12 and 65544; an unaligned address; one at 2^32; a buffer running past 2^32) and on C2H; an
// error response on a fetch, a data read, a data write and a status write. Each must halt its
// channel with the right ERR code and index, clear its enable, and write the status the design
// gives; a soft reset and a clean run follow each. The scoreboard's wire checks are off while a
// fault is injected (the wire then carries what the fault makes it carry) and back on for every
// clean run. Then errors in the middle of a batch read ahead (ss 7.C): every descriptor before the bad
// one finishes, the bad one gets its error, and none after it gets a status.
class ss_dma_errors_test extends ss_dma_base_test;
  `uvm_component_utils(ss_dma_errors_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // n 64-byte jobs posted at once, descriptor k of one channel bad.
  protected task mid(bit c2h, int unsigned k, bit [7:0] code);
    ss_dma_host      h = env.host;
    int unsigned     n = 10;
    bit [31:0]       st, good, exp;
    longint unsigned a;
    int unsigned     len;
    string           who = $sformatf("%s, descriptor %0d of %0d, code %0d", c2h ? "C2H" : "H2C", k, n, code);
    h.init(4, 4, 1'b0);
    if (code == ssDmaPkg::ERR_DATA) env.mem.set_err(ss_dma_host::ERRPG, !c2h, c2h);
    for (int unsigned i = 0; i < n; i++) begin
      for (int unsigned ch = 0; ch < 2; ch++) begin
        a   = (ch ? ss_dma_host::DST : ss_dma_host::SRC) + 64 * i;
        len = 64;
        if ((ch == c2h) && (i == k)) begin
          if (code == ssDmaPkg::ERR_LEN) len = 12;
          else if (code == ssDmaPkg::ERR_ADDR) a = a + 4;
          else a = ss_dma_host::ERRPG;
        end
        h.put_desc(ch[0], i, a, len, ch == 0);
      end
    end
    h.c_tail = n;
    h.h_tail = n;
    h.wr(env.rm.c2h.tail, n);
    h.wr(env.rm.h2c.tail, n);
    h.expect_halt(c2h, code, k, who);
    h.expect_reg(c2h ? env.rm.c2h.head : env.rm.h2c.head, k, {who, ": HEAD stays at it"});
    good = ssDmaPkg::ST_DONE | ssDmaPkg::ST_EOP | 32'd64;
    for (int unsigned i = 0; i < n; i++) begin
      st = h.status(c2h, i);
      if (i < k) exp = good;
      else if (i > k) exp = 32'd0;
      else if (code == ssDmaPkg::ERR_DATA) exp = good | ssDmaPkg::ST_ERR;
      else exp = ssDmaPkg::ST_DONE | ssDmaPkg::ST_ERR | (c2h ? 32'd0 : ssDmaPkg::ST_EOP);
      h.check(st == exp, $sformatf("%s: status %0d is %08h, expected %08h", who, i, st, exp));
    end
    env.mem.clear_err();
    h.init(3, 3);
    h.traffic(4, 8, 512, 2, 64, 512);
  endtask

  virtual task body();
    ss_dma_host      h = env.host;
    bit [31:0]       st;
    int unsigned     ks[4] = '{0, 3, 7, 8};
    int unsigned     bad_len[6] = '{0, 12, 65544, 64, 64, 128};
    longint unsigned bad_addr[6] = '{ss_dma_host::SRC, ss_dma_host::SRC, ss_dma_host::SRC, ss_dma_host::SRC + 4,
                                     64'h1_0000_0000, 64'hFFFF_FFC0};
    bit [7:0]        bad_code[6] = '{ssDmaPkg::ERR_LEN, ssDmaPkg::ERR_LEN, ssDmaPkg::ERR_LEN,
                                     ssDmaPkg::ERR_ADDR, ssDmaPkg::ERR_ADDR, ssDmaPkg::ERR_ADDR};
    env.mem.set_timing(20, 5);
    for (int i = 0; i < 6; i++) begin
      h.init(3, 3, 1'b0);
      if (i == 1) begin
        h.post_packet(64, 1);              // one good descriptor first, so the bad one's index is 1
        h.step(64, 64, 1'b1);
        while (env.sb.h_done != h.h_tail) h.step(64, 64, 1'b0);
      end
      h.put_desc(1'b0, h.h_tail, bad_addr[i], bad_len[i], 1'b1);
      h.h_tail++;
      h.wr(env.rm.h2c.tail, h.h_tail);
      h.expect_halt(1'b0, bad_code[i], h.h_tail - 1, $sformatf("H2C bad descriptor %0d", i));
      st = h.status(1'b0, h.h_tail - 1);
      h.check(st == (ssDmaPkg::ST_DONE | ssDmaPkg::ST_ERR | ssDmaPkg::ST_EOP),
              $sformatf("a bad H2C descriptor's status: DONE, ERR, EOP echoed, 0 bytes (got %08h)", st));
      h.init(3, 3);
      h.traffic(4, 8, 512, 2, 64, 512);
    end
    // A bad C2H descriptor (length 0).
    h.init(3, 3, 1'b0);
    h.put_desc(1'b1, 0, ss_dma_host::DST, 0, 1'b0);
    h.c_tail = 1;
    h.wr(env.rm.c2h.tail, 1);
    h.expect_halt(1'b1, ssDmaPkg::ERR_LEN, 0, "C2H bad descriptor");
    // A C2H buffer that runs past 2^32.
    h.init(3, 3, 1'b0);
    h.put_desc(1'b1, 0, 64'hFFFF_FFC0, 128, 1'b0);
    h.c_tail = 1;
    h.wr(env.rm.c2h.tail, 1);
    h.expect_halt(1'b1, ssDmaPkg::ERR_ADDR, 0, "C2H buffer past 2^32");
    // An error response on an H2C data read: ERR status with EOP, then halt.
    h.init(3, 3, 1'b0);
    env.mem.set_err(ss_dma_host::ERRPG, 1'b1, 1'b0);
    h.put_desc(1'b0, 0, ss_dma_host::ERRPG, 64, 1'b1);
    h.h_tail = 1;
    h.wr(env.rm.h2c.tail, 1);
    h.expect_halt(1'b0, ssDmaPkg::ERR_DATA, 0, "H2C data read error");
    st = h.status(1'b0, 0);
    h.check(st == (ssDmaPkg::ST_DONE | ssDmaPkg::ST_ERR | ssDmaPkg::ST_EOP | 32'd64),
            $sformatf("H2C data read error status (got %08h)", st));
    env.mem.clear_err();
    // An error response on a C2H data write: H2C completes; C2H halts with an ERR status.
    h.init(3, 3, 1'b0);
    env.mem.set_err(ss_dma_host::ERRPG, 1'b0, 1'b1);
    h.post_packet(64, 1);
    h.wr(env.rm.h2c.tail, h.h_tail);
    h.put_desc(1'b1, 0, ss_dma_host::ERRPG, 64, 1'b0);
    h.c_tail = 1;
    h.wr(env.rm.c2h.tail, 1);
    h.expect_halt(1'b1, ssDmaPkg::ERR_DATA, 0, "C2H data write error");
    st = h.status(1'b1, 0);
    h.check(st == (ssDmaPkg::ST_DONE | ssDmaPkg::ST_ERR | ssDmaPkg::ST_EOP | 32'd64),
            $sformatf("C2H data write error status (got %08h)", st));
    env.sb.reap();
    h.check(env.sb.h_done == 1, "H2C finished its packet");
    env.mem.clear_err();
    // An error response on the H2C descriptor fetch: halt, no status write.
    h.init(3, 3, 1'b0);
    h.put_desc(1'b0, 0, ss_dma_host::SRC, 64, 1'b1);
    env.mem.set_err(ss_dma_host::HRING, 1'b1, 1'b0);
    h.h_tail = 1;
    h.wr(env.rm.h2c.tail, 1);
    h.expect_halt(1'b0, ssDmaPkg::ERR_FETCH, 0, "H2C fetch error");
    env.mem.clear_err();
    h.check(h.status(1'b0, 0) == 32'd0, "no status write after a fetch error");
    // An error response on the H2C status write.
    h.init(3, 3, 1'b0);
    h.put_desc(1'b0, 0, ss_dma_host::SRC, 64, 1'b1);
    env.mem.set_err(ss_dma_host::HRING, 1'b0, 1'b1);
    h.h_tail = 1;
    h.wr(env.rm.h2c.tail, 1);
    h.expect_halt(1'b0, ssDmaPkg::ERR_STATUS, 0, "H2C status write error");
    env.mem.clear_err();
    // Errors inside and at the edges of a batch of eight.
    foreach (ks[i]) begin
      for (int c = 0; c < 2; c++) begin
        mid(c[0], ks[i], ssDmaPkg::ERR_LEN);
        mid(c[0], ks[i], ssDmaPkg::ERR_ADDR);
        mid(c[0], ks[i], ssDmaPkg::ERR_DATA);
      end
    end
    // A batch whose read fails, behind 128 good descriptors: the ring's second page. C2H gets a buffer for
    // each of the 128 packets, or the loopback would fill up and H2C would never get that far.
    env.mem.allow(ss_dma_host::HRING + 64'h1000, 4096);
    env.mem.set_ring(1'b0, ss_dma_host::HRING, 8192);
    h.init(8, 7, 1'b0);
    for (int unsigned i = 0; i < 130; i++) h.put_desc(1'b0, i, ss_dma_host::SRC, 64, 1'b1);
    for (int unsigned i = 0; i < 128; i++) h.put_desc(1'b1, i, ss_dma_host::DST + 64 * i, 64, 1'b0);
    h.c_tail = 128;
    h.wr(env.rm.c2h.tail, 128);
    env.mem.set_err(ss_dma_host::HRING + 64'h1000, 1'b1, 1'b0);
    h.h_tail = 130;
    h.wr(env.rm.h2c.tail, 130);
    h.expect_halt(1'b0, ssDmaPkg::ERR_FETCH, 128, "a fetch error behind 128 good descriptors");
    env.mem.clear_err();
    h.check((h.status(1'b0, 127) == (ssDmaPkg::ST_DONE | ssDmaPkg::ST_EOP | 32'd64)) && (h.status(1'b0, 128) == 32'd0),
            "the one before it is done, and it has no status");
    env.mem.set_ring(1'b0, ss_dma_host::HRING, 4096);
    // And a clean run after all of it.
    h.init(3, 3);
    h.traffic(16, 8, 2048, 3, 64, 1024);
  endtask
endclass
