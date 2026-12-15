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
    input wire [2:0] choice, input wire [7:0] cue, output wire admitted,
    input wire [7:0] replay_cue, input wire read_replay,
    output wire [2:0] action, replay_action,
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
    reg [14:0] bias[0:4];
    reg [7:0] idles[0:4];
    reg [15:0] stop_masks[0:4], tails[0:4];
    // The native CPU needs suppress/stop/play on the issuing edge.
    // Only the decoder needs the full row, one clock later.
    reg [2:0] actions[0:1279];
    reg [127:0] directory[0:1279];
    reg [127:0] checks[0:8191];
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
    end endgenerate
    wire [4:0] arrivals=mounted & ~previous;
    wire [4:0] todo=wanted & usable & ~checked;
    wire [2:0] probe=todo[0] ? 0 : todo[1] ? 1 : todo[2] ? 2 : todo[3] ? 3 : 4;
    wire [2:0] selected=choice>=1 && choice<=5 ? choice-3'd1 : 0;
    wire [2:0] target=bank>=1 && bank<=5 ? bank-3'd1 : 0;
    assign hold=armed && !booted;
    assign admitted=armed && choice>=1 && choice<=5 && present[selected] && !arrivals[selected];
    assign action=admitted ? actions[{selected,cue}] : 0;
    assign replay_action=admitted ? actions[{selected,replay_cue}] : 0;
    wire [7:0] read_cue=read_replay ? replay_cue : cue;
    always @(posedge clk) entry<=directory[{selected,read_cue}];
    assign idle=admitted ? idles[selected] : 8'hff;
    assign stops=admitted ? stop_masks[selected] : 0;
    assign tail=admitted ? tails[selected] : 0;
    assign accept=armed && state==IDLE && booted && request && bank>=1 && bank<=5 &&
                  present[target] && !arrivals[target];
    assign lba={12'b0,number,6'b0};
    wire [27:0] remaining=sizes[owner]-{number,14'b0};
    wire [14:0] useful=remaining>=16384 ? 15'd16384 : remaining[14:0];
    wire [14:0] rounded=(useful+15'd255)&15'h7f00;
    assign blocks=rounded[13:8]-1'b1;
    wire beat=wr && (state==RECEIVE || state==DRAIN || (state==WAIT_ACK && ack[owner]));
    assign store=beat && !probing && &addr[2:0] && usable[owner];
    assign word_addr=addr[13:3];
    assign word_data={data,collect};

    wire [3:0] meta_page;
    wire last, invalid, write, mismatch;
    wire [12:0] dest;
    wire [14:0] new_bias;
    wire [127:0] row;
    wire [7:0] wanted_id=ids[owner*8+:8];
    wire [7:0] native_idle, index=dest[7:0]-8'd8;
    wire [15:0] native_stops;
    wire [14:0] address=bias[owner]+{1'b0,number};
    reg [127:0] expected;
    wire reject=bad || !usable[owner] || arrivals[owner] || received!=rounded ||
                (probing ? invalid || unsafe : expected[address[1:0]*32+:32]!=~digest);
    wire commit=state==CHECK && probing && hold && last && !reject;
    cps_slot_stream #(.EARLY(1)) parser(.raw_rows(13'd0),
        .clk(clk),.armed(armed && !reset),.begin_page(state==ISSUE && probing),
        .beat(beat && probing && hold && usable[owner]),.commit(commit),
        .ordinal(ordinal),.profile(profile),.owner(2'd1),.wanted(wanted_id),
        .size(sizes[owner]),.pool_base(13'd1288),.addr(addr),.data(data),.digest(digest),
        .page(meta_page),.last(last),.invalid(invalid),.bias(new_bias),
        .write(write),.dest(dest),.row(row));
    cps_early_policy policy(.wanted(wanted_id),.cue(index),.row(row),
        .idle(native_idle),.stops(native_stops),.mismatch(mismatch));

    integer slot;
    always @(posedge clk) begin
        if(write && dest>=8 && dest<264) begin
            directory[{owner,index}]<=row;
            actions[{owner,index}]<={row[120],row[121],|row[31:0]};
            idles[owner]<=native_idle;
            stop_masks[owner]<=native_stops;
            if(mismatch) unsafe<=1;
        end
        if(write && dest>=1288) checks[dest]<=row;
        if(state==DRAIN) expected<=checks[address[14:2]];
        previous<=mounted;
        done<=0; failed<=0;
        if(reset || !armed) begin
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
                    if(probing) number<={10'd0,meta_page};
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
                        if(commit) begin checked[owner]<=1; bias[owner]<=new_bias; end
                        else if(hold) begin ordinal<=ordinal+1'b1; state<=ISSUE; end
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
