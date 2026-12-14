// Observe normal sound traffic. Only game-owned companion commands may
// suppress the physical handshake. OSD selection never posts a command.
module cps_slot_control(
    input wire clk, reset, paused, finished,
    input wire cs, rnw, input wire [1:0] dsn, input wire [23:1] addr, input wire [7:0] data,
    input wire streaming, input wire [3:1] present, input wire [3:0] profile, input wire [3:0] buttons,
    input wire takeover, bridge_stop, input wire [255:0] ff_play,
    output reg [15:0] cmd, output wire issue, gate, output wire [7:0] sound_data,
    input wire select_key, input wire [1:0] choice,
    output reg [1:0] active, requested, output reg [1:0] target, output reg [11:0] cue,
    input wire [127:0] entry, input wire entry_valid, primed,
    output reg [127:0] row, output reg prepare, flush, start, stop,
    output reg held, replacing, fade, output reg [15:0] fade_arg
);
    localparam IDLE=0, LOOK=1, RESOLVE=2, FILL=3;
    reg [1:0] state, playing_key;

    reg [15:0] argument;
    reg last_wr, switching, fading;
    wire [3:0] mask={present,1'b1};
    wire ff=profile==8;
    wire companion=profile>=9;
    wire [3:0] pressed=profile>=8 ? 0 : buttons & mask;
    wire [1:0] selected=select_key ? choice :
        pressed[0] ? 0 : pressed[1] ? 1 : pressed[2] ? 2 : 3;
    wire bus=cs && !rnw && !dsn[0] && addr[23:5]==19'h30c00;
    wire hs=bus && dsn[1] && addr[4:1]==15 && data==0;
    assign issue=hs && !last_wr;
    wire sequel=profile==2 || profile==6;
    wire classic=profile==1 || profile==3 || profile==4 || profile==7;
    wire [15:0] original=cmd-16'd511;
    function automatic sf(input [15:0] c);
        sf=(c>0 && c<=63 && c!=56) || c==193 || (c>=210 && c<=214);
    endfunction
    wire alias_cue=profile==7 && sf(original);
    wire song=classic ? (sf(cmd) || (profile!=7 && cmd==224) ||
        ((profile==7 || (streaming && profile==1 && requested==2)) && cmd>=215 && cmd<=217)) :
        profile==5 ? (cmd>0 && cmd<=34 || cmd==36 || cmd==37 || cmd>=49 && cmd<=52) :
        sequel && ((cmd>0 && cmd<=58) || cmd==62 || (profile==6 && (cmd==61 || cmd==63)));
    wire voices=(cmd>=16'h400 && cmd<16'h82d) || (cmd>=16'h900 && cmd<16'hd2d);
    wire theme=cmd==59 || (profile==10 && cmd>=60 && cmd<=75);
    wire custom=cmd[15:8]==1;
    wire automatic_play=companion && present[1] && (theme || voices);
    wire play=issue && (song || alias_cue || automatic_play ||
                       (ff && custom && (active[0] || takeover) && ff_play[cmd[7:0]]));
    wire halt=issue && (cmd==16'hff00 || (cmd==16'hff05 && profile!=5) ||
                       (ff && takeover && !custom));
    wire pause_now=issue && cmd==16'hff0e;
    wire fade_now=issue && ((profile<=7 && cmd==16'hff07) || (sequel && cmd==16'hff06));
    // During a confirmed FFEX native-to-CD replay the board receives its
    // own FF05 in the existing post slot. The observer still sees the cue.
    assign sound_data=bridge_stop && bus && addr[4:1]==0 && data==1 ? 8'hff :
                      bridge_stop && bus && addr[4:1]==1 ? 8'h05 : data;
    reg pass_post;
    assign gate=!reset && hs && (automatic_play || (ff && present[1] && custom &&
                !(last_wr ? pass_post : takeover)));
    wire lost=replacing && !mask[playing_key];

    always @(posedge clk) begin
        last_wr<=bus;
        if(issue) pass_post<=takeover;
        prepare<=0; flush<=0; start<=0; stop<=0; fade<=0;
        if(reset) begin
            state<=IDLE; active<=0; requested<=0; target<=0; playing_key<=0;
            cue<=0; cmd<=0; argument<=0; held<=0; replacing<=0; row<=0;
            fading<=0; switching<=0; last_wr<=0;
        end else begin
            if(bus && !last_wr) case(addr[4:1])
                0: cmd[15:8]<=data;
                1: cmd[7:0]<=data;
                3: argument[15:8]<=data;
                4: argument[7:0]<=data;
                default: ;
            endcase
            if(!mask[active]) active<=0;
            if(companion) begin requested<={1'b0,present[1]}; active<={1'b0,present[1]}; end
            if(ff && select_key) active<=choice;
            if(!mask[requested]) requested<=mask[active] ? active : 0;
            if((select_key || |pressed) && mask[selected]) requested<=selected;
            if(pause_now) held<=1;
            if(issue && cmd==16'hff0f) held<=0;
            if(fade_now) begin
                fade<=replacing; fade_arg<=argument; fading<=1;
            end
            if(play || halt || lost || finished || (ff && select_key && choice==0)) begin
                state<=IDLE; stop<=1; flush<=1; replacing<=0;
                cue<=0; fading<=0;
                if(play || halt) held<=0;
                if(play) begin
                    cue<=alias_cue ? original[11:0] : cmd[11:0];
                    target<=profile>=8 ? 1 : mask[requested] ? requested : 0;
                    if(ff && takeover) begin active<=1; requested<=1; end
                    switching<=0; state<=LOOK;
                end
                if(lost) begin requested<=0; active<=0; end
            end else if(state!=IDLE && (target!=requested || !mask[target] || fade_now)) begin
                // target zero invalidates only the incoming lane.
                state<=IDLE; prepare<=1; target<=0;
            end else if(!paused && !held && !pause_now) case(state)
                IDLE: if(profile<8 && requested!=active && mask[requested]) begin
                    if(cue==0 || fading || (replacing && row[119:96]==0))
                        active<=requested;
                    else begin
                        switching<=1; target<=requested; state<=LOOK;
                    end
                end
                LOOK: state<=RESOLVE;
                RESOLVE: if(entry_valid) begin
                    if(target==0 || entry[31:0]==0 || (switching && entry[119:96]==0)) begin
                        active<=target; state<=IDLE;
                        if(target==0 || entry[31:0]==0) begin stop<=1; flush<=1; replacing<=0; end
                    end else begin
                        row<=entry; prepare<=1; state<=FILL;
                    end
                end
                FILL: if(!prepare && primed && !(select_key || |pressed)) begin
                    active<=target; playing_key<=target; replacing<=1; start<=1; state<=IDLE;
                end
                default: state<=IDLE;
            endcase
        end
    end
endmodule
