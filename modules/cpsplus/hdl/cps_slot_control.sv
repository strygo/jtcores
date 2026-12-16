// Observe normal sound traffic. Only game-owned companion commands may
// suppress the physical handshake. OSD selection never posts a command.
module cps_slot_control(
    input wire clk, reset, paused, finished,
    input wire cs, rnw, input wire [1:0] dsn, input wire [23:1] addr, input wire [7:0] data,
    input wire [12:0] music_policy,
    input wire [3:0] stock_driver, input wire streaming, expanded, input wire [6:1] present, input wire [3:0] profile, input wire [6:0] buttons,
    input wire takeover, bridge_stop, input wire [255:0] ff_play, input wire [2:0] cue_action, input wire [127:0] controls,
    output reg [15:0] cmd, output wire issue, gate, output wire [7:0] sound_data,
    input wire select_key, input wire [1:0] choice,
    output reg [2:0] active, requested, output reg [2:0] target, output reg [11:0] cue,
    input wire [127:0] entry, input wire entry_valid, primed,
    output reg [127:0] row, output reg prepare, flush, start, stop,
    output reg route, held, replacing, fade, output reg [15:0] fade_arg
);
    localparam IDLE=0, LOOK=1, RESOLVE=2, FILL=3;
    reg [1:0] state;
    reg [2:0] playing_key;

    reg [15:0] argument;
    reg last_wr, switching, fading;
    wire [6:0] mask={present,1'b1};
    wire ff=profile==8;
    wire strider=profile==13;
    wire replay=ff || strider;
    wire companion=profile>=9 && profile<=12;
    wire stock=profile==14;
    wire [6:0] pressed=profile>=8 && !stock ? 0 : buttons & mask;
    wire [2:0] selected=select_key ? {1'b0,choice} :
        pressed[0] ? 0 : pressed[1] ? 1 : pressed[2] ? 2 : pressed[3] ? 3 :
        pressed[4] ? 4 : pressed[5] ? 5 : 6;
    // The Strider game owns native suppression. It commits its separate
    // record at 619c37, leaving the normal QSound handshake untouched.
    wire bus=cs && !rnw && !dsn[0] && addr[23:5]==(strider ? 19'h30ce1 : 19'h30c00);
    wire hs=bus && dsn[1] && addr[4:1]==(strider ? 11 : 15) && data==0;
    assign issue=hs && !last_wr;
    wire fighter=stock || (profile>=1 && profile<=7);
    wire old_native, old_optional, old_fallback, old_alias;
    wire [7:0] old_canonical;
    wire packed_rules=music_policy[12] && streaming && fighter && |present;
    wire native_song=packed_rules ? music_policy[11] : old_native;
    wire optional_song=packed_rules ? music_policy[10] : old_optional;
    wire fallback=packed_rules ? music_policy[9] : old_fallback;
    wire alias_cue=packed_rules ? music_policy[8] : old_alias;
    wire [7:0] canonical=packed_rules ? music_policy[7:0] : old_canonical;
    wire [3:0] driver_verb;
    wire [3:0] control_map=!stock ? profile : stock_driver==9 ? 3 :
        stock_driver==10 ? 6 : stock_driver;
    cps_slot_routes driver(.profile(control_map),.code(cmd),.recording(8'd0),.expanded(expanded),
        .native_song(old_native),.optional_song(old_optional),.fallback(old_fallback),
        .alias_hit(old_alias),.canonical(old_canonical),.verb(driver_verb),.allowed(),.stop_ok());
    // A missing extension cannot displace a running song. A native song
    // with no recording releases it so the physical driver can take over.
    wire extension=optional_song && requested!=0 && mask[requested];
    wire release_row=extension && cue_action[2];
    wire song=native_song || (!release_row && (fallback || (extension && cue_action[1])));
    wire custom=cmd[15:8]==1;
    // Older resident catalogs carry actions but no CP2A control map.
    wire use_map=fighter || (companion && streaming);
    wire [15:0] rows=(profile==9 || profile==10) ? 16'd3584 : 16'd256;
    wire [2:0] event_action=companion && present[1] && cmd<rows ? cue_action : 3'd0;
    reg [15:0] verb;
    integer n;
    always @* begin
        verb={12'd0,driver_verb};
        if(stock && stock_driver==12)
            verb=cmd==16'hff00 ? 2 : cmd==16'hff07 ? 4 : 0;
        if(companion && streaming && present[1] && cmd>=16'hff00)
            for(n=0;n<4;n=n+1)
                if(cmd==controls[n*32+:16]) verb=controls[n*32+16+:16];
    end
    wire automatic_play=event_action[1];
    wire play=issue && ((strider && route && (active[0] || takeover) &&
                       present[1] && ff_play[cmd[7:0]]) || song || alias_cue || automatic_play ||
                       (ff && custom && (active[0] || takeover) && ff_play[cmd[7:0]]));
    wire halt=issue && ((strider && ((takeover && !route) || cmd==16'hf0 || cmd==16'hf1 ||
                       cmd==23 || cmd==32 || cmd==34 || cmd==35)) || release_row || event_action[2] || verb==2 ||
                       (!use_map && (cmd==16'hff00 || cmd==16'hff05)) ||
                       (ff && takeover && !custom));
    wire pause_now=issue && (use_map ? verb==15 : cmd==(strider ? 16'hf2 : 16'hff0e));
    wire resume_now=issue && (use_map ? verb==7 : cmd==(strider ? 16'hf3 : 16'hff0f));
    wire fade_now=issue && (use_map ? verb==4 : (strider && cmd==16'hfc) ||
                          (!stock && profile>=11 && (cmd==16'hff07 || cmd==16'hff06)));
    // During a confirmed FFEX native-to-CD replay the board receives its
    // own FF05 in the existing post slot. The observer still sees the cue.
    assign sound_data=bridge_stop && bus && addr[4:1]==0 && data==1 ? 8'hff :
                      bridge_stop && bus && addr[4:1]==1 ? 8'h05 : data;
    reg pass_post;
    assign gate=!reset && hs && (event_action[0] || (ff && present[1] && custom &&
                !(last_wr ? pass_post : takeover)));
    wire lost=replacing && !mask[playing_key];

    always @(posedge clk) begin
        last_wr<=bus;
        if(issue) pass_post<=takeover;
        prepare<=0; flush<=0; start<=0; stop<=0; fade<=0;
        if(reset) begin
            route<=0; state<=IDLE; active<=0; requested<=0; target<=0; playing_key<=0;
            cue<=0; cmd<=0; argument<=0; held<=0; replacing<=0; row<=0;
            fading<=0; switching<=0; last_wr<=0;
        end else begin
            if(bus && !last_wr && strider) begin
                if(addr[4:1]==0) cmd<={8'd0,data};
                if(addr[4:1]==12) route<=data[2];
            end else if(bus && !last_wr) case(addr[4:1])
                0: cmd[15:8]<=data;
                1: cmd[7:0]<=data;
                3: argument[15:8]<=data;
                4: argument[7:0]<=data;
                default: ;
            endcase
            if(!mask[active]) active<=0;
            if(companion) begin requested<={2'b0,present[1]}; active<={2'b0,present[1]}; end
            if(replay && select_key) active<={1'b0,choice};
            if(!mask[requested]) requested<=mask[active] ? active : 0;
            if((select_key || |pressed) && mask[selected]) requested<=selected;
            if(pause_now) held<=1;
            if(resume_now) held<=0;
            if(fade_now) begin
                fade<=replacing; fade_arg<=strider ? 16'd0 : argument; fading<=1;
            end
            if(play || halt || lost || finished || (replay && select_key && choice==0)) begin
                state<=IDLE; stop<=1; flush<=1; replacing<=0;
                cue<=0; fading<=0;
                if(play || halt || lost) held<=0;
                if(play) begin
                    cue<=alias_cue ? {4'd0,canonical} : cmd[11:0];
                    target<=profile>=8 && !stock ? 1 : mask[requested] ? requested : 0;
                    if(replay && takeover) begin active<=1; requested<=1; end
                    // A Classic alias selects native playback. Retain the cue
                    // for a future switch without re-starting the recording.
                    switching<=0; state<=alias_cue ? IDLE : LOOK;
                end
                if(lost) begin requested<=0; active<=0; end
            end else if(state!=IDLE && (target!=requested || !mask[target] || fade_now)) begin
                // target zero invalidates only the incoming lane.
                state<=IDLE; prepare<=1; target<=0;
            end else if(!paused && !held && !pause_now) case(state)
                IDLE: if((profile<8 || stock) && requested!=active && mask[requested]) begin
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
