// Shared CPS-2 reader. A new image admission is independent of CPU reset.
// IOCTL 6 carries either a legacy catalog or the CPSM slot IDs. Disk 0 stays native.
module cps_slot_disk #(
    parameter integer BOOT_LIMIT=192000000, READ_LIMIT=48000000
)(
    input wire clk, reset, native_ready,
    input wire rom_wr, input wire [26:0] rom_addr, input wire [7:0] rom_data,
    input wire catalog, cat_wr, input wire [26:0] cat_addr, input wire [7:0] cat_data,
    input wire [3:1] mounted, input wire [63:0] size,
    input wire [3:1] ack, input wire wr, input wire [13:0] addr, input wire [7:0] data,
    output reg [3:1] rd, output wire [31:0] lba, output wire [5:0] blocks,
    output wire hold, output reg [3:1] present, output wire dynamic_mode, streaming,
    output reg [3:0] profile, output reg device_mode,
    input wire [1:0] applied_key, input wire [15:0] query_data, output reg mapped,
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
    reg [3:1] mounted_d;
    reg booted, probing, bad;
    reg board_bad, desc_bad, downloading, armed, hyper;
    reg [27:0] sizes[0:3];
    wire fresh=rom_wr && rom_addr==0;
    wire board_ok=profile!=0;
    wire [3:0] match;
    wire [23:0] ids;
    reg [23:0] record_ids;
    assign streaming=|record_ids;
    wire [3:1] arrivals=mounted & ~mounted_d;
    cps_slot_bindings bindings(.board_n(board_n),.board_sum(~board_crc),
        .desc_n(desc_n),.desc_sum(~desc_crc),.hyper(hyper),.profile(match),.keys(ids));
    wire [31:0] next_crc=crc(board_crc,rom_data);
    // CPSM4 binds the actual launch to a checked board layout, independently
    // of the program revision. The two approved envelopes locate the
    // same 256 KiB sound region after either 4 or 8 MiB of main code.
    reg [31:0] layout_crc, sound_crc;
    reg extended;
    reg [63:0] identity;
    reg [127:0] contract;
    wire [26:0] sound_base=extended ? 27'h800080 : 27'h400040;
    wire [31:0] next_sound=crc(rom_addr==sound_base ? 32'hffffffff : sound_crc,rom_data);
    wire compatible=extended ?
        board_n==27'h5842080 && (~sound_crc==32'h3668bb9f || ~sound_crc==32'h39dcefcf) :
        board_n==27'h2c42040 && layout_crc==32'h9126fbe6 &&
            (~sound_crc==32'hf4b0729e || ~sound_crc==32'hfb0426ce);
    wire device_match=compatible && desc_n==24 &&
        contract==128'h0000010000030801000301044d535043 &&
        identity=={~board_crc,5'b0,board_n};
    // A synchronous one-bit mirror avoids contention with the streaming
    // lookup/CRC port. A bank is visible only after its complete admission.
    reg playable[0:767];
    wire [9:0] probe_index={applied_key==0 ? 2'd0 : applied_key-2'd1,query_data[7:0]};
    always @(posedge clk) begin
        if(stream_wr && stream_dest>=8 && stream_dest<776)
            playable[stream_dest[9:0]-10'd8]<=|stream_row[31:0];
        mapped<=applied_key!=0 && query_data<256 && playable[probe_index];
        if(rom_wr && rom_addr==63) layout_crc<=~next_crc;
        if(rom_wr && rom_addr==127) extended<=~next_crc==32'h3bb90bc3;
        if(rom_wr && rom_addr>=sound_base && rom_addr<sound_base+27'h40000)
            sound_crc<=next_sound;
        if(catalog && cat_wr) begin
            if(cat_addr<16) contract<={cat_data,contract[127:8]};
            else if(cat_addr<24) identity<={cat_data,identity[63:8]};
        end
    end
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
    wire stream_wr;
    wire [12:0] stream_dest;
    wire [127:0] stream_row;
    wire [12:0] dest=stream_wr ? stream_dest : cat_addr[16:4];
    wire [127:0] value=stream_wr ? stream_row : next_row;
    // The FFEX bitmap is used only after boot. Register its small write
    // port before the 256-way decode, independent of the pool address path.
    reg ff_wr, ff_track, ff_loop;
    reg [7:0] ff_index;
    always @(posedge clk) begin
        ff_wr<=0;
        if(ff_wr) begin
            ff_play[ff_index]<=ff_track;
            ff_loops[ff_index]<=ff_loop;
        end
        if(stream_wr || (catalog && cat_wr && &cat_addr[3:0])) begin
            pool[dest]<=value;
            // Each accepted FFEX bank overwrites the full 01xx bitmap.
            ff_wr<=dest>=264 && dest<520;
            ff_index<=dest[7:0]-8'd8;
            ff_track<=|value[31:0];
            ff_loop<=|value[119:96];
        end
        if(armed && streaming && !booted) begin
            if(arrivals[1]) sizes[1]<=size[27:0];
            if(arrivals[2]) sizes[2]<=size[27:0];
            if(arrivals[3]) sizes[3]<=size[27:0];
        end
        if(catalog && cat_wr) begin
            shift<={cat_data,shift[119:8]};
            if(&cat_addr[1:0]) begin
                partial[cat_addr[3:2]*32 +: 32]<=next_row[127:96];
                partial_word<=cat_addr[16:2];
            end
            case(cat_addr)
                19: sizes[1]<=next_row[123:96];
                55: sizes[2]<=next_row[123:96];
                91: sizes[3]<=next_row[123:96];
                default: ;
            endcase
        end
        if(reset || fresh || catalog) begin record_ids<=0; device_mode<=0; end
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
            if(downloading && !catalog && !rom_wr && !board_bad && !desc_bad) begin
                device_mode<=device_match;
                profile<=device_match ? 4'd1 : match;
                record_ids<=device_match ? contract[87:64] : ids;
                armed<=device_match || |match;
            end
        end
    end

    // One transaction at a time. A lost ACK poisons the bus until reconfiguration.
    // The host does not tag replies, so a local timeout cannot authorize reuse.
    localparam IDLE=0, WAIT_ACK=1, RECEIVE=2, TAIL=3, CHECK=4, POISON=5;
    reg [2:0] state;
    reg [3:1] seen, usable, candidates;
    reg [27:0] boot_ticks;
    reg [25:0] read_ticks;
    reg [1:0] owner;
    reg [13:0] number;
    reg [14:0] bias[1:3];
    reg [3:0] pass[1:3];
    wire [1:0] final_probe=profile==9 ? 2'd3 : profile==10 ? 2'd2 : 2'd1;
    reg [14:0] received;
    reg [31:0] digest, expected;
    reg [55:0] collect;
    reg [2:0] tail_ticks;
    wire [3:1] todo=wanted & seen & usable & ~candidates;
    wire [1:0] probe=streaming && todo[owner] && pass[owner]!=0 ? owner : todo[1] ? 1 : todo[2] ? 2 : 3;
    wire [27:0] remaining=sizes[owner]-{number,14'b0};
    wire [14:0] useful=remaining>=16384 ? 15'd16384 : remaining[14:0];
    wire [14:0] rounded=(useful+15'd255) & 15'h7f00;
    wire [14:0] check_index=streaming ? bias[owner]+{1'b0,number} :
                             {1'b0,number} + (owner==1 ? 15'd0 :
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
    wire [3:0] meta_page;
    wire [14:0] new_bias;
    wire meta_last, meta_bad;
    wire reject=bad || received!=rounded || !usable[owner] ||
        (probing && streaming ? meta_bad : ~digest!=expected);
    wire [7:0] wanted_id=owner==1 ? record_ids[7:0] :
                         owner==2 ? record_ids[15:8] : record_ids[23:16];
    wire admit=state==CHECK && probing && streaming && meta_last && !reject && hold;
    cps_slot_stream parser(
        .clk(clk),.armed(armed),.begin_page(state==IDLE && hold),
        .beat(beat && probing && streaming && hold && !catalog && !fresh && usable[owner]),
        .commit(admit),.ordinal(pass[probe]),.profile(profile),.owner(owner),
        .wanted(wanted_id),.size(sizes[owner]),.pool_base(check_base[14:2]),
        .addr(addr),.data(data),.digest(digest),.page(meta_page),.last(meta_last),
        .invalid(meta_bad),.bias(new_bias),.write(stream_wr),.dest(stream_dest),.row(stream_row));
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
            expected<=!streaming && crc_word[14:2]==partial_word[14:2] ?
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
                usable[slot]<=wanted[slot] && !seen[slot] &&
                    (streaming ? size>32768 && ~|size[63:28] : size=={36'b0,sizes[slot[1:0]]});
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
                    number<=booted ? page : {10'd0,streaming ? meta_page : pass[probe]};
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
                    if(reject) begin
                        usable[owner]<=0; present[owner]<=0;
                        failed<=!probing;
                    end else if(probing) begin
                        if(streaming ? admit : pass[owner]=={2'b0,final_probe}) begin
                            candidates[owner]<=1;
                            bias[owner]<=new_bias;
                        end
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
