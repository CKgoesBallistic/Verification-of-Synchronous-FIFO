// -----------------------------------------------------------------------
// 1. DESIGN UNDER TEST (DUT)
// -----------------------------------------------------------------------
module fifo (
  input clk, rst, wen, ren,
  input [15:0] din,
  output empty, full,
  output reg [15:0] dout
);
  reg [3:0] wptr, rptr; 
  reg [15:0] fifo [7:0];
  
  // Memory Write
  always @(posedge clk) begin
    if (rst) begin
      wptr <= 0;
    end else if (wen & !full) begin
      fifo[wptr[2:0]] <= din;
      wptr <= wptr + 1;
    end
  end
  
  // Memory Read
  always @(posedge clk) begin
    if (rst) begin
      rptr <= 0;
      dout <= 0;
    end else if (ren & !empty) begin
      dout <= fifo[rptr[2:0]];
      rptr <= rptr + 1;
    end
  end
  
  assign empty = (wptr == rptr);
  assign full  = (wptr[3] != rptr[3]) && (wptr[2:0] == rptr[2:0]);
endmodule
