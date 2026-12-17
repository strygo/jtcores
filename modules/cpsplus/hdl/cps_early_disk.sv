// Read-only stock Main slots. Slot 0 remains native. The launch checker
// holds ids/profile stable while armed. CPU resets do not re-arm a disk.
// A failed slot is unavailable until relaunch, including a second mount.
module cps_early_disk #(
    parameter integer BOOT_LIMIT=192000000, READ_LIMIT=48000000
)(
    input wire clk, reset, armed, input wire [3:0] profile,
    input wire [39:0] ids, input wire [4:0] mounted, ack,
    input wire [63:0] size, input wire wr, input wire [13:0] addr, input wire [7:0] data,
    output reg [4:0] rd, output wire [31:0] lba, output wire [5:0] blocks,
    output wire hold, output reg [4:0] present,
    input wire [2:0] choice, input wire [7:0] cue, prefetch, output wire admitted,
    input wire [7:0] replay_cue, input wire read_replay,
    output wire [2:0] action, replay_action, output wire replay_loop, any_song,
    output reg [127:0] entry, output wire [7:0] idle, output wire [15:0] stops, tail,
    input wire request, input wire [2:0] bank, input wire [13:0] page,
    output wire accept, output reg done, failed,
    output wire store, output wire [10:0] word_addr, output wire [63:0] word_data
);
    function automatic [31:0] crc(input [31:0] prev, input [7:0] b);
        integer i;
        begin
            crc=prev ^ {24'b0,b};
            for(i=0;i<8;i=i+1) crc=(crc>>1) ^ (crc[0] ? 32'hedb88320 : 32'b0);
        end
    endfunction
    localparam IDLE=0, ISSUE=1, WAIT_ACK=2, RECEIVE=3, DRAIN=4, CHECK=5, POISON=6;
    reg [2:0] state, owner;
    reg [4:0] previous, seen, usable, checked;
    reg [27:0] sizes[0:4];
    reg [3:0] audio[0:4];
    reg [3:0] first[0:4];
    reg [7:0] idles[0:4];
    reg [15:0] stop_masks[0:4], tails[0:4];
    // Register boot writes before fanning out to the five command banks.
    // The parser drains the entire page before any slot can be admitted.
    reg save;
    reg [2:0] saved_owner;
    reg [3:0] saved_flags;
    reg [7:0] saved_index;
    reg [3:0] posted[0:4], replayed[0:4];
    wire [4:0] songs;
    reg [127:0] directory[0:1279];
    // Retain the verified digest of each index page. Cache just one
    // page of payload checks, tagged by both slot and index ordinal.
    reg [31:0] marks[0:39], checks[0:4095];
    reg [5:0] tag;
    reg cached, refill;
    reg [13:0] transfer;
    reg [27:0] boot_ticks;
    reg [25:0] read_ticks;
    reg [2:0] drain;
    reg booted, probing, bad, unsafe;
    reg [3:0] ordinal;
    reg [13:0] number;
    reg [14:0] received;
    reg [31:0] digest;
    reg [55:0] collect;
    wire [4:0] wanted;
    genvar k;
    generate for(k=0;k<5;k=k+1) begin: slots
        assign wanted[k]=|ids[k*8+:8];
        reg [3:0] flags[0:255];
        assign songs[k]=present[k] && posted[k][0];
        always @(posedge clk) begin
            if(save && saved_owner==k) flags[saved_index]<=saved_flags;
            posted[k]<=flags[prefetch];
            // Retain every slot's flags for the same cue as replay_cue.
            // Later effects and the menu cannot overwrite this snapshot.
            if(!read_replay) replayed[k]<=posted[k];
        end
    end endgenerate
    wire [4:0] arrivals=mounted & ~previous;
    wire [4:0] todo=wanted & usable & ~checked;
    wire [2:0] probe=todo[0] ? 0 : todo[1] ? 1 : todo[2] ? 2 : todo[3] ? 3 : 4;
    wire [2:0] selected=choice>=1 && choice<=5 ? choice-3'd1 : 0;
    wire [2:0] target=bank>=1 && bank<=5 ? bank-3'd1 : 0;
    assign hold=armed && !booted;
    assign admitted=armed && choice>=1 && choice<=5 && present[selected] && !arrivals[selected];
    assign any_song=|songs;
    assign action=admitted ? posted[selected][2:0] : 0;
    assign replay_action=admitted ? replayed[selected][2:0] : 0;
    assign replay_loop=admitted && replayed[selected][3];
    wire [7:0] read_cue=read_replay ? replay_cue : cue;
    always @(posedge clk) entry<=directory[{selected,read_cue}];
    assign idle=admitted ? idles[selected] : 8'hff;
    assign stops=admitted ? stop_masks[selected] : 0;
    assign tail=admitted ? tails[selected] : 0;
    assign accept=armed && state==IDLE && booted && request && bank>=1 && bank<=5 &&
                  present[target] && !arrivals[target];
    assign lba={12'b0,transfer,6'b0};
    wire [27:0] remaining=sizes[owner]-{transfer,14'b0};
    wire [14:0] useful=remaining>=16384 ? 15'd16384 : remaining[14:0];
    wire [14:0] rounded=(useful+15'd255)&15'h7f00;
    assign blocks=rounded[13:8]-1'b1;
    wire beat=wr && (state==RECEIVE || state==DRAIN || (state==WAIT_ACK && ack[owner]));
    assign store=beat && !probing && !refill && &addr[2:0] && usable[owner];
    assign word_addr=addr[13:3];
    assign word_data={data,collect};

    wire [3:0] meta_page;
    wire last, invalid, write, mismatch;
    wire [127:0] row;
    wire [7:0] wanted_id=ids[owner*8+:8];
    // Early directories always occupy the first 4096 bytes of index page 1.
    // The pooled checksum offset never participates in their address.
    wire [7:0] native_idle, index=addr[11:4];
    wire [15:0] native_stops;
    // A 256-row directory occupies the first 1,024 words of the index.
    wire [14:0] address=15'd1024+{1'b0,number}-{11'd0,audio[owner]};
    wire [5:0] key={owner,address[14:12]};
    wire miss=!probing && (!cached || tag!=key);
    wire [2:0] part=ordinal[2:0]-1'b1;
    reg [31:0] expected, expected_mark;
    // The request stays fixed from issue through the four drain clocks.
    // Register both addresses before the synchronous integrity reads.
    reg [5:0] mark_addr;
    reg [11:0] check_addr;
    wire reject=bad || !usable[owner] || arrivals[owner] || received!=rounded ||
                (probing ? invalid || unsafe : (refill ? expected_mark : expected)!=~digest);
    wire commit=state==CHECK && probing && hold && last && !reject;
    cps_slot_stream #(.EARLY(1)) parser(.raw_rows(13'd0),
        .clk(clk),.armed(armed && !reset),.begin_page(state==ISSUE && probing),
        .beat(beat && probing && hold && usable[owner]),.commit(commit),
        .ordinal(ordinal),.profile(profile),.owner(2'd1),.wanted(wanted_id),
        .size(sizes[owner]),.pool_base(13'd1288),.addr(addr),.data(data),.digest(digest),
        .page(meta_page),.last(last),.invalid(invalid),.bias(),
        .write(write),.dest(),.row(row));
    cps_early_policy policy(.wanted(wanted_id),.cue(index),.row(row),
        .idle(native_idle),.stops(native_stops),.mismatch(mismatch));

    integer slot;
    always @(posedge clk) begin
        save<=write && ordinal==1 && addr[13:12]==0;
        saved_index<=index;
        saved_owner<=owner;
        saved_flags<={|row[119:96] && row[127:126]==0,row[120],row[121],|row[31:0]};
        if(write && ordinal==1 && addr[13:12]==0) begin
            directory[{owner,index}]<=row;
            idles[owner]<=native_idle;
            stop_masks[owner]<=native_stops;
            if(mismatch) unsafe<=1;
        end
        if(beat && refill && &addr[1:0]) checks[addr[13:2]]<={data,collect[55:32]};
        mark_addr<=key;
        check_addr<=address[11:0];
        if(state==DRAIN) begin
            expected<=checks[check_addr];
            expected_mark<=marks[mark_addr];
        end
        previous<=mounted;
        done<=0; failed<=0;
        if(reset || !armed) begin
            cached<=0; refill<=0;
            seen<=0; usable<=0; checked<=0; present<=0; previous<=0;
            boot_ticks<=0; booted<=0; owner<=0; rd<=0;
            state<=reset || state==IDLE ? IDLE : POISON;
        end else begin
            for(slot=0;slot<5;slot=slot+1) if(arrivals[slot]) begin
                seen[slot]<=1; present[slot]<=0;
                usable[slot]<=!seen[slot] && wanted[slot] && !booted &&
                    (profile==13 || profile==14) && size>32768 && ~|size[63:28];
                if(!seen[slot]) sizes[slot]<=size[27:0];
            end
            if(hold) begin
                boot_ticks<=boot_ticks+1'b1;
                if({4'd0,boot_ticks}==BOOT_LIMIT-1 ||
                   ((seen & wanted)==wanted && !(|todo) && state==IDLE)) begin
                    booted<=1; present<=checked & usable & ~arrivals;
                end
            end
            if(beat) begin
                if(received!={1'b0,addr} || received>=rounded) bad<=1;
                received<=received+1'b1;
                if(received<useful) digest<=crc(digest,data);
                collect<={data,collect[55:8]};
                if(probing && ordinal==0 && addr==342) first[owner]<=data[3:0];
                if(probing && ordinal==0 && addr==343) audio[owner]<=data[3:0];
                if(probing && ordinal==0 && addr==297) tails[owner]<={data,collect[55:48]};
            end
            read_ticks<=read_ticks+1'b1;
            case(state)
                IDLE: if(accept || (hold && |todo)) begin
                    owner<=booted ? target : probe;
                    number<=page; ordinal<=0; probing<=!booted; unsafe<=0;
                    state<=ISSUE;
                end
                ISSUE: begin
                    read_ticks<=0; digest<='1; received<=0; bad<=0;
                    refill<=miss;
                    if(miss) cached<=0;
                    transfer<=probing ? {10'd0,meta_page} :
                        miss ? {10'd0,first[owner]}+{11'd0,address[14:12]} : number;
                    if(!usable[owner] || (probing && !hold) ||
                       (!probing && (number<{10'b0,audio[owner]} || {number,14'd0}>=sizes[owner]))) begin
                        state<=IDLE; failed<=!probing; present[owner]<=0;
                    end else begin rd<=5'b00001<<owner; state<=WAIT_ACK; end
                end
                WAIT_ACK: if(ack[owner]) begin rd<=0; state<=RECEIVE; end
                RECEIVE: if(!ack[owner]) begin drain<=4; state<=DRAIN; end
                DRAIN: if(drain==0) state<=CHECK;
                       else drain<=drain-1'b1;
                CHECK: begin
                    state<=IDLE;
                    if(reject) begin
                        usable[owner]<=0; present[owner]<=0; failed<=!probing;
                    end else if(probing) begin
                        if(ordinal!=0) marks[{owner,part}]<=~digest;
                        if(commit) checked[owner]<=1;
                        else if(hold) begin ordinal<=ordinal+1'b1; state<=ISSUE; end
                    end else if(refill) begin
                        cached<=1; tag<=key; state<=ISSUE;
                    end else done<=1;
                end
                default: begin state<=POISON; rd<=0; present<=0; booted<=1; end
            endcase
            if((state==WAIT_ACK || state==RECEIVE) && {6'd0,read_ticks}==READ_LIMIT-1) begin
                rd<=0; state<=POISON; present<=0; failed<=!probing; booted<=1;
            end
        end
    end
endmodule
