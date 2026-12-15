// deep16_timer.sv - the D16nano system timer at 0xF0020.
//
// A 32-bit millisecond counter plus the 15 kHz tick that drives SIC source
// bit 1. The tick is a one-cycle pulse every 450 clocks at 6.75 MHz.
//
// The former 32-bit compare/match hardware was removed to recover CLS for the
// GW1NR-9C (the compare was documented but unused by software). The compare
// registers read as zero and writes to them are ignored; CTRL.b1 and STATUS.b0
// are reserved and read as zero.
//
//   0x20 CTRL      R/W  b0 enable, b1 reserved (0), b2 irq enable
//   0x22 VALUE_LO  R    milliseconds, low 16 bits
//   0x24 VALUE_HI  R    milliseconds, high 16 bits
//   0x26 reserved  R    0
//   0x28 reserved  R    0
//   0x2A STATUS    R    b0 reserved (0), b1 running, b2 irq enable
//
// At 6.75 MHz the prescaler is 6750 cycles; the counter wraps after 49.7 days.
module deep16_timer #(
  parameter int CLK_HZ = 6_750_000
) (
  input  logic        clk,
  input  logic        rst,
  input  logic        we,
  input  logic [3:0]  addr,
  /* verilator lint_off UNUSEDSIGNAL */
  input  logic [15:0] wdata,      // only CTRL/enable bits are implemented
  /* verilator lint_on UNUSEDSIGNAL */
  output logic [15:0] rdata,
  output logic        tick           // 15 kHz, one clk pulse
);
  localparam int DIV = (CLK_HZ + 500) / 1000;   // clock cycles per millisecond
  localparam int TICK_DIV = (CLK_HZ + 7_500) / 15_000;
  localparam int MS_TICKS = DIV / TICK_DIV;     // ticks per millisecond when exact
  localparam int PS_W = $clog2(DIV);
  localparam int TS_W = $clog2(TICK_DIV);
  localparam int MC_W = (MS_TICKS > 1) ? $clog2(MS_TICKS) : 1;

  logic        enable, irq_en;
  logic [31:0] ms_count;

  generate
    if ((DIV % TICK_DIV) == 0 && MS_TICKS > 1) begin : g_shared
      // The board's 6.75 MHz clock has DIV = 6750 = 15 * 450: share the 15 kHz
      // prescale and divide it down to milliseconds instead of keeping two
      // independent prescalers. Saves 9 flops and a 13-bit comparator.
      logic [TS_W-1:0] prescale;
      logic [MC_W-1:0] tick_count;

      always_ff @(posedge clk) begin
        if (rst) begin
          enable     <= 1'b1;
          irq_en     <= 1'b0;
          prescale   <= '0;
          tick_count <= '0;
          tick       <= 1'b0;
          ms_count   <= 32'd0;
        end else begin
          tick <= 1'b0;
          if (we) begin
            case (addr)
              4'h0: begin
                enable <= wdata[0];
                irq_en <= wdata[2];
              end
              default: ;
            endcase
          end
          if (enable) begin
            if (prescale >= TS_W'(TICK_DIV - 1)) begin
              prescale <= '0;
              tick <= 1'b1;
              if (tick_count >= MC_W'(MS_TICKS - 1)) begin
                tick_count <= '0;
                ms_count <= ms_count + 32'd1;
              end else begin
                tick_count <= tick_count + 1'b1;
              end
            end else begin
              prescale <= prescale + 1'b1;
            end
          end
        end
      end
    end else begin : g_separate
      logic [PS_W-1:0] prescale;
      logic [TS_W-1:0] tick_prescale;

      always_ff @(posedge clk) begin
        if (rst) begin
          enable        <= 1'b1;
          irq_en        <= 1'b0;
          prescale      <= '0;
          tick_prescale <= '0;
          tick          <= 1'b0;
          ms_count      <= 32'd0;
        end else begin
          tick <= 1'b0;
          if (we) begin
            case (addr)
              4'h0: begin
                enable <= wdata[0];
                irq_en <= wdata[2];
              end
              default: ;
            endcase
          end
          if (enable) begin
            if (prescale >= PS_W'(DIV - 1)) begin
              prescale <= '0;
              ms_count <= ms_count + 32'd1;
            end else begin
              prescale <= prescale + 1'b1;
            end
            if (tick_prescale >= TS_W'(TICK_DIV - 1)) begin
              tick_prescale <= '0;
              tick <= 1'b1;
            end else begin
              tick_prescale <= tick_prescale + 1'b1;
            end
          end
        end
      end
    end
  endgenerate

  always_comb begin
    case (addr)
      4'h0:    rdata = {13'b0, irq_en, 1'b0, enable};
      4'h2:    rdata = ms_count[15:0];
      4'h4:    rdata = ms_count[31:16];
      4'h6:    rdata = 16'h0000;
      4'h8:    rdata = 16'h0000;
      4'hA:    rdata = {13'b0, irq_en, enable, 1'b0};
      default: rdata = 16'h0000;
    endcase
  end

endmodule
