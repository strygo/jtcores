// CPS3 boot parser. Only the fixed slot directory and its page checks
// are read. The disk controller publishes a slot after its last good page.
module cps_slot_stream(
    input wire clk, armed, begin_page, beat, commit,
    input wire [3:0] ordinal, profile,
    input wire [1:0] owner, input wire [7:0] wanted,
    input wire [27:0] size, input wire [12:0] pool_base,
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
    wire [12:0] rows=profile>=9 ? 3584 : profile==8 ? 512 : 256;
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
    wire [12:0] slot_offset=profile<=2 ? {3'b0,owner-2'd1,8'b0} : 0;
    assign page=ordinal==0 ? 0 : first+{1'b0,requested};
    assign last=!header && {1'b0,part}+4'd1==pages;
    assign invalid=rejected || (!header && ~digest!=page_crc);
    assign bias={origin[12:0],2'b0}-{11'd0,audio};
    assign write=beat && !header && &addr[3:0] && {1'b0,item}<limit;
    assign dest=direct ? 13'd8+slot_offset+item : origin[12:0]+item-rows;

    // Validate one 24-bit offset every four bytes. 64 is 1 modulo 9.
    // The extra factor is 2 for mono frames and 4 for stereo frames.
    wire [23:0] field=row[119:96];
    reg [7:0] folded;
    reg check_align;
    wire [23:0] length=row[55:32], lo=row[87:64], hi=row[119:96];
    wire [28:0] finish={1'b0,row[27:0]}+{5'b0,length};
    wire voice=(item>=1024 && item<=2092) || (item>=2304 && item<=3372);
    wire classic=(item>0 && item<=63 && item!=56) || item==193 ||
                 (item>=210 && item<=214) || (wanted==8 ? item>=215 && item<=217 : item==224);
    wire ff=(item>=320 && item<=329) || item==332 || (item>=336 && item<=341) ||
        item==343 || item==344 || (wanted==9 ?
        item==309 || item==368 || item==369 || (item>=372 && item<=376) || (item>=378 && item<=382) :
        item>=370 && item<=382);
    wire allowed=profile>=9 ? voice || item==59 || (profile==10 && item>=60 && item<=75) :
        profile==8 ? ff :
        profile==5 ? (item>0 && item<=34) || item==36 || item==37 || (item>=49 && item<=52) :
        profile==2 || profile==6 ? (item>0 && item<=58) || (profile==6 && item>=61 && item<=63) :
        classic;
    wire stop_ok=profile>=9 ? voice : profile==6 && (item==62 || item==63);
    wire empty=row[31:0]==0;
    wire malformed=empty ? (|row[119:32] || |row[127:122] ||
        (row[121] && !stop_ok) || (row[120] && !(profile==8 || stop_ok))) :
        (|row[31:28] || |row[5:0] || row[27:14] < {10'd0,audio} ||
         finish>{1'b0,size} || length==0 || row[63] || row[95] || row[121] || !row[120] ||
         (!row[125] && (length[1] || lo[1] || hi[1])) ||
         (hi==0 ? (lo!=0 || |row[127:126]) : (lo>=hi || hi>length)) ||
         (row[124] && (row[125] || {1'b0,hi}+25'd8100>{1'b0,length} ||
                       {1'b0,lo}+25'd8100>={1'b0,hi})));
    always @(posedge clk) begin
        if(!armed) used<=0;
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
                    351: begin
                        first<=row[51:48]; audio<=row[59:56];
                        pages<=row[59:56]-row[51:48];
                        if(row[31:0]!=32'h33535043 || row[39:32]!=wanted ||
                           row[47:40]!={7'b0,profile>=9} || row[55:48]<2 || row[55:48]>6 ||
                           row[63:56]<=row[55:48] || row[63:56]>row[55:48]+8 ||
                           row[95:64]!={19'd0,rows} || row[127:96]!={4'b0,size})
                            rejected<=1;
                    end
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
                    check_align<=1;
                    if(field[0]) rejected<=1;
                end
                if(&addr[3:0] && ((|row && !allowed) || malformed ||
                    (profile>=9 && allowed && !row[120]))) rejected<=1;
            end
        end
    end
endmodule
