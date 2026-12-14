// Shared CPS-2 reader. A new image admission is independent of CPU reset.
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
    output reg [3:0] profile,
    output reg [255:0] ff_play, ff_loops,
    input wire [1:0] lookup, input wire [11:0] cue, output reg [127:0] entry,
    output reg entry_valid,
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
    // CRC bindings are generated from both actual downloads. No file can
    // choose a bus address or writer. Hyper v1 authenticates its old prefix.
    reg [31:0] board_crc, desc_crc;
    reg [26:0] board_n;
    reg [17:0] desc_n;
    reg board_bad, desc_bad, downloading, armed, hyper;
    reg [27:0] sizes[0:3];
    wire fresh=rom_wr && rom_addr==0;
    wire board_ok=profile!=0;
    wire [3:0] match;
    cps_slot_bindings bindings(.board_n(board_n),.board_sum(~board_crc),
        .desc_n(desc_n),.desc_sum(~desc_crc),.hyper(hyper),.profile(match));
    wire [31:0] next_crc=crc(board_crc,rom_data);
    wire [3:1] wanted=profile==1 ? 3'b111 : profile==2 ? 3'b011 : 3'b001;
    wire [14:0] check_base=profile==1 ? 15'd3104 :
        profile>=9 ? 15'd14368 : profile==8 || profile==2 ? 15'd2080 : 15'd1056;
    // One write port for the catalog and one synchronous read port shared
    // by cue lookup and the disk CRC. Keep the short final group separately.
    reg [127:0] pool[0:8191];
    reg [119:0] shift;
    reg [127:0] partial;
    reg [14:0] partial_word;
    wire [127:0] next_row={cat_data,shift};
    wire [12:0] key_index=13'd8 + (profile<=2 ?
        {3'd0,lookup-2'd1,cue[7:0]} : {1'b0,cue});
    always @(posedge clk) begin
        if(catalog && cat_wr) begin
            shift<={cat_data,shift[119:8]};
            if(&cat_addr[1:0]) begin
                partial[cat_addr[3:2]*32 +: 32]<=next_row[127:96];
                partial_word<=cat_addr[16:2];
            end
            if(&cat_addr[3:0]) pool[cat_addr[16:4]]<=next_row;
            // FFEX command bank 01xx. Each descriptor replaces every bit.
            if(cat_addr>=4224 && cat_addr<8320 && &cat_addr[3:0]) begin
                ff_play[cat_addr[11:4]-8'd8]<=|next_row[31:0];
                ff_loops[cat_addr[11:4]-8'd8]<=|next_row[119:96];
            end
            case(cat_addr)
                19: sizes[1]<=next_row[123:96];
                55: sizes[2]<=next_row[123:96];
                91: sizes[3]<=next_row[123:96];
                default: ;
            endcase
        end
        if(reset) begin
            board_n<=0; board_bad<=1; board_crc<='1; hyper<=0;
            desc_n<=0; desc_bad<=1; desc_crc<='1; downloading<=0; armed<=0; profile<=0;
        end else begin
            downloading<=catalog;
            if(fresh) begin
                board_n<=1; board_bad<=0; board_crc<=crc(32'hffffffff,rom_data);
                armed<=0; profile<=0; hyper<=0;
            end else if(rom_wr) begin
                if(rom_addr!=board_n || &board_n) board_bad<=1;
                board_n<=board_n+1'b1;
                board_crc<=next_crc;
                if(board_n==27'hc4003f)
                    hyper<=~next_crc==32'h2f1e0074 || ~next_crc==32'h13b01f32;
            end
            if(catalog && !downloading) begin
                desc_n<=0; desc_bad<=0; desc_crc<='1; armed<=0; profile<=0;
            end
            if(catalog && cat_wr) begin
                if(cat_addr!={9'b0,desc_n} || desc_n>=131072) desc_bad<=1;
                desc_n<=desc_n+1'b1;
                desc_crc<=crc(desc_crc,cat_data);
            end
            if(downloading && !catalog && !fresh && !board_bad && !desc_bad) begin
                profile<=match;
                armed<=|match;
            end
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
    reg [1:0] pass[1:3];
    wire [1:0] final_probe=profile==9 ? 2'd3 : profile==10 ? 2'd2 : 2'd1;
    reg [14:0] received;
    reg [31:0] digest, expected;
    reg [55:0] collect;
    reg [2:0] tail_ticks;
    wire [3:1] arrivals=mounted & ~mounted_d;
    wire [3:1] todo=wanted & seen & usable & ~candidates;
    wire [1:0] probe=todo[1] ? 1 : todo[2] ? 2 : 3;
    wire [27:0] remaining=sizes[owner]-{number,14'b0};
    wire [14:0] useful=remaining>=16384 ? 15'd16384 : remaining[14:0];
    wire [14:0] rounded=(useful+15'd255) & 15'h7f00;
    wire [14:0] check_index={1'b0,number} + (owner==1 ? 15'd0 :
                             owner==2 ? (profile==2 ? 15'd6011 : 15'd11260) : 15'd18986) + check_base;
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
    // The page identity is stable throughout RECEIVE and TAIL. Borrow
    // exactly one cycle at the start of TAIL, before CHECK needs the CRC.
    reg [14:0] crc_word;
    wire read_crc=state==TAIL && tail_ticks==4;
    always @(posedge clk) begin
        crc_word<=check_index;
        entry<=pool[read_crc ? crc_word[14:2] : key_index];
        entry_valid<=!read_crc;
        if(!entry_valid)
            expected<=crc_word[14:2]==partial_word[14:2] ?
                partial[crc_word[1:0]*32 +: 32] : entry[crc_word[1:0]*32 +: 32];
        mounted_d<=mounted;
        done<=0; failed<=0;
        if(reset || fresh || (catalog && !downloading)) begin
            rd<=0; booted<=0; boot_ticks<=0; probing<=0; pass[1]<=0; pass[2]<=0; pass[3]<=0;
            present<=0; candidates<=0; seen<=0; usable<=0;
            owner<=1; number<=0;
            // A soft relaunch with an outstanding transaction must fail closed.
            state<=reset || state==IDLE ? IDLE : POISON;
        end else begin
            for(slot=1;slot<=3;slot=slot+1) if(arrivals[slot]) begin
                seen[slot]<=1;
                usable[slot]<=wanted[slot] && !seen[slot] && size=={36'b0,sizes[slot[1:0]]};
                present[slot]<=0;
            end
            if(hold && native_ready) begin
                boot_ticks<=boot_ticks+1'b1;
                if({4'd0,boot_ticks}==BOOT_LIMIT-1 || state==POISON ||
                   ((seen & wanted)==wanted && !(|todo) && state==IDLE)) begin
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
                    number<=booted ? page : {12'd0,pass[probe]};
                    read_ticks<=0; received<=0; bad<=0; digest<='1;
                    if(booted && {page,14'd0}>=sizes[bank]) begin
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
                        if(pass[owner]==final_probe) candidates[owner]<=1;
                        pass[owner]<=pass[owner]+1'b1;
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
