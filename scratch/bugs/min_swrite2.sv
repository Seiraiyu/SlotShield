module t;
  function automatic logic [31:0] f(string s); logic [31:0] r; $swrite(r, "%0s", s); return r; endfunction
  function automatic logic [31:0] g(string s); logic [31:0] r; $sformat(r, "%0s", s); return r; endfunction
  function automatic logic [31:0] h(string s); logic [31:0] r; r = 32'(s.atohex()); return r; endfunction
  function automatic void arg(string what, bit eq); $display("%s as a bit argument: === %b", what, eq); endfunction
  logic [31:0] v, w; bit [31:0] bv, bw, bf, bg, bh, bl; int i;
  initial begin
    logic [31:0] l;
    $swrite(v, "%0s", "abcd"); bv = v;
    $swrite(l, "%0s", "abcd"); bl = l;
    w = f("abcd"); bw = w;
    bf = f("abcd"); bg = g("abcd"); bh = h("61626364"); i = f("abcd");
    $display("shown v=%h l=%h f=%h isunknown v=%b f=%b", v, l, f("abcd"), $isunknown(v), $isunknown(f("abcd")));
    $display("to bit: module var %h  local var %h  via logic var %h", bv, bl, bw);
    $display("to bit: function by $swrite %h  by $sformat %h  control %h  to int %h", bf, bg, bh, i);
    arg("function by $swrite", f("abcd") === 32'h61626364); arg("module var", v === 32'h61626364);
    $finish;
  end
endmodule
