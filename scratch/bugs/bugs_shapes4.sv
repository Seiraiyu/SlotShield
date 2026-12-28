// Scratch, never merged (ss 2W.B): which functions give a wrong 2-state comparison (sim 28611). eq must be 1 and ne 0.
module bugs_shapes4;
  function automatic void b2(input bit eq, input bit ne, input string what); $display("PROBE %-34s eq=%b ne=%b [1 0]", what, eq, ne); endfunction
  function automatic logic [31:0] f_sw(string str); $swrite(f_sw, "%0s", str); endfunction
  function automatic logic [31:0] f_sw0(string str); f_sw0 = 0; $swrite(f_sw0, "%0s", str); endfunction
  function automatic logic [31:0] f_loc(string str); logic [31:0] r; $swrite(r, "%0s", str); return r; endfunction
  function automatic logic [31:0] f_locb(string str); bit [31:0] r; $swrite(r, "%0s", str); return r; endfunction
  function automatic logic [31:0] f_ss(string str); void'($sscanf(str, "%d", f_ss)); endfunction
  function automatic logic [31:0] f_vp(string str); void'($value$plusargs({str, "=%d"}, f_vp)); endfunction
  function automatic void setv(output logic [31:0] o); o = 7; endfunction
  function automatic logic [31:0] f_out(int i); setv(f_out); endfunction
  function automatic logic [31:0] f_asg(int i); f_asg = i + 1; endfunction
  function automatic logic [31:0] f_ret(int i); return i + 1; endfunction
  function automatic string f_str(string s); return {s, "x"}; endfunction
  function automatic string f_strs(string s); $sformat(f_strs, "%sx", s); endfunction
  logic [31:0] w; bit [31:0] b;
  initial begin
    b2(f_sw("abcd") == 32'h61626364, f_sw("abcd") != 32'h61626364, "result by $swrite");
    b2(f_sw0("abcd") == 32'h61626364, f_sw0("abcd") != 32'h61626364, "assigned, then $swrite");
    b2(f_loc("abcd") == 32'h61626364, f_loc("abcd") != 32'h61626364, "logic local by $swrite");
    b2(f_locb("abcd") == 32'h61626364, f_locb("abcd") != 32'h61626364, "bit local by $swrite");
    b2(f_ss("41") == 41, f_ss("41") != 41, "result by $sscanf");
    b2(f_vp("seed") == 1, f_vp("seed") != 1, "result by $value$plusargs (+seed=1)");
    b2(f_out(0) == 7, f_out(0) != 7, "result by our own output argument");
    b2(f_asg(4) == 5, f_asg(4) != 5, "assigned");
    b2(f_ret(4) == 5, f_ret(4) != 5, "return");
    b2(f_str("a") == "ax", f_str("a") != "ax", "string return");
    b2(f_strs("a") == "ax", f_strs("a") != "ax", "string by $sformat");
    b = f_sw("abcd"); $swrite(w, "%0s", "abcd");
    $display("PROBE to a bit variable %h [61626364]; $swrite straight to a variable %h eq=%b [61626364 1]", b, w, w === 32'h61626364);
    ss_tb_pkg::tb_start("bugs_shapes4", "probe"); ss_tb_pkg::check(1, "printed", `__FILE__, `__LINE__); ss_tb_pkg::tb_done();
  end
endmodule
