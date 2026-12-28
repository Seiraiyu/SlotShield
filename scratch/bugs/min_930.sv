module t;
  class c; int p, q; function new(int p_, int v); p = p_; q = v; endfunction endclass
  initial begin static c x = new(4, 4); $display("p=%0d q=%0d", x.p, x.q); $finish; end
endmodule
