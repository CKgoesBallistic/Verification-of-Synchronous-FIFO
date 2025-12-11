
// -----------------------------------------------------------------------
// 2. INTERFACE
// -----------------------------------------------------------------------
interface fifo_if(input logic clk, input logic rst);
  logic wen, ren;
  logic [15:0] din;
  logic empty, full;
  logic [15:0] dout;
  
  // DRIVER Clocking Block: Drives signals
  clocking cb @(posedge clk);
    default input #1step output #2ns;
    output wen, ren, din;
    input  empty, full, dout;
  endclocking

  // MONITOR Clocking Block: Samples signals (Everything is Input)
  clocking mon_cb @(posedge clk);
    default input #1step output #2ns;
    input wen, ren, din;
    input empty, full, dout;
  endclocking
  
  modport TB (clocking cb, clocking mon_cb, input rst);
endinterface

// -----------------------------------------------------------------------
// 3. TRANSACTION CLASS
// -----------------------------------------------------------------------
class transaction;
  randc bit [15:0] din;
  rand bit wen;
  rand bit ren;
  
  bit [15:0] dout;
  
  constraint c_oper { (wen || ren) == 1; }
  constraint c_excl { wen -> !ren; }
  
  function transaction copy();
    copy = new();
    copy.din = this.din;
    copy.wen = this.wen;
    copy.ren = this.ren;
    copy.dout = this.dout;
  endfunction
  
  function void display(string tag);
    $display("[%0t] [%s] WEN:%b REN:%b Din:%0h Dout:%0h", $time, tag, wen, ren, din, dout);
  endfunction
endclass

// -----------------------------------------------------------------------
// 4. GENERATOR CLASS
// -----------------------------------------------------------------------
class generator;
  transaction blueprint;
  mailbox #(transaction) gen2drv;
  int repeat_count;
  event done;

  function new(mailbox #(transaction) mbx);
    this.gen2drv = mbx;
    this.blueprint = new();
  endfunction

  task run();
    transaction tr_copy;
    repeat(repeat_count) begin
      if(!blueprint.randomize()) $fatal(0, "Gen: Randomization failed"); // Fixed $fatal arg
      tr_copy = blueprint.copy();
      gen2drv.put(tr_copy);
    end
    -> done;
  endtask
endclass

// -----------------------------------------------------------------------
// 5. DRIVER CLASS
// -----------------------------------------------------------------------
class driver;
  virtual fifo_if vif;
  mailbox #(transaction) gen2drv;
  transaction tr;

  function new(virtual fifo_if vif, mailbox #(transaction) mbx);
    this.vif = vif;
    this.gen2drv = mbx;
  endfunction

  task reset();
    wait(vif.rst);
    $display("[DRV] Reset Started");
    vif.cb.wen <= 0;
    vif.cb.ren <= 0;
    vif.cb.din <= 0;
    wait(!vif.rst);
    $display("[DRV] Reset Ended");
  endtask

  task run();
    forever begin
      gen2drv.get(tr); 
      @(vif.cb); 
      
      vif.cb.wen <= tr.wen;
      vif.cb.ren <= tr.ren;
      vif.cb.din <= tr.din;
      
      tr.display("DRV");

      @(vif.cb); 
      vif.cb.wen <= 0;
      vif.cb.ren <= 0;
    end
  endtask
endclass

// -----------------------------------------------------------------------
// 6. MONITOR CLASS (Corrected to use mon_cb)
// -----------------------------------------------------------------------
class monitor;
  virtual fifo_if vif;
  mailbox #(transaction) mon2scb;
  transaction tr;

  function new(virtual fifo_if vif, mailbox #(transaction) mbx);
    this.vif = vif;
    this.mon2scb = mbx;
  endfunction

  task run();
    forever begin
      @(vif.mon_cb); // Sample using the Monitor Clocking Block
      
      // Monitor Writes
      // Note: We use 'mon_cb' here because it treats 'wen' as an input we can read
      if (vif.mon_cb.wen && !vif.mon_cb.full) begin
        tr = new();
        tr.wen = 1; tr.ren = 0;
        tr.din = vif.mon_cb.din;
        mon2scb.put(tr);
        tr.display("MON_WR");
      end
      
      // Monitor Reads
      if (vif.mon_cb.ren && !vif.mon_cb.empty) begin
        @(vif.mon_cb); // Wait 1 cycle for data
        tr = new();
        tr.wen = 0; tr.ren = 1;
        tr.dout = vif.mon_cb.dout; 
        mon2scb.put(tr);
        tr.display("MON_RD");
      end
    end
  endtask
endclass

// -----------------------------------------------------------------------
// 7. SCOREBOARD CLASS
// -----------------------------------------------------------------------
class scoreboard;
  mailbox #(transaction) mon2scb;
  transaction tr;
  bit [15:0] ref_fifo[$]; 
  bit [15:0] expected_data;

  function new(mailbox #(transaction) mbx);
    this.mon2scb = mbx;
  endfunction

  task run();
    forever begin
      mon2scb.get(tr);
      
      if (tr.wen) begin
        ref_fifo.push_back(tr.din);
        $display("[SCB] Store: %0h | Size: %0d", tr.din, ref_fifo.size());
      end 
      else if (tr.ren) begin
        if(ref_fifo.size() == 0) begin
           $error("[SCB] FAIL: DUT read but Reference Empty!");
        end else begin
           expected_data = ref_fifo.pop_front();
           if (tr.dout == expected_data)
             $display("[SCB] PASS: Read %0h matches expected", tr.dout);
           else
             $error("[SCB] FAIL: Read %0h, Expected %0h", tr.dout, expected_data);
        end
      end
    end
  endtask
endclass

// -----------------------------------------------------------------------
// 8. ENVIRONMENT CLASS
// -----------------------------------------------------------------------
class environment;
  generator  gen;
  driver     drv;
  monitor    mon;
  scoreboard scb;
  
  mailbox #(transaction) m_gen2drv;
  mailbox #(transaction) m_mon2scb;
  
  virtual fifo_if vif;
  
  function new(virtual fifo_if vif);
    this.vif = vif;
    m_gen2drv = new();
    m_mon2scb = new();
    
    gen = new(m_gen2drv);
    drv = new(vif, m_gen2drv);
    mon = new(vif, m_mon2scb);
    scb = new(m_mon2scb);
  endfunction
  
  task test();
    fork
      gen.run();
      drv.run();
      mon.run();
      scb.run();
    join_any
  endtask
  
  task run_test();
    drv.reset();
    test();
    wait(gen.done.triggered);
    #100; 
    $finish;
  endtask
endclass

// -----------------------------------------------------------------------
// 9. TOP MODULE
// -----------------------------------------------------------------------
module tb_top;
  bit clk, rst;
  
  always #5 clk = ~clk;
  
  fifo_if vif(clk, rst);
  
  fifo DUT (
    .clk(vif.clk),
    .rst(vif.rst),
    .wen(vif.wen),
    .ren(vif.ren),
    .din(vif.din),
    .dout(vif.dout),
    .empty(vif.empty),
    .full(vif.full)
  );
  
  environment env;
  
  initial begin
    clk = 0; rst = 1;
    #20 rst = 0;
    
    env = new(vif);
    env.gen.repeat_count = 40; 
    env.run_test();
  end
  
  initial begin
    $dumpfile("dump.vcd");
    $dumpvars;
  end
endmodule
