// CPS3 boot parser. Only the fixed slot directory and its page checks
// are read. The disk controller publishes a slot after its last good page.
module cps_slot_stream #(
    // Early boards supply a qualified command policy at their integration
    // boundary. The default CPS-2 build cannot opt in by mounting a file.
    parameter EARLY = 0, parameter PAGED = 0
) (
    input wire clk, armed, begin_page, beat, commit,
    input wire [3:0] ordinal, profile,
    input wire [(PAGED ? 2 : 1):0] owner, input wire [7:0] wanted,
    input wire [27:0] size, input wire [12:0] pool_base, raw_rows,
    input wire [13:0] addr, input wire [7:0] data, input wire [31:0] digest,
    output wire [3:0] page, output wire last, invalid,
    output wire [14:0] bias,
    output wire write, output wire [12:0] dest, output wire [127:0] row
);
    reg [119:0] shift;
    assign row={data,shift};
    reg [31:0] sums[0:7], header_crc;
    reg [3:0] first, audio, pages;
    reg [13:0] used;
    reg rejected;
    wire stock=!EARLY && profile==14;
    wire pcm=stock && wanted==35;
    wire tagged_adx=stock && wanted==38;
    wire latch=EARLY && profile==13;
    wire early=latch || (EARLY && profile==14);
    reg [24:0] tail;
    wire voices=profile==9 || profile==10;
    wire strider=profile==13;
    wire supplement=profile==11 || profile==12;
    // A direct client owns cue semantics. Still check every physical row,
    // including alignment, page bounds, ADX geometry and loop limits.
    wire raw=|raw_rows;
    wire [12:0] rows=raw ? raw_rows : voices ? 3584 : profile==8 ? 512 : 256;
    wire [14:0] audio_pages={1'b0,size[27:14]}+{14'd0,|size[13:0]}-{11'd0,audio};
    // Geometry settles between the locator and header CRC, 44 bytes apart.
    reg [12:0] groups;
    always @(posedge clk)
        groups<=audio_pages[14:2]+{12'd0,|audio_pages[1:0]};
    wire [13:0] origin={1'b0,pool_base}+used;
    wire [13:0] limit={1'b0,rows}+{1'b0,groups};
    // Latch the request at issue. Keep the disk selection mux off the
    // per-byte address decoder and the page acceptance path.
    reg [2:0] part;
    reg header;
    reg [31:0] page_crc;
    wire [2:0] requested=ordinal[2:0]-1'b1;
    always @(posedge clk) begin
        if(begin_page) begin
            part<=requested;
            header<=ordinal==0;
        end
        page_crc<=sums[part];
    end
    wire [12:0] item={part,addr[13:4]};
    wire direct=item<rows;
    wire [12:0] slot_offset=(profile<=2 || early || stock || (raw && rows==256)) ? {2'b0,3'(owner)-3'd1,8'b0} : 0;
    assign page=ordinal==0 ? 0 : first+{1'b0,requested};
    assign last=!header && {1'b0,part}+4'd1==pages;
    assign invalid=rejected || (!header && ~digest!=page_crc);
    assign bias={origin[12:0],2'b0}-{11'd0,audio};
    assign write=beat && !header && &addr[3:0] && {1'b0,item}<limit && (!PAGED || direct);
    assign dest=direct ? 13'd8+slot_offset+item : origin[12:0]+item-rows;

    // Validate one 24-bit offset every four bytes. 64 is 1 modulo 9.
    // The extra factor is 2 for mono frames and 4 for stereo frames.
    wire [23:0] field=row[119:96];
    reg [7:0] folded;
    reg check_align;
    wire [23:0] length=row[55:32], lo=row[87:64], hi=row[119:96];
    wire [28:0] finish={1'b0,row[27:0]}+{5'b0,length};
    wire ff=(item>=320 && item<=329) || item==332 || (item>=336 && item<=341) ||
        item==343 || item==344 || (wanted==9 ?
        item==309 || item==368 || item==369 || (item>=372 && item<=376) || (item>=378 && item<=382) :
        item>=370 && item<=382);
    wire fighter_allowed, fighter_stop;
    cps_slot_routes permissions(.profile(profile),.code({3'b0,item}),.recording(wanted),.expanded(1'b0),
        .native_song(),.optional_song(),.fallback(),.alias_hit(),.canonical(),.verb(),
        .allowed(fighter_allowed),.stop_ok(fighter_stop));
    wire allowed=profile==8 ? ff : fighter_allowed;
    // The Z80 suppresses precisely these 66 commands. A partial bank would
    // silence an unserved native cue. Reject it before advertising any choice.
    localparam [255:0] STRIDER_PLAY=256'hffff000fff00000001f60000000000000000000002ff6fffff;
    wire strider_stop=item==23 || item==32 || item==34 || item==35;
    wire stop_ok=strider ? strider_stop : fighter_stop;
    wire empty=row[31:0]==0;
    // Empty automatic rows may independently stop or suppress. The board
    // binding verifies every action, including the untouched native rows.
    wire automatic_board=supplement || voices || stock;
    wire strider_bad=STRIDER_PLAY[item[7:0]] ? empty :
                     !empty || row[121:120]!={2{strider_stop}};
    wire malformed=empty ? (|row[119:32] || |row[127:122] ||
        (!raw && !early && !automatic_board && ((row[121] && !stop_ok) || (row[120] && !(profile==8 || stop_ok))))) :
        (|row[31:28] || |row[5:0] || row[27:14] < {10'd0,audio} ||
         (stock && (row[125] || ((pcm || tagged_adx)!=(row[123:122]==3)) || (pcm && row[124]))) ||
         finish>{1'b0,size} || length==0 || row[63] || row[95] || row[121] || (!raw && !early && !row[120]) ||
         (!row[125] && (length[1] || lo[1] || hi[1])) ||
         (hi==0 ? (lo!=0 || |row[127:126]) : (lo>=hi || hi>length)) ||
         (row[124] && (row[125] || &tail || {1'b0,hi}+tail>{1'b0,length} ||
                       {1'b0,lo}+tail>={1'b0,hi})));
    always @(posedge clk) begin
        if(!armed || PAGED) used<=0;
        else if(commit) used<=used+{1'b0,groups};
        check_align<=0;
        if(begin_page) rejected<=0;
        if(check_align) case(folded)
            0,9,18,27,36,45,54,63,72,81,90,99,108,117,126,135,144,
            153,162,171,180,189,198,207,216,225,234,243,252: ;
            default: rejected<=1;
        endcase
        if(beat) begin
            shift<=row[127:8];
            if(header) begin
                case(addr)
                    7: if(row[127:64]!=64'h1000000141325043) rejected<=1;
                    143: if(early && row[127:96]!=(latch ? 32'h00800180 : 32'h00f18000))
                        rejected<=1;
                    297: begin
                        tail<=25'd8100;
                        if(raw && row[127:112]!=7200) tail<=25'h1ffffff;
                        if(early || stock) case(row[127:112])
                            0: tail<=25'h1ffffff;
                            7200: tail<=25'd8100;
                            44096: tail<=25'd49608;
                            48000: tail<=25'd54000;
                            49696: if(stock) tail<=25'd55908; else rejected<=1;
                            default: rejected<=1;
                        endcase
                    end
                    351: begin
                        first<=row[51:48]; audio<=row[59:56];
                        pages<=row[59:56]-row[51:48];
                        if(row[31:0]!=32'h33535043 || row[39:32]!=wanted ||
                           (early && (latch ? (wanted<16 || wanted>32 || wanted==25) : wanted!=25)) ||
                           (raw ? |row[47:41] : row[47:40]!={7'b0,voices || supplement}) || row[55:48]<(latch || (stock && wanted==42) ? 1 : 2) || row[55:48]>6 ||
                           row[63:56]<=row[55:48] || row[63:56]>row[55:48]+8 ||
                           row[95:64]!={19'd0,rows} || row[127:96]!={4'b0,size})
                            rejected<=1;
                    end
                    391: if(stock && row[127:64]!=(pcm ? 64'd1 : tagged_adx ? 64'd2 : 64'd0)) rejected<=1;
                    392: header_crc<=~digest;
                    395: if(header_crc!=row[127:96] || {10'b0,audio,14'b0}>=size ||
                            origin+{1'b0,groups}>8192 ||
                            limit>{pages,10'b0} || limit<={pages-1'b1,10'b0}) rejected<=1;
                    default: if(addr>=352 && addr<384 && &addr[1:0])
                        sums[addr[4:2]]<=row[127:96];
                endcase
            end else if(direct) begin
                if(&addr[1:0] && |addr[3:2]) begin
                    folded<={2'b0,field[5:0]}+{2'b0,field[11:6]}+
                            {2'b0,field[17:12]}+{2'b0,field[23:18]};
                    check_align<=!pcm;
                    if(field[0]) rejected<=1;
                end
                if(&addr[3:0] && (malformed || (!raw && !early && (strider ? strider_bad :
                    (!automatic_board && |row && !allowed))))) rejected<=1;
            end
        end
    end
endmodule

// A single synchronous read serves either game queries or the automatic
// driver. The disk must pass all integrity checks before releasing reset.
// Route checks cover CP2A bytes 140-183 and STOP/PLAY/suppress per cue.
// Offsets, gain, loops and audio have separate integrity checks.
module cps_slot_map(
    input wire clk, header_wr, table_wr, input wire [3:0] profile,
    input wire [13:0] addr, input wire [7:0] data,
    input wire [12:0] dest, input wire [127:0] value,
    input wire [11:0] lookup, output reg [2:0] cue_action,
    output reg [255:0] ff_play, ff_loops,
    output reg [127:0] controls, output wire [31:0] route_sum
);
    wire stock=profile==14;
    wire companion=profile>=9 && profile<=12;
    wire wide=profile==9 || profile==10;
    wire [2:0] action={value[121], |value[31:0], value[120]};
    reg [2:0] directory[0:4095];
    reg pending, high, low;
    reg [7:0] index;
    reg route_pending;
    reg [2:0] staged;
    reg [31:0] checksum;
    assign route_sum=~checksum;
    function automatic [31:0] step(input [31:0] prev, input [7:0] b);
        integer i;
        begin
            step=prev ^ {24'b0,b};
            for(i=0;i<8;i=i+1)
                step=(step>>1) ^ (step[0] ? 32'hedb88320 : 32'b0);
        end
    endfunction
    always @(posedge clk) begin
        // Write legacy catalogs as well. Their profile is known only at
        // the end of the download, when the whole catalog CRC matches.
        if(table_wr && dest>=8 && dest<4104)
            directory[dest[11:0]-12'd8]<=action;
        cue_action<=directory[lookup];

        // FFEX and Strider use separate banks for replay tickets.
        pending<=table_wr && (profile==13 ? dest>=8 && dest<264 : dest>=264 && dest<520);
        if(table_wr) begin
            index<=dest[7:0]-8'd8;
            high<=|value[31:0];
            low<=|value[119:96];
        end
        if(pending) begin
            ff_play[index]<=high;
            ff_loops[index]<=low;
        end
        route_pending<=(stock || companion) && table_wr && dest>=8 && dest<(stock ? 1544 : wide ? 3592 : 264);
        if(table_wr) staged<=action;
        if((stock || companion) && header_wr && addr>=140 && addr<(stock ? 298 : 184)) begin
            checksum<=step(addr==140 ? 32'hffffffff : checksum,data);
            if(addr>=168) controls<={data,controls[127:8]};
        end else if(route_pending) checksum<=step(checksum,{5'd0,staged});
    end
endmodule

// Load the selected board's CPMD 2 masks while the first disk page is
// already passing through. Capture only once, after a complete admission.
// Every other disk must independently satisfy the same board fingerprint.
module cps_pack_policy(
    input wire clk, clear, header_wr, commit, strict,
    input wire [3:0] id, input wire [13:0] addr, input wire [7:0] data,
    input wire [15:0] cmd,
    output wire invalid, output wire [12:0] music_policy
);
    wire enabled=|id;
    wire [31:0] approved;
    cps_policy_fingerprint trust(.id(id),.approved(approved));
    reg [31:0] magic, expected, body, record_sum;
    reg [7:0] version;
    reg [15:0] length;
    reg malformed, loaded;
    reg [7:0] songs[0:31], optional_rows[0:31], backing[0:31];
    reg [15:0] delta;
    wire json_byte={2'd0,addr}<16'd524+length;
    wire selected=addr[13:7]=={3'b001,id};
    function automatic [31:0] step(input [31:0] prev, input [7:0] b);
        integer i;
        begin
            step=prev ^ {24'b0,b};
            for(i=0;i<8;i=i+1)
                step=(step>>1) ^ (step[0] ? 32'hedb88320 : 32'b0);
        end
    endfunction
    assign invalid=enabled && (malformed || (strict && version!=2) ||
                   (version!=0 && (length==0 || ~body!=expected)) ||
                   (version==1 && length>3572) ||
                   (version==2 && (length>1524 || ~record_sum!=approved || approved==0)));
    // Native commands and aliases occupy disjoint ranges. Share the
    // synchronous song lookup. The command is staged before the handshake.
    wire [15:0] base=cmd-delta;
    wire [7:0] index=cmd<256 ? cmd[7:0] : base[7:0];
    reg [7:0] song_byte, optional_byte, backing_byte;
    wire normal=cmd<256;
    wire alias_hit=delta!=0 && base<256 && song_byte[index[2:0]];
    assign music_policy={loaded,normal && song_byte[index[2:0]],
        normal && optional_byte[index[2:0]],normal && backing_byte[index[2:0]],
        alias_hit,base[7:0]};
    always @(posedge clk) begin
        song_byte<=songs[index[7:3]];
        optional_byte<=optional_rows[index[7:3]];
        backing_byte<=backing[index[7:3]];
        if(clear) loaded<=0;
        else if(enabled && commit && version==2 && !invalid) loaded<=1;
        if(header_wr && enabled) begin
            if(addr==0) begin
                malformed<=0;
                body<=32'hffffffff;
                record_sum<=32'hffffffff;
            end
            if(addr>=512 && addr<516) magic<={data,magic[31:8]};
            if(addr==516) begin
                version<=data;
                // Original CPS3 media can have an entirely empty CPMD area.
                if(data==0 ? magic!=0 : (magic!=32'h444d5043 || data>2)) malformed<=1;
            end
            if(addr==517 && |data) malformed<=1;
            if(addr>=518 && addr<4096 && version==0 && |data) malformed<=1;
            if(addr==518 || addr==519) length<={data,length[15:8]};
            if(addr>=520 && addr<524) expected<={data,expected[31:8]};
            if(addr>=524 && addr<4096) begin
                if(version==2 || (version==1 && json_byte)) body<=step(body,data);
                if(version==2 && addr<2048 && (json_byte)==(data==0)) malformed<=1;
                if(version==1 && !json_byte && data!=0) malformed<=1;
            end
            if(selected && version==2) begin
                record_sum<=step(record_sum,data);
                if(!loaded) case(addr[6:5])
                    0: songs[addr[4:0]]<=data;
                    1: optional_rows[addr[4:0]]<=data;
                    2: backing[addr[4:0]]<=data;
                    3: if(addr[4:0]<2) delta<={data,delta[15:8]};
                endcase
            end
        end
    end
endmodule

// Generated by cpsplus.evolution.shared.fighter_bindings
module cps_slot_routes(
    input wire [3:0] profile, input wire [15:0] code,
    input wire [7:0] recording, input wire expanded,
    output wire native_song, optional_song, fallback, alias_hit, allowed, stop_ok,
    output wire [7:0] canonical, output reg [3:0] verb
);
    reg [255:0] songs, extensions, defaults, stops, permissions;
    reg [15:0] offset;
    wire [15:0] original=code-offset;
    assign canonical=original[7:0];
    assign alias_hit=offset!=0 && original<256 && songs[canonical];
    assign native_song=code<256 && songs[code[7:0]];
    assign optional_song=code<256 && extensions[code[7:0]];
    assign fallback=code<256 && defaults[code[7:0]];
    assign allowed=native_song || (optional_song && permissions[code[7:0]]);
    assign stop_ok=code<256 && stops[code[7:0]];
    always @* begin
        permissions=0;
        case(recording)
            1,3,2: permissions=256'h0000000100000000000000000000000000000000000000000000000000000000;
            8: permissions=256'h0000000003800000000000000000000000000000000000000000000000000000;
            7: permissions=256'h000000000000000000000000000000000000000000000000a000000000000000;
            default: ;
        endcase
        songs=0; extensions=0; defaults=0; stops=0; offset=0;
        case(profile)
            1: begin
                songs=256'h00000000007c000200000000000000000000000000000000fefffffffffffffe;
                extensions=256'h0000000103800000000000000000000000000000000000000000000000000000;
                if(expanded) defaults=256'h0000000103800000000000000000000000000000000000000000000000000000;
            end
            2: begin
                songs=256'h00000000000000000000000000000000000000000000000047fffffffffffffe;
            end
            3,4: begin
                songs=256'h00000000007c000200000000000000000000000000000000fefffffffffffffe;
                extensions=256'h0000000100000000000000000000000000000000000000000000000000000000;
            end
            5: begin
                songs=256'h000000000000000000000000000000000000000000000000001e0037fffffffe;
            end
            6: begin
                songs=256'h00000000000000000000000000000000000000000000000047fffffffffffffe;
                extensions=256'h000000000000000000000000000000000000000000000000a000000000000000;
                defaults=256'h0000000000000000000000000000000000000000000000002000000000000000;
                stops=256'h000000000000000000000000000000000000000000000000c000000000000000;
            end
            7: begin
                songs=256'h00000000007c000200000000000000000000000000000000fefffffffffffffe;
                extensions=256'h0000000003800000000000000000000000000000000000000000000000000000;
                offset=16'd511;
            end
            default: ;
        endcase
        verb=0;
        case(profile)
            1,3,4,7: case(code)
                16'hff00: verb=2;
                16'hff05: verb=2;
                16'hff07: verb=4;
                16'hff0e: verb=15;
                16'hff0f: verb=7;
                default: ;
            endcase
            2,6: case(code)
                16'hff00: verb=2;
                16'hff05: verb=2;
                16'hff06: verb=4;
                16'hff07: verb=4;
                16'hff0e: verb=15;
                16'hff0f: verb=7;
                default: ;
            endcase
            5: case(code)
                16'hff00: verb=2;
                16'hff07: verb=4;
                16'hff0e: verb=15;
                16'hff0f: verb=7;
                default: ;
            endcase
            default: ;
        endcase
    end
endmodule

module cps_policy_fingerprint(input wire [3:0] id, output reg [31:0] approved);
    always @* case(id)
        4'd1: approved=32'hf8a41e05;
        4'd2: approved=32'haf6aec97;
        4'd3: approved=32'h2c4887b4;
        4'd5: approved=32'hd8be688a;
        4'd6: approved=32'h0a9d8e52;
        4'd7: approved=32'h9b291e8a;
        4'd8: approved=32'h9e638056;
        4'd9: approved=32'hb4b6a200;
        4'd10: approved=32'h60d05c71;
        4'd11: approved=32'ha57d3b64;
        4'd12: approved=32'he80dca5f;
        default: approved=0;
    endcase
endmodule
