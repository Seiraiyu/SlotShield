// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_apb_probe_tb: plain-SV self-check of the pcie-diag DRI image's register reader (ss 4.C, plan
// 1726 Task 9a): SsApbProbe reading two APB3 targets, its lines and SsPcieStatusLine's lines
// sharing one byte stream through SsLineMux, the stream taken with random back-pressure.
//
// The two targets are models of the AMBA APB3 completer side (setup cycle with PSEL, access cycles
// with PSEL and PENABLE, the transfer ends on the first access cycle with PREADY high, PRDATA and
// PSLVERR valid in that cycle), one with random wait states (port D: PF_DRI, whose PREADY waits on
// the DRI target, DS60001711H Table 3-1) and one with a fixed wait (port P: PF_PCIE's APB).
// Five entries, as on the kit but with made-up values:
//   0 D a constant                    1 D a value alternating between two patterns on every read
//   2 P a constant                    3 P a constant returned with PSLVERR
//   4 D an address whose target never raises PREADY (abandoned after TIMEOUT access cycles)
// A reference model counts every completed transfer per entry as the bus shows it, and when each
// DRI line starts (on the edge SsApbProbe's snap marks) takes the same snapshot the DUT should take. Every
// DRI line is then checked byte for byte; every PCIE line must arrive whole and well-formed.
// +test= picks the scenario (one ci job):
//   sweep  three sweeps of the five entries, interleaved with status lines
`include "ss_tb_defs.svh"

module ss_apb_probe_tb;
  import ss_tb_pkg::*;

  localparam int unsigned N       = 5;
  localparam int unsigned PRINT   = 3000;  // clocks between sweeps (hardware: 100_000_000)
  localparam int unsigned TIMEOUT = 8;     // access cycles           (hardware: 1024)
  localparam logic [N*32-1:0] ADDRS = {32'h0104_8084, 32'h0300_8000, 32'h0300_A068,
                                       32'h0104_103C, 32'h0104_1054};
  localparam logic [N-1:0]    BUSES = 5'b01100;
  localparam logic [31:0] K0 = 32'h0232_2219;
  localparam logic [31:0] K1A = 32'h0040_0F00, K1B = 32'h00C0_0A00;
  localparam logic [31:0] K2 = 32'h0F00_0F00;
  localparam logic [31:0] K3 = 32'h0251_1154;
  localparam int unsigned DRI_LEN = 72, PCIE_LEN = 80, SWEEPS = 3;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  // ── the DUTs ────────────────────────────────────────────────────────────────
  logic [31:0] paddr;
  logic [1:0]  psel;
  logic        penable;
  logic [31:0] prdata [2];
  logic [1:0]  pready;
  logic [1:0]  pslverr;
  logic        a_valid, a_last, a_ready;
  logic [7:0]  a_data;
  logic        s_valid, s_last, s_ready;
  logic [7:0]  s_data;
  logic        m_valid, m_ready;
  logic [7:0]  m_data;
  logic [1:0]  mux_ready;

  SsApbProbe #(.N(N), .ADDRS(ADDRS), .BUSES(BUSES), .PRINT_TICKS(PRINT), .TIMEOUT(TIMEOUT)) u_probe (
    .i_clk(clk), .i_rst_n(rst_n), .o_paddr(paddr), .o_psel(psel), .o_penable(penable),
    .i_prdata(prdata), .i_pready(pready), .i_pslverr(pslverr), .i_d_fault(1'b0),
    .o_valid(a_valid), .o_data(a_data), .o_last(a_last), .i_ready(a_ready)
  );

  // A status-line source with a fast heartbeat, so lines of both kinds compete for the stream.
  SsPcieStatusLine #(.TICK(100), .HEARTBEAT_TICKS(7), .BUILD_ID(32'h0C0FFEE5)) u_status (
    .i_clk(clk), .i_rst_n(rst_n), .i_perst_n(1'b1), .i_txpll_lock(1'b1), .i_pcie_init_done(1'b1),
    .i_ltssm(5'd2), .o_valid(s_valid), .o_data(s_data), .o_last(s_last), .i_ready(s_ready)
  );

  logic [7:0] mux_in [2];
  assign mux_in[0] = s_data;
  assign mux_in[1] = a_data;
  SsLineMux u_mux (
    .i_clk(clk), .i_rst_n(rst_n), .i_valid({a_valid, s_valid}), .i_data(mux_in),
    .i_last({a_last, s_last}), .o_ready(mux_ready), .o_valid(m_valid), .o_data(m_data), .i_ready(m_ready)
  );
  assign s_ready = mux_ready[0];
  assign a_ready = mux_ready[1];

  ss_tb_watchdog #(.MAX_CYCLES(400_000)) u_wd (.i_clk(clk));

  // ── the APB3 targets ──────────────────────────────────────────────────────────
  int unsigned d_wait, d_left;
  bit          k1_phase;        // which pattern entry 1 returns next
  always_comb begin
    for (int b = 0; b < 2; b++) begin
      prdata[b]  = '0;
      pready[b]  = 1'b0;
      pslverr[b] = 1'b0;
    end
    if (psel[0] && penable) begin
      pready[0] = (d_left == 0) && (paddr != 32'h0104_8084);
      case (paddr)
        32'h0104_1054: prdata[0] = K0;
        32'h0104_103C: prdata[0] = k1_phase ? K1B : K1A;
        default:       prdata[0] = 32'hBAD0_BAD0;
      endcase
    end
    if (psel[1] && penable) begin
      pready[1] = (d_left == 0);
      case (paddr)
        32'h0300_A068: prdata[1] = K2;
        32'h0300_8000: begin prdata[1] = K3; pslverr[1] = 1'b1; end
        default:       prdata[1] = 32'hBAD1_BAD1;
      endcase
    end
  end
  // Wait states: counted from the setup cycle (PSEL without PENABLE).
  always_ff @(posedge clk) begin
    if (|psel && !penable) d_left <= psel[0] ? ($urandom % 4) : 1;
    else if (penable && d_left != 0) d_left <= d_left - 1;
    if (psel[0] && penable && pready[0] && paddr == 32'h0104_103C) k1_phase <= ~k1_phase;
  end

  // ── the bus monitor and the reference model ───────────────────────────────────
  function automatic int unsigned entry_of(input logic [31:0] a);
    for (int unsigned k = 0; k < N; k++) if (ADDRS[32 * k +: 32] == a) return k;
    return N;
  endfunction

  logic [31:0] mv [N], mor [N], mand [N];
  logic [2:0]  me [N];
  int unsigned mc [N];
  // what each DRI line should say, in order of the lines' starts
  typedef struct { int unsigned k; logic [31:0] v, o, a; logic [2:0] e; int unsigned c; } snap_t;
  snap_t want_q[$];
  int unsigned next_k = 0, wait_cnt = 0;
  int unsigned n_setup_errors = 0;

  initial for (int k = 0; k < N; k++) begin mv[k] = 0; mor[k] = 0; mand[k] = '1; me[k] = 0; mc[k] = 0; end

  always @(posedge clk) if (rst_n) begin
    automatic int unsigned k = entry_of(paddr);
    automatic bit done = 0, abandoned = 0;
    automatic logic [31:0] d = '0;
    automatic logic [2:0] e = '0;
    // The DUT copies an entry out on the clock edge that starts its line, the edge before valid
    // shows (SsApbProbe's snap). Only that timing comes from inside the DUT; which entry, and what
    // it should hold, is the model's.
    automatic bit snap = u_probe.snap;
    automatic snap_t s;
    // APB3 rules the initiator must keep: exactly one select, a known address, reads only.
    if (|psel) begin
      if (!$onehot(psel) || k == N) n_setup_errors++;
    end
    if (|psel && penable) begin
      automatic int b = psel[1];
      if (pready[b]) begin done = 1; d = prdata[b]; e = {1'b0, 1'b0, pslverr[b]}; wait_cnt = 0; end
      else if (wait_cnt == TIMEOUT) begin done = 1; abandoned = 1; e = 3'b100; wait_cnt = 0; end
      else wait_cnt++;
    end
    if (snap) begin
      s.k = next_k; s.v = mv[next_k]; s.o = mor[next_k]; s.a = mand[next_k]; s.e = me[next_k];
      s.c = (mc[next_k] > 16'hFFFF) ? 16'hFFFF : mc[next_k];
      want_q.push_back(s);
      mor[next_k] = 0; mand[next_k] = '1; me[next_k] = 0; mc[next_k] = 0;
      next_k = (next_k + 1) % N;
    end
    if (done) begin
      me[k] |= e;
      if (!abandoned) begin mv[k] = d; mor[k] |= d; mand[k] &= d; mc[k]++; end
    end
  end

  // ── the stream, taken with random back-pressure ───────────────────────────────
  byte unsigned cur[$];
  string        dri_lines[$];
  int unsigned  n_pcie = 0;
  always @(posedge clk) m_ready <= ($urandom % 3) != 0;
  initial m_ready = 0;

  function automatic string hex(input logic [31:0] v, input int unsigned digits);
    string s = (digits == 8) ? $sformatf("%08x", v) : (digits == 4) ? $sformatf("%04x", v[15:0])
             : (digits == 2) ? $sformatf("%02x", v[7:0]) : $sformatf("%01x", v[3:0]);
    return s.toupper();
  endfunction

  function automatic string want_line(input snap_t s);
    return {"DRI k=", hex(s.k, 2), " b=", BUSES[s.k] ? "P" : "D", " a=", hex(ADDRS[32 * s.k +: 32], 8),
            " v=", hex(s.v, 8), " or=", hex(s.o, 8), " and=", hex(s.a, 8), " e=", hex(32'(s.e), 1),
            " c=", hex(s.c, 4), "\015\n"};
  endfunction

  always @(posedge clk) if (rst_n && m_valid && m_ready) begin
    cur.push_back(m_data);
    if (m_data == 8'h0A) begin
      // automatic: a plain declaration here is static (1800-2017 §6.21), so its initializer would
      // run once and every line would pile onto the last.
      automatic string l = "";
      foreach (cur[j]) l = {l, string'(cur[j])};
      if (l.substr(0, 3) == "DRI ") begin
        `SS_CHECK_EQ(l.len(), DRI_LEN, $sformatf("DRI line %0d length", dri_lines.size()))
        dri_lines.push_back(l);
      end else begin
        `SS_CHECK_EQ(l.len(), PCIE_LEN, $sformatf("PCIE line %0d length", n_pcie))
        `SS_CHECK(l.substr(0, 4) == "PCIE ", $sformatf("a whole PCIE line, not a mix: '%s'", l))
        n_pcie++;
      end
      cur.delete();
    end
  end

  string test;
  initial begin
    if (!$value$plusargs("test=%s", test)) test = "sweep";
    tb_start("ss_apb_probe_tb", test);
    repeat (5) @(negedge clk);
    `SS_CHECK_EQ(psel, 2'b01, "in reset: entry 0's setup is on the bus, port D")
    `SS_CHECK_EQ(penable, 1'b0, "in reset: no access cycle")
    rst_n = 1'b1;
    case (test)
      "sweep": begin
        while (dri_lines.size() < SWEEPS * N) @(negedge clk);
        `SS_CHECK_EQ(n_setup_errors, 0, "APB: one select at a time, only listed addresses")
        `SS_CHECK(n_pcie >= 3, $sformatf("status lines kept flowing between DRI lines (%0d)", n_pcie))
        `SS_CHECK(want_q.size() >= SWEEPS * N, "the model saw every DRI line start")
        foreach (dri_lines[i]) begin
          automatic string w = want_line(want_q[i]);
          `SS_CHECK_EQ(dri_lines[i], w, $sformatf("DRI line %0d", i))
        end
        // What the lines must show, whatever the timing: after the first sweep every entry read
        // more than once, entry 1's or/and the union/intersection of its two patterns, entry 3
        // PSLVERR, entry 4 abandoned with no data.
        for (int i = N; i < SWEEPS * N; i++) begin
          automatic snap_t s = want_q[i];
          case (s.k)
            0: begin `SS_CHECK_EQ(s.v, K0, "entry 0 v") `SS_CHECK_EQ(s.e, 3'd0, "entry 0 e") end
            1: begin `SS_CHECK_EQ(s.o, K1A | K1B, "entry 1 or") `SS_CHECK_EQ(s.a, K1A & K1B, "entry 1 and") end
            2: `SS_CHECK_EQ(s.v, K2, "entry 2 v")
            3: `SS_CHECK_EQ(s.e, 3'd1, "entry 3 PSLVERR")
            4: begin `SS_CHECK_EQ(s.e, 3'd4, "entry 4 abandoned") `SS_CHECK_EQ(s.c, 0, "entry 4 no data") end
          endcase
          if (s.k != 4) `SS_CHECK(s.c >= 2, $sformatf("entry %0d read %0d times since its last line", s.k, s.c))
        end
      end
      default: $fatal(1, "unknown +test=%s", test);
    endcase
    tb_done();
  end
endmodule
