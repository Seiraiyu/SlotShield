// Scratch, never merged (ss 2W.B): which rtl kernel route our runs use, and two open RyuSim bugs on our shapes.
// Correct values are IEEE 1800-2017's; "bug" values are what the issue reports for the default (cpp) route.
interface bp_if (input logic clk, input logic rst_n); logic [7:0] a; logic b; endinterface
module bp_uninit (input logic clk, output logic [3:0] o);   // #900's shape: no reset, RHS independent of the target
  always_ff @(posedge clk) o <= 4'd1;
endmodule
module bugs_probe;
  logic clk = 0, rst_n = 0;
  // #948: blocking bit writes to a [0:7] vector. Right 01110000; cpp route 00001110.
  logic [7:0] a = 8'b00001110; logic [0:7] v;
  always_comb begin v[0] = a[0]; v[1] = a[1]; v[2] = a[2]; v[3] = a[3]; v[4] = a[4]; v[5] = a[5]; v[6] = a[6]; v[7] = a[7]; end
  // #900: right xxxx before the first clock; cpp route 0000
  logic [3:0] u_o; bp_uninit u_u (.clk(clk), .o(u_o));
  // our own unreset pipelines
  logic [23:0] mm_r, mm_a = 24'd5, mm_b = 24'd7; logic [7:0] dl_q;
  SsModMul u_mm (.i_clk(clk), .i_a_sec(mm_a[11:0]), .i_b_sec(mm_b[11:0]), .o_r_sec(mm_r[11:0]));
  SsPolyDelay #(.W(8), .N(2)) u_dl (.i_clk(clk), .i_d_sec(8'h5A), .o_q_sec(dl_q));
  // #946: edges of an interface member through a virtual interface, in a process, with busy neighbours
  bp_if bif (.clk(clk), .rst_n(rst_n));
  virtual bp_if vif; int unsigned n_neg = 0, n_pos = 0;
  initial begin vif = bif; forever begin @(negedge vif.clk); n_neg++; end end
  initial begin forever begin @(posedge vif.clk); n_pos++; end end
  initial begin
    $display("PROBE 948 v=%b (right 01110000, cpp route 00001110)", v);
    #1 $display("PROBE 948 v=%b (right 01110000, cpp route 00001110)", v);
    $display("PROBE 900 o=%b (right xxxx, cpp route 0000)", u_o);
    $display("PROBE ours SsModMul=%h SsPolyDelay=%h before any clock (right: x)", mm_r[11:0], dl_q);
    bif.a = 0; bif.b = 0;
    repeat (10) begin #1 bif.b = ~bif.b; bif.a++; #1 clk = 1; #1 bif.b = ~bif.b; rst_n = ~rst_n; #1 clk = 0; end
    #1 $display("PROBE 946 vif.clk posedges=%0d negedges=%0d (right 10 10)", n_pos, n_neg);
    $display("PROBE end SsModMul=%0d (right 35) SsPolyDelay=%h (right 5a)", mm_r[11:0], dl_q);
    ss_tb_pkg::tb_start("bugs_probe", "probe");
    ss_tb_pkg::check(n_pos == 10 && n_neg == 10, "vif.clk edges", `__FILE__, `__LINE__);
    ss_tb_pkg::check(mm_r[11:0] == 35 && dl_q == 8'h5A, "ours after clocks", `__FILE__, `__LINE__);
    ss_tb_pkg::tb_done();
  end
endmodule
