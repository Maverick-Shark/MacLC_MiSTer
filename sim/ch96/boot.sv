// System-level simulation. One tick per Mac system clock. Use synchronous
// latency models here. The pin-level test exercises the actual PLL sweep,
// asynchronous bridge and APS6404L wire protocol.
module pll(input refclk, output outclk_0, outclk_1, locked);
    assign outclk_0=refclk;
    assign outclk_1=refclk;
    assign locked=1;
endmodule
module ch96_psram_pll(input refclk, phase_en, updn, input [4:0] cntsel,
    output clk, clk_cap, locked, phase_done);
    assign clk=refclk;
    assign clk_cap=refclk;
    assign locked=1;
    assign phase_done=0;
endmodule
module pll_video(input refclk, rst, input [63:0] reconfig_to_pll,
                 output [63:0] reconfig_from_pll, output outclk_0, locked);
    assign outclk_0=refclk;
    assign locked=1;
endmodule
module pll_cfg(input mgmt_clk,mgmt_reset,mgmt_read,mgmt_write,
    input [5:0] mgmt_address,input [31:0] mgmt_writedata, output [31:0] mgmt_readdata,
    output mgmt_waitrequest, input [63:0] reconfig_from_pll,output [63:0] reconfig_to_pll);
    assign mgmt_waitrequest=0;
endmodule
module ch96_psram (
    input clk, scanclk, clk_cap, pll_locked, phase_done,
    output phase_en, updn, calibrated,
    output [4:0] cntsel,
    input [22:0] addr,
    input [15:0] din,
    input rd,
    input [1:0] we,
    output [1:0] ready,

    output [15:0] q,
    output PSRAM_CE_N, PSRAM2_CE_N,
    output [3:0] PSRAM_SIO_OUT, PSRAM_SIO_OE, PSRAM2_SIO_OUT, PSRAM2_SIO_OE,
    input [3:0] PSRAM_SIO_IN, PSRAM2_SIO_IN
);
    reg [15:0] mem[0:8388607];
    reg [15:0] data;
    reg [2:0] delay_count=0;
    assign calibrated=1;
    assign ready={2{!delay_count}};
    assign q=data;
    always @(posedge clk) begin
        if(delay_count) delay_count<=delay_count-1;
        if(rd || |we) begin
            if(delay_count || (rd && |we)) $fatal(1,"invalid command");
            if(we[0]) mem[addr][7:0]<=din[7:0];
            if(we[1]) mem[addr][15:8]<=din[15:8];
            if(rd) data<=mem[addr];
            delay_count<=rd ? 6 : 4;
        end
    end
endmodule

module boot (
    input clk, reset, fp, uio, strobe,
    input [15:0] word,
    input [22:0] inspect,
    output [15:0] memory, screen,
    output waiting, pixel, hs, vs, de, cpu, overlay, inserted, loaded, running,
    output [31:0] addr, lba,
    output [6:0] requests,
    output [7:0] ramcfg,
    output [3:0] monitor
);
    wire [45:0] hb;
    assign hb[35:33]={fp,uio,strobe};
    assign hb[31:16]=word;
    assign waiting=hb[37];
    reg ddr_ack;
    reg [31:0] divider=32'he0e;
    always @(posedge clk) begin
        if(dut.pixcfg_write && dut.pixcfg_address==5) divider<=dut.pixcfg_data;
        if(cpu && (dut.pix_quiet || divider!=(monitor==2 ? 32'h21716 : 32'he0e)))
            $fatal(1,"pixel clock reconfiguration");
    end
    emu dut(.CLK_50M(clk),.CLK_AUDIO(clk),.RESET(reset),.HPS_BUS(hb),
            .UART_RXD(1'b1),.USER_IN('1),.DDRAM_BUSY(1'b0),.DDRAM_DOUT(64'b0),
            .DDRAM_DOUT_READY(ddr_ack),
            .CE_PIXEL(pixel),.VGA_HS(hs),.VGA_VS(vs),.VGA_DE(de));
    assign cpu=dut._cpuReset;
    assign overlay=dut.memoryOverlayOn;
    assign inserted=dut.dsk_int_ins;
    assign loaded=dut.rom_loaded;
    assign running=dut.n_reset;
    assign addr=dut.cpuAddr;
    assign memory=dut.phy.mem[inspect];
    assign screen={dut.vram_fb.mem_hi[0],dut.vram_fb.mem_lo[0]};
    assign requests=dut.sd_rd;
    assign lba=dut.sd_lba[6];
    assign ramcfg=dut.configRAMSize;
    assign monitor=dut.v8_monitor_id;
    always @(posedge clk) begin
        ddr_ack<=dut.DDRAM_RD;
        if((dut.DDRAM_WE || dut.DDRAM_RD) && dut.DDRAM_ADDR[28:17] != 12'h1ff)
            $fatal(1,"DDR transaction outside mailbox");
    end
endmodule
