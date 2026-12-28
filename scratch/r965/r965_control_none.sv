// Scratch, never merged: the isolated baseline. #965's design with no process waiting on any design
// register or net, alone in its own top (in r965_control the "none" instance shares clock k with waiting cases).
module r965_kn (input logic ck, output logic k); initial k = 0; always_ff @(posedge ck) k <= ~k; endmodule
module r965_dn (input logic c, input logic k, output logic [7:0] b, output logic [7:0] s);
  initial begin b = 0; s = 0; end
  always_ff @(posedge c) b <= b + 1;
  always_ff @(posedge k) s <= b;
endmodule
module r965_control_none;
  logic c = 0; wire k; wire [7:0] b, s; string h = "";
  r965_kn u (c, k);
  r965_dn d (c, k, b, s);
  initial begin
    ss_tb_pkg::tb_start("r965_control_none", "control");
    repeat (5) begin #1 c = 1; #1 c = 0; h = {h, $sformatf(" %0d", s)}; end
    $display("R965 alone   s =%s (expected 1 1 3 3 5)", h);
    ss_tb_pkg::check(h == " 1 1 3 3 5", "alone", `__FILE__, `__LINE__);
    ss_tb_pkg::tb_done();
  end
endmodule
