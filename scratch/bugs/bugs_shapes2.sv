// Scratch, never merged (ss 2W.B): narrows two results of bugs_uvmshapes (28580). Right values in brackets.
class s2_node; int id; function new(int i); id = i; endfunction endclass
class s2_a; s2_node p; function new(s2_node p_); p = p_; endfunction endclass            // uvm process_container_c's shape
class s2_b; s2_node p; function new(s2_node q); p = q; endfunction endclass              // renamed formal
class s2_c; s2_node p; function new(s2_node p_); this.p = p_; endfunction endclass
class s2_d; int p; task set(input int p_); p = p_; endtask endclass                      // a task, an int
class s2_e; int p; function int get(); int p_ = 4; p = p_; return p; endfunction endclass // a local, not a formal
class s2_f; process p; function new(process p_); p = p_; endfunction endclass            // uvm's exact type
module bugs_shapes2;
  function automatic logic [31:0] s2b(string str); $swrite(s2b, "%0s", str); endfunction  // uvm_string_to_bits's shape
  function automatic logic [31:0] rb(string str); logic [31:0] r; $swrite(r, "%0s", str); return r; endfunction
  function automatic void eat(input logic [31:0] v, output logic [31:0] o); o = v; endfunction
  logic [31:0] w, o;
  initial begin
    static s2_node n = new(7); static s2_a a = new(n); static s2_b b = new(n); static s2_c c = new(n);
    static s2_d d = new(); static s2_e e = new(); static s2_f f; static int g;
    d.set(4); g = e.get(); f = new(process::self());
    $display("PROBE class formal p_: a=%0d [7] renamed b=%0d [7] this.p c=%0d [7]", a.p == null ? -1 : a.p.id, b.p == null ? -1 : b.p.id, c.p == null ? -1 : c.p.id);
    $display("PROBE task int d=%0d [4] local e=%0d [4] process null=%0d [0]", d.p, g, f.p == null);
    w = s2b("abcd"); eat(s2b("abcd"), o);
    $display("PROBE s2b display=%h assign=%h arg=%h eq=%b [61626364 x3, 1]", s2b("abcd"), w, o, s2b("abcd") == 32'h61626364);
    $display("PROBE rb  display=%h eq=%b [61626364, 1]", rb("abcd"), rb("abcd") == 32'h61626364);
    ss_tb_pkg::tb_start("bugs_shapes2", "probe");
    ss_tb_pkg::check(a.p != null && b.p != null && c.p != null && d.p == 4 && g == 4 && f.p != null, "X_ in classes", `__FILE__, `__LINE__);
    ss_tb_pkg::check(w == 32'h61626364 && o == 32'h61626364 && s2b("abcd") == 32'h61626364, "result by output argument", `__FILE__, `__LINE__);
    ss_tb_pkg::tb_done();
  end
endmodule
