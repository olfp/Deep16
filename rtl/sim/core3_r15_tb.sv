// core3_r15_tb - D16nano R15 reads and ALU writes to the PC.
//
// Three cases on the core3 (D16nano) pipeline:
//   1. ADD R15, R4 jumps to PC + 1 + R4 (the non-delayed relative jump).
//   2. ADD R3, R15 reads R15 = PC + 1 in normal context (stores 0x0118).
//   3. Inside the SWI handler (S=1), ADD R5, R15 reads the normal-bank PC
//      (SWI + 1 = 0x011A), matching the five-stage core and the JS core.
module core3_r15_tb (
  input  logic        clk,
  input  logic        rst,
  output logic        o_done,
  output logic        o_result,
  output logic        o_busy,
  output logic        o_halt,
  output logic [31:0] o_instr_count,
  output logic [31:0] o_cycle_count,
  output logic [20:0] if_addr,
  output logic [20:0] mem_addr,
  output logic        mem_rd,
  output logic        mem_we,
  output logic [20:0] mem_waddr,
  output logic [15:0] mem_wdata,
  output logic [15:0] dbg_0300,
  output logic [15:0] dbg_0302,
  output logic [15:0] dbg_0304,
  output logic [15:0] dbg_0306
);
  logic [15:0] mem_rdata;
  logic [15:0] if_rdata;

  deep16_core3 u_core (
    .clk            (clk),
    .rst            (rst),
    .irq            (1'b0),
    .i_step         (1'b1),
    .i_free         (1'b1),
    .mem_stall      (1'b0),
    .o_done         (o_done),
    .o_result       (o_result),
    .o_busy         (o_busy),
    .o_halt         (o_halt),
    .o_instr_count  (o_instr_count),
    .o_cycle_count  (o_cycle_count),
    .if_addr        (if_addr),
    .if_rdata       (if_rdata),
    .if_preempted   (1'b0),
    .mem_addr       (mem_addr),
    .mem_rd         (mem_rd),
    .mem_rdata      (mem_rdata),
    .mem_valid      (1'b1),
    .mem_store_ack  (1'b1),
    .mem_we         (mem_we),
    .mem_waddr      (mem_waddr),
    .mem_wdata      (mem_wdata),
    .kbd_pop        (),
    .kbd_ready      (1'b0),
    .kbd_head       (16'h0000),
    .kbd_count      (8'h00),
    .uart_tx_we     (),
    .uart_tx_data   (),
    .uart_rx_take   (),
    .uart_ctrl_we   (),
    .uart_ctrl_data (),
    .uart_status    (16'h0000),
    .uart_rx_data   (16'h0000),
    .cache_flush    (),
    .dbg_en         (1'b0),
    .dbg_we         (1'b0),
    .dbg_idx        (8'h00),
    .dbg_wdata      (16'h0000),
    .dbg_rdata      ()
  );

  logic [15:0] mem [0:20'hFFFFF];
  initial begin
    for (int i = 0; i < 21'h100000; i++) mem[i] = 16'hFFFF;
    // Boot ROM: CS=0, PC=0x0010.
    mem[21'hFFFF0] = 16'h0000;   // LDI 0
    mem[21'hFFFF1] = 16'hFF41;   // MVS DS, R0
    mem[21'hFFFF2] = 16'hFF42;   // MVS SS, R0
    mem[21'hFFFF3] = 16'hFC21;   // LSI R1, 1
    mem[21'hFFFF4] = 16'hD818;   // ROL R1, 8 -> 0x0100
    mem[21'hFFFF5] = 16'hFFE0;   // JML R0
    mem[21'hFFFF6] = 16'hFFF0;   // delay slot

    // SWI vector at word address 2 (ILL vector at 0 stays unused).
    mem[21'h00000] = 16'hFFFF;
    mem[21'h00002] = 16'h0200;

    // Main at 0x0100: ADD R15, R4 jumps to 0x0112. The ST after the ADD is
    // not a delay slot; if it ran it would write R4 to 0x0306.
    mem[21'h00100] = 16'h0306;   // LDI 0x0306
    mem[21'h00101] = 16'hF9C0;   // MOV R7, R0
    mem[21'h00102] = 16'h000D;   // LDI 13
    mem[21'h00103] = 16'hF900;   // MOV R4, R0
    mem[21'h00104] = 16'hC0F4;   // ADD R15, R4 -> 0x0105 + 13 = 0x0112
    mem[21'h00105] = 16'hA8E0;   // ST R4, R7, 0 (skipped)
    mem[21'h00106] = 16'hFFFF;   // HLT

    // Case 1 marker at 0x0112, then case 2 and the SWI.
    mem[21'h00112] = 16'h1111;   // LDI 0x1111
    mem[21'h00113] = 16'hF840;   // MOV R1, R0
    mem[21'h00114] = 16'h0300;   // LDI 0x0300
    mem[21'h00115] = 16'hF880;   // MOV R2, R0
    mem[21'h00116] = 16'hA240;   // ST R1, R2, 0 -> [0x0300] = 0x1111
    mem[21'h00117] = 16'h0302;   // LDI 0x0302
    mem[21'h00118] = 16'hF880;   // MOV R2, R0
    mem[21'h00119] = 16'hC03F;   // ADD R3, R15 -> 0x011A
    mem[21'h0011A] = 16'hA640;   // ST R3, R2, 0 -> [0x0302] = 0x011A
    mem[21'h0011B] = 16'hFFF2;   // SWI
    mem[21'h0011C] = 16'hFFFF;   // HLT (return address)

    // SWI handler at 0x0200: ADD R5, R15 sees the normal-bank PC 0x011C.
    mem[21'h00200] = 16'h0304;   // LDI 0x0304
    mem[21'h00201] = 16'hF880;   // MOV R2, R0
    mem[21'h00202] = 16'hC05F;   // ADD R5, R15
    mem[21'h00203] = 16'hAA40;   // ST R5, R2, 0 -> [0x0304] = 0x011C
    mem[21'h00204] = 16'hFFF3;   // RETI
    mem[21'h00205] = 16'hFFF0;   // delay slot
  end

  always_ff @(posedge clk) if (mem_we) mem[mem_waddr] <= mem_wdata;

  assign mem_rdata = mem[mem_addr];
  assign if_rdata  = mem[if_addr];
  assign dbg_0300  = mem[21'h000300];
  assign dbg_0302  = mem[21'h000302];
  assign dbg_0304  = mem[21'h000304];
  assign dbg_0306  = mem[21'h000306];
endmodule
