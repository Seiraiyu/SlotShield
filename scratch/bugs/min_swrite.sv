module t;
  function automatic logic [31:0] f(string s); logic [31:0] r; $swrite(r, "%0s", s); return r; endfunction
  bit [31:0] b; logic [31:0] w;
  initial begin
    b = f("abcd"); w = f("abcd");
    $display("shown %h  bit %h  === %b  logic var %h", f("abcd"), b, f("abcd") === 32'h61626364, w);
    $finish;
  end
endmodule
