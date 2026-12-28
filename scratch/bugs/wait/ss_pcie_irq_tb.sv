// SPDX-FileCopyrightText: 2026 The SlotShield authors
// SPDX-License-Identifier: Apache-2.0
// ss_pcie_irq_tb: plain-SV self-check of SsPcieIrq (ss 6.B, plan Task 7), the path from SsDmaTop's
// o_irq to an MSI through PF_PCIE's bridge, against a model of the bridge.
//
// The model is what Microchip documents (fpga/pcie/CORES.md, "Interrupts"), not their RTL: an APB3
// completer (a setup cycle with PSEL, access cycles with PENABLE until PREADY; PRDATA and PSLVERR
// valid with PREADY) holding BRIDGE_VER (0x3008000, PRODUCT_ID 0x511), IMASK_HOST (0x3008188, RW)
// and ISTATUS_HOST (0x300818C, write 1 to clear); a TL-clock sampler that sets ISTATUS_HOST[24]
// while PCIE_1_INTERRUPT[0] is high; and an MSI counter, one per rising edge of
// |(ISTATUS_HOST & IMASK_HOST). Knobs: random PREADY waits, PSLVERR on every transfer, no PREADY ever.
// Clocks (one time unit = 0.1 ns, integer delays only): the AXI clock is 100 MHz (period 100). The TL
// clock runs in one of three modes: 0 is the kit's, 80 MHz (period 125) until PCIE_INIT_DONE and
// 125 MHz (period 80) after it, as u_tlmux switches; 1 is 80 MHz throughout; 2 is 125 MHz throughout.
// Every TL posedge is at 3 mod 5 time units and every AXI posedge at 0 mod 5, so no two ever
// coincide while their phase keeps sliding: the unrelated ratios the handshake must survive.
// +test= picks the scenario; all runs the four in every TL mode (the pcie-irq job runs all):
//   basic   nothing on the APB before PCIE_INIT_DONE; one BRIDGE_VER read after it; an early
//           i_irq served after that; IMASK_HOST then ISTATUS_HOST written before each pulse;
//           one TL cycle per pulse; one MSI per pulse; o_status
//   random  600 i_irq pulses at random gaps with random waits: each followed within 60 AXI
//           cycles by a pulse that starts after it; one MSI per pulse; never more pulses than i_irqs
//   errors  PSLVERR on every transfer: o_status shows it, pulses still go out, no MSI
//   stuck   no PREADY ever: transfers abandoned after TIMEOUT, o_status shows it, pulses go out
//   all     the four in turn in TL modes 0, 1 and 2, with a reset between each
`include "ss_tb_defs.svh"

module ss_pcie_irq_tb;
  import ss_tb_pkg::*;

  localparam int unsigned TIMEOUT   = 8;
  localparam logic [25:0] A_VER     = 26'h300_8000;
  localparam logic [25:0] A_IMASK   = 26'h300_8188;
  localparam logic [25:0] A_ISTATUS = 26'h300_818C;
  localparam logic [31:0] VER       = 32'h0251_1154;  // BRIDGE_VER as build 912's init data lists it
  localparam logic [31:0] BIT24     = 32'h0100_0000;

  logic clk   = 1'b0;
  logic tl    = 1'b0;
  logic rst_n = 1'b0;
  int unsigned tl_mode = 0;      // see the header
  logic        init_done = 1'b0;
  always #50 clk = ~clk;         // 100 MHz: posedges at 50, 150, 250, ... (0 mod 5)

  // The TL clock's half periods now: 80 MHz is 62 + 63, 125 MHz is 40 + 40
  function automatic bit f_tl_fast();
    return (tl_mode == 2) || ((tl_mode == 0) && init_done);
  endfunction

  initial begin
    #3;                          // first posedge at 3; every period is a multiple of 5
    forever begin
      tl = 1'b1;
      if (f_tl_fast()) #40;
      else #62;
      tl = 1'b0;
      if (f_tl_fast()) #40;
      else #63;
    end
  end

  // ── the DUT ─────────────────────────────────────────────────────────────────────
  logic        irq = 1'b0;
  logic [25:0] paddr;
  logic        psel, penable, pwrite, pready, pslverr, intr;
  logic [31:0] pwdata, prdata;
  logic [7:0]  status;

  SsPcieIrq #(.TIMEOUT(TIMEOUT)) u_dut (
    .i_clk(clk), .i_rst_n(rst_n), .i_init_done(init_done), .i_irq(irq),
    .o_paddr(paddr), .o_psel(psel), .o_penable(penable), .o_pwrite(pwrite), .o_pwdata(pwdata),
    .i_prdata(prdata), .i_pready(pready), .i_pslverr(pslverr),
    .i_tl_clk(tl), .o_interrupt(intr), .o_status(status)
  );

  // ── the bridge model ────────────────────────────────────────────────────────────
  typedef struct {
    bit          w;
    logic [25:0] a;
    logic [31:0] d;
    time         t;
  } xfer_t;

  int unsigned wait_max = 0;     // PREADY after 0..wait_max access cycles
  bit          err_all  = 1'b0;  // PSLVERR on every transfer (writes then don't take)
  bit          stuck    = 1'b0;  // PREADY never
  logic [31:0] imask    = '0;
  logic [31:0] istatus  = '0;
  int unsigned waits_left = 0;
  bit          in_access = 1'b0;
  logic [25:0] a_hold;
  logic        w_hold;
  logic [31:0] d_hold;
  int unsigned n_sel = 0, n_xfer = 0, n_proto = 0;
  xfer_t       log_q[$];

  assign pready  = psel && penable && !stuck && (waits_left == 0);
  assign pslverr = pready && err_all;
  assign prdata  = !(pready && !pwrite) ? 32'h0 :
                   (paddr == A_VER) ? VER : (paddr == A_IMASK) ? imask :
                   (paddr == A_ISTATUS) ? istatus : 32'h0;

  always @(posedge clk) begin
    if (rst_n) begin
      if (psel) n_sel <= n_sel + 1;
      // APB3: PENABLE only with PSEL and after a setup cycle; address, direction and write data
      // held from setup to the end of the transfer.
      if ((penable && !psel) || (psel && penable && !in_access) ||
          (psel && penable && in_access &&
           ((paddr !== a_hold) || (pwrite !== w_hold) || (pwrite && (pwdata !== d_hold)))))
        n_proto <= n_proto + 1;
      if (psel && !penable) begin
        in_access  <= 1'b1;
        a_hold     <= paddr;
        w_hold     <= pwrite;
        d_hold     <= pwdata;
        waits_left <= (wait_max == 0) ? 0 : $urandom_range(wait_max, 0);
      end else if (psel && penable && pready) begin
        in_access <= 1'b0;
        n_xfer    <= n_xfer + 1;
        log_q.push_back('{pwrite, paddr, pwdata, $time});
        if (pwrite && !err_all && (paddr == A_IMASK)) imask <= pwdata;
        if (pwrite && !err_all && (paddr == A_ISTATUS)) istatus <= istatus & ~pwdata;
      end else if (psel && penable) begin
        if (waits_left != 0) waits_left <= waits_left - 1;
      end else begin
        in_access <= 1'b0;       // idle, or a transfer the DUT abandoned
      end
    end
  end

  // The TL side: INTERRUPT[0] sets ISTATUS_HOST[24]; an MSI per rising edge of the masked status.
  int unsigned n_pulse = 0, n_msi = 0, n_wide = 0;
  bit          intr_q = 1'b0;
  bit          line_q = 1'b0;
  time         pulse_t[$];
  always @(posedge tl) begin
    if (rst_n) begin
      intr_q <= intr;
      if (intr) istatus <= istatus | BIT24;
      if (intr && !intr_q) begin
        n_pulse <= n_pulse + 1;
        pulse_t.push_back($time);
      end
      if (intr && intr_q) n_wide <= n_wide + 1;
      line_q <= |(istatus & imask);
      if ((|(istatus & imask)) && !line_q) n_msi <= n_msi + 1;
    end else begin
      intr_q <= 1'b0;
      line_q <= 1'b0;
    end
  end

  // ── stimulus ────────────────────────────────────────────────────────────────────
  time         irq_t[$];
  int unsigned n_irq = 0;

  task automatic pulse_irq();
    @(negedge clk);
    irq = 1'b1;
    irq_t.push_back($time + 50); // the posedge that samples it
    n_irq++;
    @(negedge clk);
    irq = 1'b0;
  endtask

  task automatic reset_dut();
    rst_n = 1'b0;
    init_done = 1'b0;
    irq = 1'b0;
    repeat (3) @(negedge clk);
    wait_max = 0;
    err_all = 1'b0;
    stuck = 1'b0;
    imask = '0;
    istatus = '0;
    waits_left = 0;
    in_access = 1'b0;
    n_sel = 0; n_xfer = 0; n_proto = 0; n_pulse = 0; n_msi = 0; n_wide = 0; n_irq = 0;
    log_q.delete();
    pulse_t.delete();
    irq_t.delete();
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
  endtask

  task automatic t_basic();
    reset_dut();
    repeat (50) @(negedge clk);
    `SS_CHECK_EQ(n_sel, 0, "basic: nothing on the APB before PCIE_INIT_DONE")
    pulse_irq();
    repeat (50) @(negedge clk);
    `SS_CHECK_EQ(n_sel, 0, "basic: an early i_irq waits for PCIE_INIT_DONE")
    `SS_CHECK_EQ(n_pulse, 0, "basic: no pulse before PCIE_INIT_DONE")
    init_done = 1'b1;
    repeat (100) @(negedge clk);
    `SS_CHECK_EQ(log_q.size(), 3, "basic: the BRIDGE_VER read, then the early i_irq's two writes")
    if (log_q.size() == 3) begin
      `SS_CHECK(!log_q[0].w && (log_q[0].a == A_VER), "basic: first BRIDGE_VER is read")
      `SS_CHECK(log_q[1].w && (log_q[1].a == A_IMASK) && (log_q[1].d == BIT24), "basic: then IMASK_HOST = 1 << 24")
      `SS_CHECK(log_q[2].w && (log_q[2].a == A_ISTATUS) && (log_q[2].d == BIT24), "basic: then ISTATUS_HOST[24] cleared")
      `SS_CHECK((pulse_t.size() == 1) && (pulse_t[0] > log_q[2].t), "basic: the pulse comes after the ISTATUS_HOST write")
    end
    `SS_CHECK_EQ(n_pulse, 1, "basic: one pulse")
    `SS_CHECK_EQ(n_msi, 1, "basic: one MSI")
    `SS_CHECK_EQ(status, 8'h19, "basic: o_status: bridge found, IMASK_HOST written, 1 sent")
    for (int i = 0; i < 5; i++) begin
      pulse_irq();
      repeat (80) @(negedge clk);
    end
    `SS_CHECK_EQ(n_pulse, 6, "basic: a pulse for each of 6 i_irqs")
    `SS_CHECK_EQ(n_msi, 6, "basic: an MSI for each: ISTATUS_HOST is cleared before every pulse")
    `SS_CHECK_EQ(n_wide, 0, "basic: every pulse one TL cycle")
    `SS_CHECK_EQ(imask, BIT24, "basic: IMASK_HOST holds INT_REQUEST[0] only")
    `SS_CHECK_EQ(status[7:4], 4'd6, "basic: o_status counts 6 sent")
    `SS_CHECK_EQ(n_proto, 0, "basic: APB3 rules kept")
  endtask

  task automatic t_random();
    int unsigned late = 0, k = 0;
    reset_dut();
    wait_max = 3;
    init_done = 1'b1;
    repeat (40) @(negedge clk);
    for (int i = 0; i < 600; i++) begin
      pulse_irq();
      begin longint t0; t0 = $time; repeat ($urandom_range(60, 0)) @(negedge clk); $display("WAIT irq %0d", $time - t0); end
    end
    repeat (200) @(negedge clk);
    foreach (irq_t[i]) begin
      while ((k < pulse_t.size()) && (pulse_t[k] <= irq_t[i])) k++;
      if ((k == pulse_t.size()) || (pulse_t[k] - irq_t[i] > 6000)) late++;
    end
    `SS_CHECK_EQ(late, 0, $sformatf("random (TL mode %0d): every i_irq followed within 60 AXI cycles by a pulse that starts after it", tl_mode))
    `SS_CHECK((n_pulse > 0) && (n_pulse <= n_irq), $sformatf("random: %0d pulses for %0d i_irqs", n_pulse, n_irq))
    `SS_CHECK_EQ(n_msi, n_pulse, "random: one MSI per pulse")
    `SS_CHECK_EQ(n_wide, 0, "random: every pulse one TL cycle")
    `SS_CHECK_EQ(n_proto, 0, "random: APB3 rules kept with random waits")
    `SS_CHECK_EQ(status[3:0], 4'b1001, "random: bridge found, IMASK_HOST written, no APB error or timeout")
  endtask

  task automatic t_errors();
    reset_dut();
    err_all = 1'b1;
    init_done = 1'b1;
    repeat (40) @(negedge clk);
    `SS_CHECK_EQ(status[2:0], 3'b010, "errors: PSLVERR on the BRIDGE_VER read: not found, error seen")
    pulse_irq();
    repeat (80) @(negedge clk);
    `SS_CHECK_EQ(n_pulse, 1, "errors: the pulse still goes out")
    `SS_CHECK_EQ(n_msi, 0, "errors: no MSI, since IMASK_HOST never took")
    `SS_CHECK_EQ(status[3], 1'b0, "errors: IMASK_HOST not counted as written")
  endtask

  task automatic t_stuck();
    reset_dut();
    stuck = 1'b1;
    init_done = 1'b1;
    repeat (40) @(negedge clk);
    `SS_CHECK_EQ(status[2:0], 3'b100, "stuck: the BRIDGE_VER read timed out")
    pulse_irq();
    repeat (120) @(negedge clk);
    `SS_CHECK_EQ(n_pulse, 1, "stuck: the pulse still goes out after two abandoned writes")
    `SS_CHECK_EQ(n_xfer, 0, "stuck: no transfer finished")
    `SS_CHECK_EQ(status[7:4], 4'd1, "stuck: o_status counts 1 sent")
  endtask

  ss_tb_watchdog #(.MAX_CYCLES(1_000_000)) u_wd (.i_clk(clk));

  string test;
  initial begin
    if (!$value$plusargs("test=%s", test)) test = "all";
    tb_start("ss_pcie_irq_tb", test);
    void'($urandom(tb_seed));
    if (!$value$plusargs("tl_mode=%d", tl_mode)) tl_mode = 0;
    case (test)
      "basic":  t_basic();
      "random": t_random();
      "errors": t_errors();
      "stuck":  t_stuck();
      "all": begin
        for (int m = 0; m < 3; m++) begin
          tl_mode = m;
          $display("ss_pcie_irq_tb: TL mode %0d", m);
          t_basic();
          t_random();
          t_errors();
          t_stuck();
        end
      end
      default: $fatal(1, "unknown +test=%s", test);
    endcase
    tb_done();
  end
endmodule
