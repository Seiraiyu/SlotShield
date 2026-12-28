// Scratch, never merged: the control. Both designs are #965's own (comments of 2026-12-28): a flop on a
// clock made by a flop and taken through an output port must read the new b.
module r965_k (input logic ck, output logic k); initial k = 0; always_ff @(posedge ck) k <= ~k; endmodule
module r965_d (input logic c, input logic k, output logic [7:0] b, output logic [7:0] s);
  initial begin b = 0; s = 0; end
  always_ff @(posedge c) b <= b + 1;
  always_ff @(posedge k) s <= b;
endmodule
module r965_control;
  logic c = 0; wire k; logic [7:0] b = 0, s = 0; wire [7:0] b2, s2, b3, s3; int f = 0, g = 0;
  string h1 = "", h2 = "", h3 = "";
  r965_k u (c, k);
  always_ff @(posedge c) b <= b + 1;
  always_ff @(posedge k) s <= b;
  always @(b) f++;                 // case inside: waits on the register, in its module
  r965_d d2 (c, k, b2, s2);
  always @(d2.b) g++;              // case hier: waits on it hierarchically
  r965_d d3 (c, k, b3, s3);        // case none: nothing waits
  initial begin
    ss_tb_pkg::tb_start("r965_control", "control");
    repeat (5) begin
      #1 c = 1; #1 c = 0;
      h1 = {h1, $sformatf(" %0d", s)}; h2 = {h2, $sformatf(" %0d", s2)}; h3 = {h3, $sformatf(" %0d", s3)};
    end
    $display("R965 inside  s =%s (expected 1 1 3 3 5)", h1);
    $display("R965 hier    s =%s (expected 1 1 3 3 5)", h2);
    $display("R965 none    s =%s (expected 1 1 3 3 5)", h3);
    ss_tb_pkg::check(h1 == " 1 1 3 3 5", "inside", `__FILE__, `__LINE__);
    ss_tb_pkg::check(h2 == " 1 1 3 3 5", "hier", `__FILE__, `__LINE__);
    ss_tb_pkg::check(h3 == " 1 1 3 3 5", "none", `__FILE__, `__LINE__);
    ss_tb_pkg::tb_done();
  end
endmodule
