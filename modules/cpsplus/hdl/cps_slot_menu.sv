// Mirror completed CPU writes only. The host response occupies the first
// 32 bytes of a session. All guest fields and native RAM stay untouched.
module cps_slot_menu(
    input wire clk, reset, ram_cs, vram_cs, ram_ok, rnw, input wire [1:0] dsn,
    input wire [17:1] addr, input wire [15:0] dout, ram, input wire [3:0] profile,
    input wire [3:1] present, input wire [1:0] active, input wire [3:0] buttons,
    input wire route, issue, input wire [15:0] cmd, input wire [255:0] ff_loops,
    output reg select_key, output reg [1:0] choice, output wire [15:0] result,
    output wire takeover, output wire bridge_stop
);
    reg [15:0] training, mode_word, phase, option_state, seq, caller, op, arg, binding, ticket;
    reg [15:0] revision, kind, song, busy, offer, serial, answer, pending, published;
    reg [31:0] generation, echo;
    reg open, written, wanted, offered, waiting, initialized;
    wire hyper=profile==1;
    wire strider=profile==13;
    wire video=strider || (profile>=3 && profile<=6);
    wire replay=profile==8 || strider;
    wire [15:0] id=hyper ? 16'h4801 : strider ? 16'h5302 : replay ? 16'h4601 :
        profile==5 ? 16'h4101 : profile==6 ? 16'h4201 : 16'h5401;
    wire [15:0] a={addr[15:1],1'b0};
    wire [15:0] base=hyper ? 16'hfa24 : strider ? 16'hf800 : replay ? 16'hfd90 : 16'hfe80;
    wire [15:0] offset=a-base;
    wire access=video ? vram_cs && addr[17:16]==2 : (replay || hyper) && ram_cs;
    wire write=(ram_cs || vram_cs) && !rnw && !(&dsn);
    wire [3:0] mask={present,1'b1};
    wire allowed=!hyper || (training!=16'h4854 && (option_state[2:0]==2 ||
                 (mode_word==4 && phase==6)));
    wire valid=open && allowed && |present;
    wire [15:0] next_seq=seq==16'hfffe ? 16'd2 : seq+16'd2;
    wire [15:0] after_next=next_seq==16'hfffe ? 16'd2 : next_seq+16'd2;
    wire [31:0] new_gen=generation==32'hffffffff ? 1 : generation+1'b1;
    wire stopped=kind==0 && song==0;
    wire live_cue=kind==1 && song<256 && ff_loops[song[7:0]];
    wire stable_cue=revision!=0 && !revision[0] && busy==0;
    wire matching=stable_cue && revision==offer;
    wire ultra=profile==7 && present[1] && ram_cs && a==16'hfaae;
    wire [15:0] flags=merged(ram);
    wire [15:0] updated=published==16'hfffe ? 16'd2 : published+16'd2;
    assign bridge_stop=profile==8 && valid && waiting && matching && live_cue && offered;
    assign takeover=replay && valid && waiting && matching && live_cue &&
                    (strider ? (route==offered && cmd==song) : cmd=={7'd0,offered,song[7:0]});
    function automatic [15:0] merged(input [15:0] old_value);
        merged={dsn[1] ? old_value[15:8] : dout[15:8],dsn[0] ? old_value[7:0] : dout[7:0]};
    endfunction
    always @(posedge clk) begin
        select_key<=0;
        if(reset || !(|present)) begin
            training<=0; mode_word<=0; phase<=0; option_state<=0;
            open<=0; written<=0; seq<=0; caller<=0; binding<=0; op<=0; arg<=0;
            ticket<=0; generation<=0; echo<=0; choice<=0; initialized<=0;
            revision<=0; kind<=0; song<=0; busy<=0; offer<=0; serial<=0;
            answer<=0; wanted<=0; waiting<=0; pending<=0; offered<=0; published<=0;
        end else begin
            if(!write) written<=0;
            if(hyper && training==16'h4854) open<=0;
            if(replay) begin
                if(|buttons[1:0]) wanted<=!buttons[0];
                if(valid && offer==0 && wanted!=active[0] && !select_key &&
                   !write && stable_cue && (stopped || live_cue)) begin
                    published<=updated;
                    if(&serial) begin generation<=new_gen; serial<=0; end
                    else begin offer<=revision; serial<=serial+1'b1; offered<=wanted; end
                end
                if(waiting && issue) begin
                    waiting<=0; seq<=pending; offer<=0; published<=updated;
                    answer<=takeover ? 0 : 1;
                    if(takeover) begin choice<={1'b0,offered}; select_key<=1; end
                end
            end
            if(write && ram_ok && !written) begin
                written<=1;
                if(ultra && !dsn[0]) begin
                    initialized<=|flags && !flags[15];
                    if(initialized && |flags && !flags[15]) begin
                        choice<={1'b0,!flags[1]}; select_key<=1;
                    end
                end
                if(hyper && ram_cs) case(a)
                    16'hfa20: training<=merged(training);
                    16'h8000: mode_word<=merged(mode_word);
                    16'h8004: phase<=merged(phase);
                    16'h1e16: option_state<=merged(option_state);
                    default: ;
                endcase
                if(access) case(offset)
                    0: begin open<=0; waiting<=0; offer<=0; end
                    34: caller<=merged(caller);
                    36: op<=merged(op);
                    38: arg<=merged(arg);
                    40: echo[31:16]<=merged(echo[31:16]);
                    42: echo[15:0]<=merged(echo[15:0]);
                    44: ticket<=merged(ticket);
                    46: binding<=merged(binding);
                    48: revision<=merged(revision);
                    50: kind<=merged(kind);
                    52: song<=merged(song);
                    54: busy<=merged(busy);
                    32: if(dsn==0 && caller==16'h472b && binding==id &&
                           (!hyper || training!=16'h4854)) begin
                        if(!open && dout==2 && op==1 && arg==256 && echo==0 && ticket==0) begin
                            open<=1; seq<=2; generation<=new_gen;
                            answer<=0; serial<=0; published<=2;
                        end else if(valid && echo==generation) begin
                            if(replay && op==5 && ticket==0 && arg==0 && (dout==next_seq || dout==after_next)) begin
                                open<=0; offer<=0; waiting<=0; select_key<=1; choice<=0;
                            end else if(dout==next_seq && !waiting) begin
                                if(op==2 && ticket==0 && arg<4 && mask[arg[1:0]]) begin
                                    if(replay) wanted<=arg[0];
                                    else begin choice<=arg[1:0]; select_key<=1; end
                                    seq<=dout; offer<=0; answer<=0; published<=updated;
                                end else if(replay && (op==3 || op==4)) begin
                                    if(offer!=0 && ticket==serial && arg=={15'd0,offered} && matching &&
                                       op==3 && live_cue) begin
                                        waiting<=1; pending<=dout;
                                    end else begin
                                        seq<=dout; offer<=0; published<=updated;
                                        if(offer!=0 && ticket==serial && arg=={15'd0,offered} &&
                                           (op==4 || (matching && stopped))) begin
                                            answer<=0;
                                            if(op==3) begin choice<={1'b0,offered}; select_key<=1; end
                                        end else answer<=1;
                                    end
                                end
                            end
                        end
                    end
                    default: ;
                endcase
            end
        end
    end
    reg [15:0] response;
    always @* case(offset)
        0: response=replay ? published : seq;
        2: response=16'h432b;
        4: response=16'h0100;
        6: response=replay ? 7 : 1;
        8: response=generation[31:16];
        10: response=generation[15:0];
        14: response={12'd0,mask};
        16: response={14'd0,active};
        18: response=offer!=0 ? {15'd0,offered} : 16'hffff;
        20: response=offer!=0 ? serial : 0;
        22: response=offer!=0 ? 2 : 0;
        24: response=seq;
        26: response=answer;
        28: response=id;
        30: response=offer;
        default: response=0;
    endcase
    assign result=valid && access && rnw && offset<32 ? response :
        ultra && initialized && rnw && !ram[15] && |ram ? {ram[15:2],~active[0],ram[0]} : ram;
endmodule
