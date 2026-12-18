// flash_boot_tb - the full config-flash boot loader into a PSRAM write model.
//
// The flash model answers the 0x03 reads from image.flash.hex (written at
// 0x080000); the PSRAM model stores the flat image and the format-2 chapter
// copies. The loader must finish with done=1, err=0 and the entry word equal to
// the image word at 0x0100. Format 1 is flat-only: the DS/BIOS/system/BDOS
// copies stay erased, which proves the loader has no hidden range copies.
module flash_boot_tb (
  input  logic        clk,
  input  logic        rst,
  input  logic        start,
  output logic        done,
  output logic        err,
  output logic [15:0] entry_exp,
  output logic [15:0] exp_0000,
  output logic [15:0] exp_0100,
  output logic [15:0] exp_3000,
  output logic [15:0] got_0100,
  output logic [15:0] got_0000,
  output logic [15:0] got_3000,
  output logic [15:0] got_ds3000,
  output logic [15:0] exp_ds3000,
  output logic [15:0] exp_bios_entry,
  output logic [15:0] got_bios_entry,
  output logic [15:0] exp_bios_attr,
  output logic [15:0] got_bios_attr,
  output logic [15:0] exp_bios_tail,
  output logic [15:0] got_bios_tail,
  output logic [15:0] exp_sys_base,
  output logic [15:0] got_sys_base,
  output logic [15:0] exp_bdos_entry,
  output logic [15:0] got_bdos_entry,
  output logic [15:0] exp_bdos_tail,
  output logic [15:0] got_bdos_tail
);
  logic        spi_we;
  logic [3:0]  spi_addr;
  logic [15:0] spi_wdata, spi_rdata;
  logic        sck, mosi, miso;
  logic [1:0]  cs_n;

  // PSRAM write model: one transaction at a time, bbusy then bready.
  logic        breq, bwe, bready, bbusy;
  logic [19:0] baddr;
  logic [15:0] bwdata;
  logic [15:0] psram [0:20'hFFFFF];

  always_ff @(posedge clk) begin
    bbusy  <= breq;
    bready <= bbusy;
    if (breq && bwe) psram[baddr] <= bwdata;
  end

  flash_boot u_boot (
    .clk(clk), .rst(rst), .start(start),
    .done(done), .err(err), .entry_exp(entry_exp),
    .breq(breq), .bwe(bwe), .baddr(baddr), .bwdata(bwdata),
    .bready(bready), .bbusy(bbusy),
    .spi_we(spi_we), .spi_addr(spi_addr),
    .spi_wdata(spi_wdata), .spi_rdata(spi_rdata)
  );

  deep16_spi u_spi (
    .clk(clk), .rst(rst),
    .we(spi_we), .addr(spi_addr), .wdata(spi_wdata), .rdata(spi_rdata),
    .sck(sck), .mosi(mosi), .cs_n(cs_n), .miso(miso)
  );

  // ---- the config flash bytes, from image.flash.hex -------------------
  localparam int WORDS = 14400;
  logic [31:0] flash32 [0:WORDS-1];
  initial $readmemh("image.flash.hex", flash32);
  wire is_format2 = (flash32[1] & 32'hFFFF) == 32'd2;

  // Locate the chapter-table sources by id, so the test checks the table copy
  // itself rather than any hardcoded flat range.
  logic [15:0] e_src_bios, e_count_bios, e_src_sys, e_src_bdos;
  always_comb begin
    integer i;
    logic [31:0] ew0, ew1, ew2;
    e_src_bios  = 16'd0;
    e_count_bios = 16'd0;
    e_src_sys   = 16'd0;
    e_src_bdos  = 16'd0;
    for (i = 0; i < 18; i = i + 1) begin
      if (i < flash32[5][4:0]) begin
        ew0 = flash32[8 + i * 3];
        ew1 = flash32[8 + i * 3 + 1];
        ew2 = flash32[8 + i * 3 + 2];
        // The entry stores srcPairStart; flags[0] selects the odd word.
        case (ew0[23:16])
          8'd2: begin
            e_src_bios = (ew1[31:16] << 1) + {15'd0, ew2[16]};
            e_count_bios = ew2[15:0];
          end
          8'd6: if (ew1[15:0] == 16'h1000)
            e_src_sys = (ew1[31:16] << 1) + {15'd0, ew2[16]};
          8'd3: if (ew1[15:0] == 16'h0000)
            e_src_bdos = (ew1[31:16] << 1) + {15'd0, ew2[16]};
          default: ;
        endcase
      end
    end
  end

  function automatic [15:0] img_word(input [15:0] a);
    logic [31:0] p;
    begin
      p = flash32[64 + (a >> 1)];
      img_word = a[0] ? p[31:16] : p[15:0];
    end
  endfunction

  logic [23:0] hdr;
  logic [2:0]  bitcnt, bytecnt, dbit;
  logic [23:0] faddr;
  logic [31:0] fword;
  logic [7:0]  fdata;
  logic        addr_done;

  always @(negedge cs_n[1]) begin
    bitcnt <= 3'd0; bytecnt <= 3'd0; hdr <= 24'd0;
    dbit <= 3'd0; addr_done <= 1'b0; miso <= 1'b1;
  end

  always @(posedge sck) if (!cs_n[1]) begin
    hdr <= {hdr[22:0], mosi};
    bitcnt <= bitcnt + 3'd1;
    if (bitcnt == 3'd7) begin
      bitcnt <= 3'd0;
      if (bytecnt < 3'd3) bytecnt <= bytecnt + 3'd1;
      else if (bytecnt == 3'd3) begin
        bytecnt <= 3'd4;
        faddr <= {hdr[22:0], mosi};
        addr_done <= 1'b1;
      end
    end
  end

  always @(negedge sck) if (!cs_n[1] && addr_done) begin
    if (dbit == 3'd0) begin
      fword <= flash32[faddr[20:2] - 19'h40000];
      fdata <= flash32[faddr[20:2] - 19'h40000] >> (8 * faddr[1:0]);
      miso  <= (flash32[faddr[20:2] - 19'h40000] >> (8 * faddr[1:0])) >> 7;
      dbit  <= 3'd1;
    end else begin
      miso <= fdata[7 - dbit];
      if (dbit == 3'd7) begin
        dbit  <= 3'd0;
        faddr <= faddr + 24'd1;
      end else begin
        dbit <= dbit + 3'd1;
      end
    end
  end

  assign got_0000   = psram[20'h00000];
  assign got_0100   = psram[20'h00100];
  assign got_3000   = psram[20'h03000];
  assign got_ds3000 = psram[20'h13000];
  assign exp_0000   = flash32[64] & 16'hFFFF;
  assign exp_0100   = flash32[64 + 128] & 16'hFFFF;
  assign exp_3000   = flash32[64 + 16'h1800] & 16'hFFFF;
  // The D16D boot image no longer carries a Forth dictionary/DS mirror (Forth
  // loads as FORTH.EXE at active slots 0x5000/0x6000); the DS=0x1000 system
  // segment has only the high windows copied by id 5, so 0x13000 stays empty.
  assign exp_ds3000 = 16'h0000;

  assign got_bios_entry = psram[20'h30000];
  assign got_bios_attr  = psram[20'h30030];
  assign got_bios_tail  = psram[20'h30000 + {4'd0, e_count_bios} - 20'd1];
  assign exp_bios_entry = is_format2 ? img_word(e_src_bios) : 16'h0000;
  assign exp_bios_attr  = is_format2 ? img_word(e_src_bios + 16'h0030) : 16'h0000;
  assign exp_bios_tail  = is_format2 ? img_word(e_src_bios + e_count_bios - 16'd1) : 16'h0000;

  assign got_sys_base = psram[20'h31000];
  assign exp_sys_base = is_format2 ? img_word(e_src_sys) : 16'h0000;

  // Format 2 carries the dense BDOS chapter; format 1 stages no chapters.
  assign got_bdos_entry = psram[20'h40000];
  assign exp_bdos_entry = is_format2 ? img_word(e_src_bdos) : 16'h0000;
  assign got_bdos_tail  = psram[20'h400B5];
  assign exp_bdos_tail  = is_format2 ? img_word(e_src_bdos + 16'h00B5) : 16'h0000;
endmodule
