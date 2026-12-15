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
    output wire raw, locked, output wire [15:0] domain,
    output wire [12:0] music_policy,
    output wire expanded, input wire port_cs, input wire [1:0] requested, applied_key, input wire [15:0] query_data, output wire mapped,
    input wire [15:0] cmd, output wire [2:0] cue_action,
    output wire [255:0] ff_play, ff_loops, output wire [127:0] controls,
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
    wire [31:0] legacy_routes;
    reg [23:0] record_ids;
    assign streaming=|record_ids;
    wire [3:1] arrivals=mounted & ~mounted_d;
    cps_slot_bindings bindings(.board_n(board_n),.board_sum(~board_crc),
        .desc_n(desc_n),.desc_sum(~desc_crc),.hyper(hyper),.profile(match),.keys(ids),.legacy_routes(legacy_routes));
    wire [31:0] next_crc=crc(board_crc,rom_data);
    // CPSM4 uses only the sound span in the reviewed header. Capture
    // both header lengths before the first possible sound byte.
    reg [31:0] layout64, layout128, sound_crc;
    reg [15:0] sound_start, sound_end;
    wire extended;
    assign expanded=device_mode && extended;
    reg [63:0] identity;
    reg [127:0] contract;
    wire [3:0] binding, policy_id;
    wire [31:0] approved_routes, route_sum;
    cps_device_binding device(.layout64(layout64),.layout128(layout128),
        .sound_sum(~sound_crc),.board_sum(~board_crc),.board_n(board_n),
        .contract(contract),.extended(extended),.binding(binding),.policy_id(policy_id),.routes(approved_routes));
    wire [26:0] sound_base={1'b0,sound_start,10'b0}+(extended ? 27'd128 : 27'd64);
    wire [26:0] sound_limit={1'b0,sound_end,10'b0}+(extended ? 27'd128 : 27'd64);
    wire [31:0] next_sound=crc(rom_addr==sound_base ? 32'hffffffff : sound_crc,rom_data);
    wire device_match=|binding && desc_n==24 && sound_start!=0 && sound_end>sound_start &&
        sound_limit<=board_n && identity=={~board_crc,5'b0,board_n};
    // CPSM5: no title decoder. The launcher binds the actual board and
    // ordered disk identities. Only contiguous slots may be declared.
    reg [31:0] prefix_crc;
    wire [7:0] units=contract[95:88];
    wire [7:0] id1=contract[71:64], id2=contract[79:72], id3=contract[87:80];
    wire raw_match=desc_n==24 && contract[39:0]==40'h054d535043 &&
        contract[47:41]==0 && contract[63:48]!=0 && id1!=0 &&
        (id2!=0 || id3==0) && id1!=id2 && id1!=id3 && (id2==0 || id2!=id3) &&
        units>=1 && units<=16 && (id2==0 || (units==1 && !contract[40])) &&
        contract[127:96]==~prefix_crc && board_n!=0 && identity=={~board_crc,5'b0,board_n};
    assign raw=profile==15;
    assign locked=raw && contract[40];
    assign domain=contract[63:48];
    wire [12:0] raw_rows=raw ? {units[4:0],8'd0} : 0;
    wire multi=raw && units==1;
    // Automatic drivers have no game query port. Use the same synchronous
    // directory read to look up the staged command before its handshake.
    wire automatic_board=profile>=9 && profile<=12;
    wire [11:0] probe_index=raw && !multi ? query_data[11:0] : {2'b0,applied_key==0 ? 2'd0 : applied_key-2'd1,query_data[7:0]};
    // The 68000 cannot issue a port query and a sound write together.
    // Reuse the directory read between command staging and handshake.
    wire [11:0] post_index={2'd0,requested-2'd1,cmd[7:0]};
    wire [11:0] lookup_index=automatic_board ? cmd[11:0] :
        (profile>=1 && profile<=7 && !port_cs) ? post_index : probe_index;
    reg query_valid;
    assign mapped=query_valid && cue_action[1];
    always @(posedge clk) begin
        query_valid<=applied_key!=0 && {1'b0,query_data}<(raw ? {4'd0,raw_rows} : 17'd256);
        if(rom_wr) case(rom_addr)
            0: sound_start[7:0]<=rom_data;
            1: sound_start[15:8]<=rom_data;
            2: sound_end[7:0]<=rom_data;
            3: sound_end[15:8]<=rom_data;
            63: layout64<=~next_crc;
            127: layout128<=~next_crc;
            default: ;
        endcase
        if(rom_wr && rom_addr>=sound_base && rom_addr<sound_limit)
            sound_crc<=next_sound;
        if(catalog && cat_wr) begin
            if(cat_addr==11) prefix_crc<=crc(desc_crc,cat_data);
            if(cat_addr<16) contract<={cat_data,contract[127:8]};
            else if(cat_addr<24) identity<={cat_data,identity[63:8]};
        end
    end
    wire [3:1] wanted=raw ? {|id3,|id2,|id1} : profile==1 ? 3'b111 : profile==2 ? 3'b011 : 3'b001;
    wire [14:0] check_base=raw ? (multi ? 15'd3104 : {raw_rows,2'b0}+15'd32) : profile==1 ? 15'd3104 :
        (profile==9 || profile==10) ? 15'd14368 : profile==8 || profile==2 ? 15'd2080 : 15'd1056;
    // One write port for the catalog and one synchronous read port shared
    // by cue lookup and the disk CRC. Keep the short final group separately.
    reg [127:0] pool[0:8191];
    reg [119:0] shift;
    reg [127:0] partial;
    reg [14:0] partial_word;
    wire [127:0] next_row={cat_data,shift};
    wire [12:0] key_index=13'd8 + (profile<=2 || multi ?
        {3'd0,lookup-2'd1,cue[7:0]} : {1'b0,cue});
    wire stream_wr;
    wire [12:0] stream_dest;
    wire [127:0] stream_row;
    wire [12:0] dest=stream_wr ? stream_dest : cat_addr[16:4];
    wire [127:0] value=stream_wr ? stream_row : next_row;
    wire meta_beat;
    cps_slot_map routing(.clk(clk),.profile(profile),.header_wr(meta_beat && number==0),
        .table_wr(stream_wr || (catalog && cat_wr && &cat_addr[3:0])),
        .addr(addr),.data(data),.dest(dest),.value(value),.ff_play(ff_play),
        .lookup(lookup_index),.cue_action(cue_action),
        .ff_loops(ff_loops),.controls(controls),.route_sum(route_sum));
    always @(posedge clk) begin
        if(stream_wr || (catalog && cat_wr && &cat_addr[3:0])) pool[dest]<=value;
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
                profile<=raw_match ? 15 : device_match ? binding : match;
                record_ids<=raw_match || device_match ? contract[87:64] : ids;
                armed<=raw_match || device_match || |match;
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
    assign meta_beat=beat && probing && streaming && hold && !catalog && !fresh && usable[owner];
    wire [31:0] expected_routes=device_mode ? approved_routes : legacy_routes;
    wire bad_policy;
    wire wrong_routes=automatic_board && meta_last &&
                      (expected_routes==0 || route_sum!=expected_routes);
    wire reject=bad || received!=rounded || !usable[owner] ||
        (probing && streaming ? (meta_bad || wrong_routes || (number==0 && bad_policy)) : ~digest!=expected);
    wire [7:0] wanted_id=owner==1 ? record_ids[7:0] :
                         owner==2 ? record_ids[15:8] : record_ids[23:16];
    wire admit=state==CHECK && probing && streaming && meta_last && !reject && hold;
    // Earlier launchers predate board revision selection.
    wire [3:0] prior_id=profile==1 ? 4'd8 : profile==4 ? 4'd3 : profile<=7 ? profile : 4'd0;
    cps_pack_policy policy(.clk(clk),.clear(reset || fresh || catalog),
        .id(device_mode ? policy_id : prior_id),
        .header_wr(meta_beat && number==0),.addr(addr),.data(data),.commit(admit),
        .invalid(bad_policy),.cmd(cmd),.music_policy(music_policy));
    cps_slot_stream parser(
        .clk(clk),.armed(armed),.begin_page(state==IDLE && hold),
        .beat(meta_beat),
        .commit(admit),.ordinal(pass[probe]),.profile(profile),.owner(owner),
        .raw_rows(raw_rows),.wanted(wanted_id),.size(sizes[owner]),.pool_base(check_base[14:2]),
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
