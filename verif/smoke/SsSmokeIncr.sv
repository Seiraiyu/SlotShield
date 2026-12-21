// SsSmokeIncr: a one-stage valid/ready stream that outputs i_data + 1, with
// back-pressure. For the env 1.B UVM smoke test only (design 1536). Not product RTL.
module SsSmokeIncr #(
  parameter int unsigned W = 8
) (
  input  logic         i_clk,
  input  logic         i_rst_n,   // active-low asynchronous reset
  input  logic         i_valid,
  output logic         o_ready,
  input  logic [W-1:0] i_data,
  output logic         o_valid,
  input  logic         i_ready,
  output logic [W-1:0] o_data
);
  // Accept when the output register is empty or is being drained this cycle.
  assign o_ready = !o_valid || i_ready;

  always_ff @(posedge i_clk or negedge i_rst_n) begin
    if (!i_rst_n) begin
      o_valid <= 1'b0;
      o_data  <= '0;
    end else if (o_ready) begin
      o_valid <= i_valid;
      if (i_valid) o_data <= i_data + 1'b1;
    end
  end
endmodule
