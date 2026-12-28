// Scratch, never merged (ss 2W.B): sim 28580 failed check(s2b("abcd") == 32'h61626364, ...) although the value displays right.
// All must print 1.
package s3_pkg; int bad = 0;
  function automatic void ck(input logic ok, input string what); $display("PROBE %-26s ok=%b [1]", what, ok); if (ok !== 1'b1) bad++; endfunction
  function automatic void cb(input bit ok, input string what); $display("PROBE %-26s ok=%b [1]", what, ok); if (ok !== 1'b1) bad++; endfunction
endpackage
module bugs_shapes3;
  import s3_pkg::*;
  function automatic logic [31:0] s2b(string str); $swrite(s2b, "%0s", str); endfunction
  function automatic logic [31:0] sfm(string str); $sformat(sfm, "%0s", str); endfunction
  function automatic logic [31:0] rb(string str); logic [31:0] r; $swrite(r, "%0s", str); return r; endfunction
  function automatic logic [31:0] asg(int i); asg = i + 1; endfunction
  function automatic logic [31:0] ret(int i); return i + 1; endfunction
  function automatic bit [31:0] two(string str); $swrite(two, "%0s", str); endfunction
  logic [31:0] w; logic e;
  initial begin
    ck(s2b("abcd") == 32'h61626364, "s2b lone, logic formal");
    cb(s2b("abcd") == 32'h61626364, "s2b lone, bit formal");
    ck(s2b("abcd") === 32'h61626364, "s2b lone ===");
    ck((s2b("abcd") == 32'h61626364) && 1'b1, "s2b with &&");
    e = s2b("abcd") == 32'h61626364; ck(e, "s2b compare to variable");
    if (s2b("abcd") == 32'h61626364) ck(1, "s2b in if"); else ck(0, "s2b in if");
    ck(sfm("abcd") == 32'h61626364, "sformat lone");
    ck(rb("abcd") == 32'h61626364, "local then return, lone");
    ck(two("abcd") == 32'h61626364, "2-state result, lone");
    ck(asg(4) == 5, "assigned result, lone");
    ck(ret(4) == 5, "return, lone");
    w = s2b("abcd"); ck(w == 32'h61626364, "through a variable");
    ss_tb_pkg::tb_start("bugs_shapes3", "probe");
    ss_tb_pkg::check(s2b("abcd") == 32'h61626364, "28580's own line", `__FILE__, `__LINE__);
    ss_tb_pkg::check(bad == 0, "the cases above", `__FILE__, `__LINE__);
    ss_tb_pkg::tb_done();
  end
endmodule
