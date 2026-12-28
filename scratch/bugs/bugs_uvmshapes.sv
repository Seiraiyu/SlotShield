// Scratch, never merged (ss 2W.B): shapes the vendored uvm-core uses, against RyuSimAlt #930 (a formal or local
// named X_ beside X) and #985 (a 4-state function whose only write to its result is an output argument).
class bu_node; int id; function new(int i); id = i; endfunction endclass
class bu_cont;                                  // uvm_misc.svh:729: field p, formal p_
  bu_node p; int n;
  function new(bu_node p_, int n_); p = p_; n = n_; endfunction
endclass
class bu_map;                                   // uvm_reg_map.svh:1147: foreach key rg_, local rg = rg_
  int info[bu_node];
  int rg = -1;                                  // a field with the same base name
  function int sum(); sum = 0; foreach (info[rg_]) begin bu_node rg = rg_; sum += rg.id; end endfunction
endclass
module bugs_uvmshapes;
  logic [7:0] d = 5;
  task set(input logic [7:0] d_); d = d_; endtask   // #930's own case: right 11, bug 05
  function automatic logic [31:0] s2b(string str); $swrite(s2b, "%0s", str); endfunction   // uvm_globals.svh:360
  function automatic logic [3:0] f(); endfunction   // #985's own case: right xxxx, bug 0000
  initial begin
    static bu_node a = new(7), b = new(9); static bu_cont c = new(a, 3); static bu_map m = new();
    m.info[a] = 1; m.info[b] = 1; set(8'h11);
    $display("PROBE 930 module d=%h (right 11, bug 05)", d);
    $display("PROBE 985 f=%b (right xxxx, bug 0000)", f());
    $display("PROBE uvm class p=%0d n=%0d (right 7 3)", (c.p == null) ? -1 : c.p.id, c.n);
    $display("PROBE uvm foreach sum=%0d (right 16)", m.sum());
    $display("PROBE uvm s2b=%h (right 61626364)", s2b("abcd"));
    ss_tb_pkg::tb_start("bugs_uvmshapes", "probe");
    ss_tb_pkg::check(c.p != null && c.p.id == 7 && c.n == 3, "class formal X_", `__FILE__, `__LINE__);
    ss_tb_pkg::check(m.sum() == 16, "foreach X_", `__FILE__, `__LINE__);
    ss_tb_pkg::check(s2b("abcd") == 32'h61626364, "result by output argument", `__FILE__, `__LINE__);
    ss_tb_pkg::tb_done();
  end
endmodule
