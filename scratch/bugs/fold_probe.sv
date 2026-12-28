// #1013: the shapes our benches use, each called with no variable argument in a place where a folded
// call loses its effects. Prediction: every FOLD line says ok (none of them meets the folding rule).
// #1014: repeat counts of the kinds uvm-core and our benches use, plus the random one (predicted short).
package fold_pkg;
  int unsigned n_checks = 0;
  function automatic void check(bit ok); n_checks++; if (!ok) $error("check"); endfunction
  function automatic bit chk_const(int unsigned a); check(a == 1); return 1'b1; endfunction          // writes a package counter
  function automatic bit has_file(); int fd; fd = $fopen("fold_probe.txt", "r"); if (fd == 0) return 0; $fclose(fd); return 1; endfunction
  function automatic int unsigned kinds(); int unsigned v; if (!$value$plusargs("kinds=%d", v)) v = 99; return v; endfunction
  class holder; int unsigned k; function new(int unsigned k); this.k = k; endfunction endclass
  class single;
    int id;
    static int made = 0;
    static function single get(); static single me; if (me == null) begin me = new; made++; me.id = made; end return me; endfunction
  endclass
  class test;
    holder h;
    int slices[] = '{3, 5};
    protected function int unsigned kinds_arg(); int unsigned v; if (!$value$plusargs("kinds=%d", v)) v = 99; return v; endfunction
    task run(); h = new(kinds_arg()); if (kinds_arg() != 5) $display("FOLD kinds_arg in if BAD"); endtask
    function int hdl(); int k = 0; foreach (slices[j]) repeat (slices[j]) begin k++; end return k; endfunction
  endclass
endpackage
module fold_probe;
  import fold_pkg::*;
  bit [7:0] rx [16];
  function automatic bit [31:0] take(int unsigned off, int unsigned nb);
    take = '0; for (int unsigned i = 0; i < nb; i++) take[8*i +: 8] = rx[off + i];
  endfunction
  function automatic string v(bit ok); return ok ? "ok" : "BAD"; endfunction
  initial begin
    test t; int fd, sum, mx, n, c; int unsigned nb; bit be[$];
    fd = $fopen("fold_probe.txt", "w"); $fdisplay(fd, "x"); $fclose(fd);
    if (has_file()) $display("FOLD fopen in if ok"); else $display("FOLD fopen in if BAD");
    if (kinds() == 5) $display("FOLD plusarg in if ok"); else $display("FOLD plusarg in if BAD %0d", kinds());
    t = new; t.run(); $display("FOLD kinds_arg to new %s %0d", v(t.h.k == 5), t.h.k);
    for (int i = 0; i < 3; i++) if (!chk_const(1)) $display("never");
    c = n_checks; $display("FOLD package counter %s %0d", v(c == 3), c);
    for (int i = 0; i < 16; i++) rx[i] = 8'(i + 1);
    $display("FOLD take const in ?: %s", v(((take(0, 2) == 32'h0201) ? 8'd1 : 8'd0) == 1));
    rx[0] = 8'h55; $display("FOLD take again %s", v(((take(0, 2) == 32'h0255) ? 8'd1 : 8'd0) == 1));
    if (single::get() != null && single::get().id == 1 && single::made == 1) $display("FOLD singleton ok"); else $display("FOLD singleton BAD");
    $display("FOLD repeat slices[j] %s", v(t.hdl() == 8));
    nb = 6; repeat (nb) be.push_back(1'b1); $display("FOLD repeat local %s", v(be.size() == 6));
    for (int k = 0; k < 2; k++) begin
      sum = 0; mx = 0;
      for (int i = 0; i < 4000; i++) begin n = 0; repeat ($urandom_range(k ? 60 : 3, 0)) n++; sum += n; if (n > mx) mx = n; end
      $display("FOLD random repeat 0..%0d mean x1000 %0d max %0d (once-evaluated mean would be %0d)", k ? 60 : 3, sum / 4, mx, k ? 30000 : 1500);
    end
    $finish;
  end
endmodule
