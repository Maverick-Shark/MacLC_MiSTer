`timescale 1ns/1ps
module tb_memory #(parameter RETRY=0, FULL=0);
    reg clk_ram=0, scanclk=0, clk_cap=0, pll_locked=0;
    always #4 clk_ram = !clk_ram;
    always #10 scanclk = !scanclk;
    wire phase_en, updn, calibrated;
    wire [4:0] cntsel;
    wire phase_done = !phase_en;
    real phase=1.25;
    always @(posedge phase_en) begin
        if (cntsel !== 1) $fatal(1,"wrong DPS counter");
        phase=phase+(updn ? 0.125 : -0.125);
    end
    always @(clk_ram) clk_cap <= #(phase) clk_ram;
    wire PSRAM_CE_N, PSRAM2_CE_N;
    tri0 [3:0] PSRAM_SIO_IN, PSRAM2_SIO_IN;
    wire [3:0] PSRAM_SIO_OUT, PSRAM2_SIO_OUT;
    wire [3:0] PSRAM_SIO_OE, PSRAM2_SIO_OE;
    for (genvar i=0; i<4; i=i+1) begin
        assign PSRAM_SIO_IN[i] = PSRAM_SIO_OE[i] ? PSRAM_SIO_OUT[i] : 1'bz;
        assign PSRAM2_SIO_IN[i] = PSRAM2_SIO_OE[i] ? PSRAM2_SIO_OUT[i] : 1'bz;
    end
    // Use the model's high impedance idle level with the board pull-downs
    // modelled by tri0, so a command can override them as soon as CE falls.
    aps6404l_model #(.IDLE_NS(4'bzzzz),.TACLK_NS(2.0),.MISS_35(RETRY)) chip1 (
        .sclk(clk_ram), .ce_n(PSRAM_CE_N), .sio(PSRAM_SIO_IN));
    aps6404l_model #(.IDLE_NS(4'bzzzz),.TACLK_NS(5.5),.START_QPI(1)) chip2 (
        .sclk(clk_ram), .ce_n(PSRAM2_CE_N), .sio(PSRAM2_SIO_IN));

    reg clk_sys = 0;
    always #15.385 clk_sys = !clk_sys;
    reg [1:0] sync=0;
    always @(posedge clk_sys) sync <= {sync[0], calibrated};
    wire online=sync[1];
    wire [22:0] addr;
    wire [15:0] din,q,cpu_dout,dma_dout;
    wire [1:0] ready,we;
    wire rd,cpu_done,rom_ack,load_ack,wc_ack,dma_ack,disk_hit;
    wire [7:0] disk_byte;
    reg cpu_rd=0,cpu_wr=0,rom_req=0,load_req=0,wc_req=0,dma_req=0,dma_wr=0,inserted=0,cen=0;
    reg [22:0] cpu_addr=0,dma_addr=0;
    reg [1:0] cpu_ds=3;
    reg [17:0] rom_addr=0;
    reg [19:0] load_addr=0,wc_addr=0;
    reg [21:0] disk_addr=0;
    reg [15:0] cpu_din=0,rom_din=0,load_din=0,wc_din=0,dma_din=0;

    ch96_psram phy(.clk(clk_ram), .*);
    defparam phy.cal.PASSES = FULL ? 4 : 1;
    defparam phy.cal.N_WORDS = FULL ? 16 : 4;
    lc_memory dut(.*);
    integer launches=0;
    always @(posedge clk_ram) if(rd || |we) begin
        if (!online || ready!==3 || (rd && |we)) $fatal(1,"bad command");
        launches <= launches+1;
    end
    task tick;
        @(negedge clk_sys);
    endtask
    task automatic cpu(input [22:0] a,input [1:0] lanes,input [15:0] d);
        integer n;
        begin
            cpu_addr=a; cpu_din=d; cpu_ds=lanes; cpu_rd=!lanes; cpu_wr=|lanes;
            while(!cpu_done) tick;
            if(!lanes && cpu_dout!==d) $fatal(1,"%h read %h expected %h",a,cpu_dout,d);
            n=launches;
            repeat(3) tick;
            if(!cpu_done || launches!=n) $fatal(1,"repeat or lost CPU ack");
            cpu_wr=0; cpu_rd=0; tick;
            if(cpu_done) $fatal(1,"stale ack");
        end
    endtask
    task automatic disk(input [21:0] a,input [7:0] d);
        begin
            disk_addr=a; tick;
            while(!disk_hit) tick;
            cen=1; tick; cen=0;
            if(disk_byte!==d || !disk_hit) $fatal(1,"SWIM %h got %h expected %h",a,disk_byte,d);
        end
    endtask
    integer i;
    initial begin
        #100; pll_locked=1;
        rom_addr='1; rom_din=16'h1234; rom_req=1;
        wait(online); tick;
        if(chip1.miss35!=RETRY || !chip1.n_qpien || !chip2.n_qpien)
            $fatal(1,"initialization");
        while(!rom_ack) tick;
        rom_req=0; tick;
        cpu('h53ffff,0,'h1234);
        cpu(0,3,'h0011);
        cpu('hfffff,3,'h2222);
        cpu('h100000,3,'h3344);
        cpu('h4fffff,3,'h5566);
        cpu('h580000,3,'h7788);
        cpu('h5bffff,3,'h99aa);
        cpu('h100000,1,'hffcd);
        cpu('h100000,0,'h33cd);
        cpu('h100000,2,'hab00);
        cpu('h100000,0,'habcd);
        // Abandon an in-flight read before a new transaction.
        cpu_rd=1; cpu_addr=0; tick; cpu_rd=0; tick;
        cpu('hfffff,0,'h2222);

        rom_addr=0; rom_din=16'ha001; rom_req=1;
        load_addr='1; load_din=16'h1234; load_req=1;
        wc_addr=0; wc_din=16'h9876; wc_req=1;
        dma_addr='h100000; dma_req=1;
        cpu_addr='h580000; cpu_rd=1;
        while(!(rom_ack && load_ack && wc_ack && dma_ack && cpu_done)) tick;
        if(dma_dout!=='habcd || cpu_dout!=='h7788) $fatal(1,"overlap");
        rom_req=0; load_req=0; wc_req=0; dma_req=0; cpu_rd=0; tick;
        inserted=1;
        disk(0,'h98);
        disk(1,'h76);
        disk('h1fffff,'h34);
        disk('h1ffffe,'h12);
        wc_addr='1; wc_din=16'h5678; wc_req=1;
        while(!wc_ack) tick;
        if(disk_hit) $fatal(1,"stale SWIM hit");
        wc_req=0;
        disk('h1fffff,'h78);
        inserted=0; tick;
        dma_addr='h6fffff; dma_din='hbeef; dma_req=1; dma_wr=1;
        while(!dma_ack) tick;
        dma_req=0; dma_wr=0; tick;
        inserted=1;
        disk('h1ffffe,'hbe);
        inserted=0;
        cpu('h500000,0,'ha001);
        cpu('h53ffff,0,'h1234);
        cpu(0,0,'h0011);
        cpu('h4fffff,0,'h5566);
        cpu('h5bffff,0,'h99aa);
        for(i=0;i<512;i=i+1) cpu((i*'h10501) % 'h500000,3,i^'hbbd2);
        for(i=0;i<512;i=i+1) cpu((i*'h10501) % 'h500000,0,i^'hbbd2);
        if(chip1.tsp_fails || chip2.tsp_fails || chip1.thd_fails || chip2.thd_fails)
            $fatal(1,"PSRAM timing");
        $display("PASS dual QPI, masks, map, reset, arbitration, SWIM, %0d transfers, tap %0d",launches,phy.cap_c);
        $finish;
    end
    initial #50000000 $fatal(1,"timeout");
endmodule
