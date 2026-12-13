// Hyper EX fixed-layout v1. A new image admission is independent of CPU reset.
// Serial IOCTL 6 carries only the catalog and checksums. Disk 0 never enters here.
module cps_slot_disk #(
    parameter integer BOOT_LIMIT=192000000, READ_LIMIT=48000000
)(
    input wire clk, reset, native_ready,
    input wire rom_wr, input wire [26:0] rom_addr, input wire [7:0] rom_data,
    input wire catalog, cat_wr, input wire [26:0] cat_addr, input wire [7:0] cat_data,
    input wire [3:1] mounted, input wire [63:0] size,
    input wire [3:1] ack, input wire wr, input wire [13:0] addr, input wire [7:0] data,
    output reg [3:1] rd, output wire [31:0] lba, output wire [5:0] blocks,
    output wire hold, output reg [3:1] present, output wire dynamic_mode,
    output reg [255:0] music,
    input wire [1:0] lookup, input wire [7:0] cue, output reg [127:0] entry,
    input wire request, input wire [1:0] bank, input wire [13:0] page,
    output wire accept, output reg done, failed,
    output wire store, output wire [10:0] word_addr, output wire [63:0] word_data
);
    function automatic [31:0] crc(input [31:0] prev, input [7:0] b);
        integer i;
        begin
            crc=prev ^ {24'b0,b};
            for(i=0;i<8;i=i+1)
                crc=(crc>>1) ^ (crc[0] ? 32'hedb88320 : 32'b0);
        end
    endfunction
    function automatic [27:0] bytes(input [1:0] k);
        case(k)
            1: bytes=184476576;
            2: bytes=126570908;
            3: bytes=146397584;
            default: bytes=0;
        endcase
    endfunction

    reg [31:0] board_crc, desc_crc;
    reg [26:0] board_n;
    reg [17:0] desc_n;
    reg board_bad, desc_bad, downloading, armed;
    reg [119:0] shift;
    reg [127:0] rows[0:767];
    reg [31:0] checks[0:27921];
    wire [26:0] row_offset=cat_addr-128;
    wire [26:0] crc_offset=cat_addr-12416;
    wire [9:0] key_index={lookup-2'd1,cue};
    wire board_ok=!board_bad && board_n==27'hc40040 &&
                  (~board_crc==32'h2f1e0074 || ~board_crc==32'h13b01f32);
    wire fresh=rom_wr && rom_addr==0;
    always @(posedge clk) begin
        entry <= rows[lookup==0 ? 10'd0 : key_index];
        if (catalog && cat_wr) begin
            shift <= {cat_data,shift[119:8]};
            if(cat_addr>=128 && cat_addr<12416 && &cat_addr[3:0])
                rows[row_offset[13:4]] <= {cat_data,shift};
            if(cat_addr>=12416 && cat_addr<124104 && &cat_addr[1:0])
                checks[crc_offset[16:2]] <= {cat_data,shift[119:96]};
        end
        if(reset) begin
            board_n<=0; board_bad<=1; board_crc<='1;
            desc_n<=0; desc_bad<=1; desc_crc<='1; downloading<=0; armed<=0; music<=0;
        end else begin
            downloading<=catalog;
            if(catalog && !downloading) music<=0;
            else if(catalog && cat_wr && cat_addr>=128 && cat_addr<12416 &&
                    &cat_addr[3:0] && |shift[31:0]) music[row_offset[11:4]]<=1;
            if(fresh) begin
                board_n<=1; board_bad<=0; board_crc<=crc(32'hffffffff,rom_data);
                armed<=0;
            end else if(rom_wr && board_n<27'hc40040) begin
                if(rom_addr!=board_n) board_bad<=1;
                board_n<=board_n+1'b1;
                board_crc<=crc(board_crc,rom_data);
            end
            if(catalog && !downloading) begin
                desc_n<=0; desc_bad<=0; desc_crc<='1; armed<=0;
            end
            if(catalog && cat_wr) begin
                if(cat_addr!={9'b0,desc_n} || desc_n>=124104) desc_bad<=1;
                desc_n<=desc_n+1'b1;
                desc_crc<=crc(desc_crc,cat_data);
            end
            if(downloading && !catalog && !fresh)
                armed<=!desc_bad && desc_n==124104 && ~desc_crc==32'h58ac1241;
        end
    end

    // One transaction at a time. A lost ACK poisons the bus until reconfiguration.
    // The host does not tag replies, so a local timeout cannot authorize reuse.
    localparam IDLE=0, WAIT_ACK=1, RECEIVE=2, TAIL=3, CHECK=4, POISON=5;
    reg [2:0] state;
    reg [3:1] seen, usable, candidates, mounted_d;
    reg [27:0] boot_ticks;
    reg [25:0] read_ticks;
    reg [1:0] owner;
    reg [13:0] number;
    reg booted, probing, bad;
    reg [3:1] second;
    reg [14:0] received;
    reg [31:0] digest, expected;
    reg [55:0] collect;
    reg [2:0] tail_ticks;
    wire [3:1] arrivals=mounted & ~mounted_d;
    wire [3:1] todo=seen & usable & ~candidates;
    wire [1:0] probe=todo[1] ? 1 : todo[2] ? 2 : 3;
    wire [27:0] remaining=bytes(owner)-{number,14'b0};
    wire [14:0] useful=remaining>=16384 ? 15'd16384 : remaining[14:0];
    wire [14:0] rounded=(useful+15'd255) & 15'h7f00;
    wire [14:0] check_index={1'b0,number} + (owner==1 ? 15'd0 :
                             owner==2 ? 15'd11260 : 15'd18986);
    assign lba={12'b0,number,6'b0};
    assign blocks=rounded[13:8]-1'b1;
    // Only a verified board and catalog can set booted, and either new
    // transfer clears it. Keep the CRC comparison off the player mux.
    assign dynamic_mode=booted;
    assign hold=armed && board_ok && !booted;
    assign accept=state==IDLE && booted && request && bank!=0 && present[bank];
    wire beat=wr && (state==RECEIVE || state==TAIL ||
                     (state==WAIT_ACK && ack[owner]));
    assign store=beat && !probing && &addr[2:0];
    assign word_addr=addr[13:3];
    assign word_data={data,collect};
    integer slot;
    always @(posedge clk) begin
        expected<=checks[check_index];
        mounted_d<=mounted;
        done<=0; failed<=0;
        if(reset || fresh || (catalog && !downloading)) begin
            rd<=0; booted<=0; boot_ticks<=0; probing<=0; second<=0;
            present<=0; candidates<=0; seen<=0; usable<=0;
            owner<=1; number<=0;
            // A soft relaunch with an outstanding transaction must fail closed.
            state<=reset || state==IDLE ? IDLE : POISON;
        end else begin
            for(slot=1;slot<=3;slot=slot+1) if(arrivals[slot]) begin
                seen[slot]<=1;
                usable[slot]<=!seen[slot] && size=={36'b0,bytes(slot[1:0])};
                present[slot]<=0;
            end
            if(hold && native_ready) begin
                boot_ticks<=boot_ticks+1'b1;
                if({4'd0,boot_ticks}==BOOT_LIMIT-1 || state==POISON ||
                   (&seen && !(|todo) && state==IDLE)) begin
                    present<=candidates & usable & ~arrivals;
                    booted<=1;
                end
            end
            if(beat) begin
                if(received!={1'b0,addr} || received>=rounded) bad<=1;
                received<=received+1'b1;
                if(received<useful) digest<=crc(digest,data);
                collect<={data,collect[55:8]};
            end
            read_ticks<=read_ticks+1'b1;
            case(state)
                IDLE: if((hold && native_ready && |todo) || accept) begin
                    probing<=!booted;
                    owner<=booted ? bank : probe;
                    number<=booted ? page : {13'd0,second[probe]};
                    read_ticks<=0; received<=0; bad<=0; digest<='1;
                    if(booted && {page,14'd0}>=bytes(bank)) begin
                        failed<=1; present[bank]<=0;
                    end else begin
                        rd<=3'b001 << ((booted ? bank : probe)-1'b1);
                        state<=WAIT_ACK;
                    end
                end
                WAIT_ACK: if(ack[owner]) begin rd<=0; state<=RECEIVE; end
                RECEIVE: if(!ack[owner]) begin tail_ticks<=4; state<=TAIL; end
                TAIL: if(tail_ticks==0) state<=CHECK;
                      else tail_ticks<=tail_ticks-1'b1;
                CHECK: begin
                    state<=IDLE;
                    if(bad || received!=rounded || ~digest!=expected || !usable[owner]) begin
                        usable[owner]<=0; present[owner]<=0;
                        failed<=!probing;
                    end else if(probing) begin
                        if(second[owner]) candidates[owner]<=1;
                        second[owner]<=1;
                    end else done<=1;
                end
                POISON: begin rd<=0; present<=0; end
                default: state<=POISON;
            endcase
            if((state==WAIT_ACK || state==RECEIVE) && {6'd0,read_ticks}==READ_LIMIT-1) begin
                rd<=0; state<=POISON; present<=0; failed<=!probing;
            end
        end
    end
endmodule
