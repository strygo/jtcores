// Shared CPS-2 reader. A new image admission is independent of CPU reset.
// IOCTL 6 carries either a legacy catalog or the CPSM slot IDs. Disk 0 stays native.
module cps_slot_disk #(
    parameter integer BOOT_LIMIT=192000000, READ_LIMIT=48000000
)(
    input wire clk, reset, native_ready,
    input wire rom_wr, input wire [26:0] rom_addr, input wire [7:0] rom_data,
    input wire catalog, cat_wr, input wire [26:0] cat_addr, input wire [7:0] cat_data,
    input wire [6:1] mounted, input wire [63:0] size,
    input wire [6:1] ack, input wire wr, input wire [13:0] addr, input wire [7:0] data,
    output reg [6:1] rd, output wire [31:0] lba, output wire [5:0] blocks,
    output wire hold, output reg [6:1] present, output wire dynamic_mode, streaming,
    output wire [47:0] catalog_bus, input wire [31:0] catalog_q,
    output wire [1:0] page_group, output reg [16:0] stock_gain, output reg [3:0] stock_driver,
    output reg [3:0] profile, output reg device_mode,
    output wire raw, locked, output wire [15:0] domain,
    output wire [12:0] music_policy,
    output wire expanded, input wire port_cs, input wire [2:0] requested, applied_key, input wire [15:0] query_data, output wire mapped,
    input wire [15:0] cmd, output wire [2:0] cue_action,
    output wire [255:0] ff_play, ff_loops, output wire [127:0] controls,
    input wire [2:0] lookup, input wire [11:0] cue, output reg [127:0] entry,
    output reg entry_valid,
    input wire request, input wire [2:0] bank, input wire [13:0] page,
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
    reg [6:1] mounted_d;
    reg booted, probing, bad;
    reg board_bad, desc_bad, downloading, armed, hyper;
    reg [27:0] sizes[0:6];
    wire fresh=rom_wr && rom_addr==0;
    wire board_ok=profile!=0;
    wire [3:0] match;
    wire [23:0] ids;
    wire [31:0] legacy_routes;
    reg [47:0] record_ids;
    // One admission-time reduction, never on the live cue path.
    reg has_ids;
    assign streaming=has_ids;
    wire [6:1] arrivals=mounted & ~mounted_d;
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
    wire [3:0] decoded_binding, decoded_policy;
    wire [31:0] decoded_routes, route_sum;
    wire [16:0] decoded_gain;
    reg [3:0] binding, policy_id;
    reg [31:0] approved_routes;
    cps_device_binding device(.layout64(layout64),.layout128(layout128),
        .sound_sum(~sound_crc),.board_sum(~board_crc),.board_n(board_n),
        .contract(contract),.extended(extended),.binding(decoded_binding),.policy_id(decoded_policy),
        .routes(decoded_routes),.stock_gain(decoded_gain));
    // The 16-byte contract precedes eight bytes of identity. Decode it
    // while the identity arrives. Never admit a result sampled before
    // the last board write. Check the full identity at catalog close.
    always @(posedge clk) begin
        binding<=reset || rom_wr ? 4'd0 : decoded_binding;
        policy_id<=decoded_policy;
        approved_routes<=decoded_routes;
        stock_gain<=decoded_gain;
    end
    wire stock=profile==14;
    assign page_group=stock ? contract[57:56] : 0;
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
    wire [47:0] next_ids=device_match && binding==14 ? {contract[127:112],contract[95:64]} :
        {24'd0,raw_match || device_match ? contract[87:64] : ids};
    assign raw=profile==15;
    assign locked=raw && contract[40];
    assign domain=contract[63:48];
    wire [12:0] raw_rows=raw ? {units[4:0],8'd0} : 0;
    wire multi=raw && units==1;
    // Automatic drivers have no game query port. Use the same synchronous
    // directory read to look up the staged command before its handshake.
    wire automatic_board=profile>=9 && profile<=12;
    wire [11:0] probe_index=raw && !multi ? query_data[11:0] : {1'b0,applied_key==0 ? 3'd0 : applied_key-3'd1,query_data[7:0]};
    // The 68000 cannot issue a port query and a sound write together.
    // Reuse the directory read between command staging and handshake.
    wire [11:0] post_index={1'd0,requested-3'd1,cmd[7:0]};
    wire [11:0] lookup_index=automatic_board ? cmd[11:0] :
        (stock || (profile>=1 && profile<=7 && !port_cs)) ? post_index : probe_index;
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
    wire [6:1] wanted=stock ? {|record_ids[47:40],|record_ids[39:32],|record_ids[31:24],|id3,|id2,|id1} :
        raw ? {3'b0,|id3,|id2,|id1} : profile==1 ? 6'd7 : profile==2 ? 6'd3 : 6'd1;
    wire [14:0] check_base=stock ? 15'd3104 : raw ? (multi ? 15'd3104 : {raw_rows,2'b0}+15'd32) : profile==1 ? 15'd3104 :
        (profile==9 || profile==10) ? 15'd14368 : profile==8 || profile==2 ? 15'd2080 : 15'd1056;
    // One write port for the catalog and one synchronous read port shared
    // by cue lookup and the disk CRC. Keep the short final group separately.
    reg [127:0] pool[0:5119];
    reg write_pending;
    reg [12:0] write_address;
    reg [127:0] write_data;
    reg [119:0] shift;
    reg [127:0] partial;
    reg [14:0] partial_word;
    wire [127:0] next_row={cat_data,shift};
    wire [12:0] key_index=13'd8 + (profile<=2 || multi || stock ?
        {2'd0,lookup-3'd1,cue[7:0]} : {1'b0,cue});
    wire stream_wr;
    wire [12:0] stream_dest;
    wire [127:0] stream_row;
    wire [12:0] dest=stream_wr ? stream_dest : cat_addr[16:4];
    // Attach the validated codec/window to this cue only. A late or
    // rejected disk must never change the codec of another bank.
    wire [2:0] media_mode;
    wire [31:0] stock_actions;
    wire [7:0] wanted_id=owner==1 ? record_ids[7:0] :
                         owner==2 ? record_ids[15:8] : owner==3 ? record_ids[23:16] :
                         owner==4 ? record_ids[31:24] : owner==5 ? record_ids[39:32] : record_ids[47:40];
    cps_stock_media media(.id(wanted_id),.actions(stock_actions),.mode(media_mode));
    wire annotate=stock && stream_dest>=8 && stream_dest<1544 && |stream_row[27:0];
    wire [127:0] value=!stream_wr ? next_row : !annotate ? stream_row :
        {stream_row[127:32],media_mode,stock_driver==3 || stock_driver==9,stream_row[27:0]};
    wire meta_beat;
    cps_slot_map routing(.clk(clk),.profile(profile),.header_wr(meta_beat && number==0),
        .table_wr(stream_wr || (catalog && cat_wr && &cat_addr[3:0])),
        .addr(addr),.data(data),.dest(dest),.value(value),.ff_play(ff_play),
        .lookup(lookup_index),.cue_action(cue_action),
        .ff_loops(ff_loops),.controls(controls),.route_sum(route_sum));
    always @(posedge clk) begin
        // Indexed rows start at zero. Legacy catalogs keep their original
        // offsets, sharing the upper 48 KiB with the long ADX head.
        if(beat && refill) shift<={data,shift[119:8]};
        if(meta_beat && number==0) begin
            if(addr==342) first[owner]<=data[3:0];
            if(addr==343) audio[owner]<=data[3:0];
        end
        // Stage the complete write, including the bank address, before
        // driving the RAM array. The last beat drains during VERIFY or
        // earlier, before a page can be committed and read.
        write_pending<=pool_write && !reset && !fresh;
        write_address<=pool_addr;
        write_data<=pool_data;
        if(write_pending) pool[write_address]<=write_data;
        if(armed && streaming && !booted) begin
            if(arrivals[1]) sizes[1]<=size[27:0];
            if(arrivals[2]) sizes[2]<=size[27:0];
            if(arrivals[3]) sizes[3]<=size[27:0];
            if(arrivals[4]) sizes[4]<=size[27:0];
            if(arrivals[5]) sizes[5]<=size[27:0];
            if(arrivals[6]) sizes[6]<=size[27:0];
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
        if(reset || fresh || catalog) begin
            record_ids<=0; has_ids<=0; device_mode<=0; stock_driver<=0;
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
            if(downloading && !catalog && !rom_wr && !board_bad && !desc_bad) begin
                // Latch the stock driver alongside its profile. Keep the
                // board and descriptor comparisons off the live cue path.
                stock_driver<=!raw_match && device_match && binding==14 ? policy_id : 4'd0;
                device_mode<=device_match;
                profile<=raw_match ? 15 : device_match ? binding : match;
                record_ids<=next_ids;
                has_ids<=|next_ids;
                armed<=raw_match || device_match || |match;
            end
        end
    end

    // One transaction at a time. A lost ACK poisons the bus until reconfiguration.
    // The host does not tag replies, so a local timeout cannot authorize reuse.
    localparam IDLE=0, WAIT_ACK=1, RECEIVE=2, TAIL=3, CHECK=4, POISON=5, ISSUE=6,
               ADDRESS=7, VERIFY=8;
    reg [3:0] state;
    reg [6:1] seen, usable, candidates;
    reg [27:0] boot_ticks;
    reg [25:0] read_ticks;
    reg [2:0] owner;
    reg [13:0] number;
    // Index pages are authenticated at boot. Keep only their fingerprints
    // and fetch a 16 KiB checksum page on a miss. Audio never sees the
    // refill data. Both addresses include the directory before the CRCs.
    reg [3:0] first[1:6], audio[1:6];
    reg [14:0] crc_offset;
    reg [13:0] transfer;
    reg [14:0] useful;
    reg cached, refill;
    reg [5:0] tag;
    wire [12:0] rows=raw ? raw_rows : profile==9 || profile==10 ? 3584 : profile==8 ? 512 : 256;
    wire [27:0] extent=sizes[owner];
    wire [14:0] next_offset={rows,2'b0}+{1'b0,number}-{11'd0,audio[owner]};
    wire [5:0] key={owner,crc_offset[14:12]};
    wire miss=!probing && streaming && (!cached || tag!=key);
    wire [13:0] index_page={10'd0,first[owner]}+{11'd0,crc_offset[14:12]};
    reg [3:0] pass[1:6];
    wire [1:0] final_probe=profile==9 ? 2'd3 : profile==10 ? 2'd2 : 2'd1;
    reg [14:0] received;
    reg [31:0] digest, expected;
    reg [55:0] collect;
    reg [2:0] tail_ticks;
    wire [6:1] todo=wanted & seen & usable & ~candidates;
    wire [2:0] probe=streaming && todo[owner] && pass[owner]!=0 ? owner : todo[1] ? 1 : todo[2] ? 2 :
        todo[3] ? 3 : todo[4] ? 4 : todo[5] ? 5 : 6;
    // A refill is always a complete metadata page. Only the last audio
    // page can be short. Latch the transfer before asserting its request.
    wire [14:0] page_bytes=number==extent[27:14] ? {1'b0,extent[13:0]} : 15'd16384;
    wire [14:0] rounded=(useful+15'd255) & 15'h7f00;
    wire [14:0] check_index=streaming ? {3'b100,crc_offset[11:0]} :
                             {1'b0,number} + (owner==1 ? 15'd0 :
                             owner==2 ? (profile==2 ? 15'd6011 : 15'd11260) : 15'd18986) + check_base;
    assign lba={12'b0,transfer,6'b0};
    assign blocks=rounded[13:8]-1'b1;
    // Only a verified board and catalog can set booted, and either new
    // transfer clears it. Keep the CRC comparison off the player mux.
    assign dynamic_mode=booted;
    assign hold=armed && board_ok && !booted;
    assign accept=state==IDLE && booted && request && bank!=0 && present[bank];
    wire beat=wr && (state==RECEIVE || state==TAIL ||
                     (state==WAIT_ACK && ack[owner]));
    assign store=beat && !probing && !refill && &addr[2:0];
    assign word_addr=addr[13:3];
    assign word_data={data,collect};
    wire [3:0] meta_page;
    wire meta_last, meta_bad;
    assign meta_beat=beat && probing && streaming && hold && !catalog && !fresh && usable[owner];
    wire [31:0] expected_routes=stock ? stock_actions : device_mode ? approved_routes : legacy_routes;
    wire bad_policy;
    wire wrong_routes=(automatic_board || stock) && meta_last &&
                      (expected_routes==0 || route_sum!=expected_routes);
    // The address is stable throughout a transfer. Pipeline the lookup
    // during the SD read, independently of the final digest and decision.
    // Six banks of eight words avoid both a 64-way mux and another M10K.
    wire [31:0] mark[1:6];
    reg [31:0] fingerprint;
    reg invalid_page;
    wire reject=invalid_page || !usable[owner] || arrivals[owner];
    wire remember=state==CHECK && probing && streaming && !reject && pass[owner]!=0;
    wire [2:0] ordinal=pass[owner][2:0]-3'd1;
    genvar slot_id;
    generate
        for(slot_id=1;slot_id<=6;slot_id=slot_id+1) begin : fingerprints
            (* ramstyle = "logic" *) reg [31:0] words[0:7];
            reg [31:0] q;
            always @(posedge clk) begin
                if(remember && owner==slot_id) words[ordinal]<=~digest;
                q<=words[crc_offset[14:12]];
            end
            assign mark[slot_id]=q;
        end
    endgenerate
    always @(posedge clk) begin
        fingerprint<=mark[owner];
        // Sample only after the final permitted TAIL write. CHECK still
        // tests current disk presence, even on the commit edge.
        if(state==VERIFY)
            invalid_page<=bad || received!=rounded ||
                (probing && streaming ? (meta_bad || wrong_routes || (number==0 && bad_policy)) :
                 ~digest!=(refill ? fingerprint : expected));
    end
    wire admit=state==CHECK && probing && streaming && meta_last && !reject && hold;
    // Earlier launchers predate board revision selection.
    wire [3:0] prior_id=profile==1 ? 4'd8 : profile==4 ? 4'd3 : profile<=7 ? profile : 4'd0;
    cps_pack_policy policy(.clk(clk),.clear(reset || fresh || catalog),
        .strict(stock),.id(device_mode ? policy_id : prior_id),
        .header_wr(meta_beat && number==0),.addr(addr),.data(data),.commit(admit),
        .invalid(bad_policy),.cmd(cmd),.music_policy(music_policy));
    cps_slot_stream #(.PAGED(1)) parser(
        .clk(clk),.armed(armed),.begin_page(state==IDLE && hold),
        .beat(meta_beat),
        .commit(admit),.ordinal(pass[probe]),.profile(profile),.owner(owner),
        .raw_rows(raw_rows),.wanted(wanted_id),.size(sizes[owner]),.pool_base(13'd0),
        .addr(addr),.data(data),.digest(digest),.page(meta_page),.last(meta_last),
        .invalid(meta_bad),.bias(),.write(stream_wr),.dest(stream_dest),.row(stream_row));
    wire legacy_write=catalog && cat_wr && &cat_addr[3:0] && cat_addr<81920;
    wire pool_write=legacy_write || stream_wr || (beat && refill && &addr[3:0]);
    wire [12:0] pool_addr=refill ? {3'b100,addr[13:4]} :
                          catalog ? cat_addr[16:4] : stream_dest-13'd8;
    wire [127:0] pool_data=refill ? {data,shift} : value;
    wire upper_write=catalog && cat_wr && &cat_addr[1:0] && cat_addr>=81920 && cat_addr<131072;
    reg [14:0] crc_word;
    wire [14:0] upper_word=catalog ? cat_addr[16:2] : crc_word;
    assign catalog_bus={catalog || !streaming,upper_write,upper_word[13:0]-14'd4096,next_row[127:96]};
    integer slot;
    // The page identity is stable throughout RECEIVE and TAIL. Borrow
    // exactly one cycle at the start of TAIL, before CHECK needs the CRC.
    wire read_crc=state==TAIL && tail_ticks==4;
    always @(posedge clk) begin
        crc_word<=check_index;
        entry<=pool[read_crc ? crc_word[14:2] : streaming ? key_index-13'd8 : key_index];
        entry_valid<=!read_crc;
        if(!entry_valid)
            expected<=!streaming && crc_word[14:2]==partial_word[14:2] ?
                partial[crc_word[1:0]*32 +: 32] : !streaming && crc_word>=20480 ? catalog_q :
                entry[crc_word[1:0]*32 +: 32];
        mounted_d<=mounted;
        done<=0; failed<=0;
        if(reset || fresh || (catalog && !downloading)) begin
            rd<=0; booted<=0; boot_ticks<=0; probing<=0; pass[1]<=0; pass[2]<=0; pass[3]<=0;
            pass[4]<=0; pass[5]<=0; pass[6]<=0;
            present<=0; candidates<=0; seen<=0; usable<=0;
            owner<=1; number<=0; cached<=0; refill<=0;
            // A soft relaunch with an outstanding transaction must fail closed.
            state<=reset || state==IDLE ? IDLE : POISON;
        end else begin
            for(slot=1;slot<=6;slot=slot+1) if(arrivals[slot]) begin
                seen[slot]<=1;
                usable[slot]<=wanted[slot] && !seen[slot] &&
                    (streaming ? size>32768 && ~|size[63:28] : size=={36'b0,sizes[slot[2:0]]});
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
                    refill<=0;
                    state<=ADDRESS;
                end
                ADDRESS: begin
                    crc_offset<=next_offset;
                    if(!probing && ({number,14'd0}>=extent ||
                                   (streaming && number<{10'd0,audio[owner]}))) begin
                        failed<=1; present[owner]<=0; state<=IDLE;
                    end else state<=ISSUE;
                end
                ISSUE: begin
                    transfer<=miss ? index_page : number;
                    useful<=miss ? 15'd16384 : page_bytes;
                    refill<=miss;
                    if(miss) cached<=0;
                    read_ticks<=0; received<=0; bad<=0; digest<='1;
                    rd<=6'd1 << (owner-1'b1);
                    state<=WAIT_ACK;
                end
                WAIT_ACK: if(ack[owner]) begin rd<=0; state<=RECEIVE; end
                RECEIVE: if(!ack[owner]) begin tail_ticks<=4; state<=TAIL; end
                TAIL: if(tail_ticks==0) state<=VERIFY;
                      else tail_ticks<=tail_ticks-1'b1;
                VERIFY: state<=CHECK;
                CHECK: begin
                    state<=IDLE;
                    refill<=0;
                    if(reject) begin
                        usable[owner]<=0; present[owner]<=0;
                        failed<=!probing;
                    end else if(probing) begin
                        if(streaming ? admit : pass[owner]=={2'b0,final_probe}) begin
                            candidates[owner]<=1;
                        end
                        pass[owner]<=pass[owner]+1'b1;
                    end else if(refill) begin
                        tag<=key; cached<=1; state<=ISSUE;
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
