// Mac LC shared memory. One PSRAM byte on each chip per V8 word.
// The CPU, image loader, floppy committer and DMA hold their request
// until acknowledged. A withdrawn request must not complete a later one.
module lc_memory (
    input clk_sys, clk_ram, online, calibrated,
    input cpu_rd, cpu_wr,
    input [22:0] cpu_addr,
    input [1:0] cpu_ds,
    input [15:0] cpu_din,
    output reg [15:0] cpu_dout,
    output cpu_done,

    input rom_req, load_req, wc_req,
    input [17:0] rom_addr,
    input [19:0] load_addr, wc_addr,
    input [15:0] rom_din, load_din, wc_din,
    output rom_ack, load_ack, wc_ack,

    input dma_req, dma_wr,
    input [22:0] dma_addr,
    input [15:0] dma_din,
    output reg [15:0] dma_dout,
    output dma_ack,

    input inserted, cen,
    input [21:0] disk_addr,
    output disk_hit,
    output reg [7:0] disk_byte,

    output reg [22:0] addr,
    output reg [15:0] din,
    output rd,
    output [1:0] we,
    input [1:0] ready,
    input [15:0] q
);
    localparam [2:0] CPU=0, ROM=1, LOAD=2, COMMIT=3, DMA=4, FETCH=5, NONE=6;
    reg [2:0] owner=NONE, grant;
    reg [4:0] ack=0;
    wire [4:0] req={dma_req,wc_req,load_req,rom_req,cpu_rd || (cpu_wr && |cpu_ds)};
    wire [4:0] pending=req & ~ack;
    assign {dma_ack,wc_ack,load_ack,rom_ack,cpu_done}=ack & req;

    // SWIM samples the acknowledgement at cen, then consumes the byte
    // at cep. Repeated acknowledgements of a parked address are required
    // by both encoders. Keep the aligned word until the address changes.
    reg disk_valid=0;
    reg [19:0] disk_tag;
    reg [15:0] disk_word;
    assign disk_hit=inserted && disk_valid && disk_tag==disk_addr[20:1];

    // Give an empty floppy latch priority, then alternate CPU and host
    // traffic. The loader and writer share one drive. DMA gets a turn
    // between consecutive disk writes even when a mount is in progress.
    reg io_turn=0, dma_turn=0;
    always @* begin
        grant=NONE;
        if (pending[ROM]) grant=ROM;
        else if (inserted && !disk_hit) grant=FETCH;
        else if (pending[CPU] && !io_turn) grant=CPU;
        else if (pending[DMA] && dma_turn) grant=DMA;
        else if (pending[COMMIT]) grant=COMMIT;
        else if (pending[LOAD]) grant=LOAD;
        else if (pending[DMA]) grant=DMA;
        else if (pending[CPU]) grant=CPU;
    end

    // Toggle handshake. Hold the entire command through completion, and
    // the reply until another read completes. Only one command in flight.
    reg request=0, complete=0, discarded=0;
    reg [1:0] mask;
    reg [15:0] reply;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *) reg [1:0] req_sync=0, ack_sync=0;
    wire [5:0] live={inserted,req};
    always @(posedge clk_sys) begin
        ack_sync <= {ack_sync[0],complete};
        ack <= ack & req;
        if (!inserted) disk_valid <= 0;
        if (cen && disk_hit) disk_byte <= disk_addr[0] ? disk_word[7:0] : disk_word[15:8];
        if (owner == NONE) begin
            if (online && grant != NONE) begin
                request <= !request;
                owner <= grant;
                discarded <= 0;
                mask <= 2'b11;
                case (grant)
                    CPU: begin
                        addr <= cpu_addr;
                        din <= cpu_din;
                        mask <= cpu_wr ? cpu_ds : 2'b00;
                        io_turn <= 1;
                    end
                    ROM: begin addr <= {5'b10100,rom_addr}; din <= rom_din; end
                    LOAD, COMMIT: begin
                        addr <= {3'b110,grant == LOAD ? load_addr : wc_addr};
                        din <= grant == LOAD ? load_din : wc_din;
                        dma_turn <= 1;
                        io_turn <= 0;
                    end
                    DMA: begin
                        addr <= dma_addr;
                        din <= dma_din;
                        mask <= {2{dma_wr}};
                        dma_turn <= 0;
                        io_turn <= 0;
                    end
                    FETCH: begin addr <= {3'b110,disk_addr[20:1]}; mask <= 0; end
                    default: ;
                endcase
            end
        end else begin
            if (!live[owner]) discarded <= 1;
            if (ack_sync[1] == request) begin
                owner <= NONE;
                if (|mask && addr[22:20]==3'b110 && addr[19:0]==disk_tag)
                    disk_valid <= 0;
                if (live[owner] && !discarded) begin
                    if (owner==FETCH) begin
                        disk_tag <= addr[19:0];
                        disk_word <= reply;
                        disk_valid <= 1;
                    end else begin
                        ack[owner] <= 1;
                        if (owner==CPU && !mask) cpu_dout <= reply;
                        if (owner==DMA && !mask) dma_dout <= reply;
                    end
                end
            end
        end
    end

    reg active=0;
    wire launch=calibrated && !active && (&ready) && req_sync[1]!=complete;
    assign rd=launch && !mask;
    assign we={2{launch}} & mask;
    always @(posedge clk_ram) begin
        req_sync <= {req_sync[0],request};
        if (!calibrated) active <= 0;
        else if (launch) active <= 1;
        else if (active && (&ready)) begin
            reply <= q;
            complete <= req_sync[1];
            active <= 0;
        end
    end
endmodule
