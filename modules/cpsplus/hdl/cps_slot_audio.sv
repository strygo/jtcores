module cps_slot_decode(
    input wire bus_cycle, input wire [2:0] fc, input wire [1:0] strobes_n,
    input wire [23:1] address,
    output wire probe_cs, port_cs, word_cycle, output wire [4:1] port_addr
);
    wire data_cycle=bus_cycle && (fc==1 || fc==5) && !(&strobes_n);
    assign probe_cs=data_cycle && address==23'h7f8000;
    assign port_cs=data_cycle && address[23:5]==19'h34000;
    assign port_addr=address[4:1];
    assign word_cycle=strobes_n==0;
endmodule

// The real RAM still owns all FF0000 writes and DTACK. Hold a sampled
// answer across wait states, and advance only once per data transfer.
module cps_slot_audio(
    input wire raw, locked, input wire [15:0] domain, transport, last_cue,
    output wire play, control_write, output wire [15:0] ticket,
    input wire clk, reset, enabled, probe_cs, port_cs, word_cycle, rnw,
    input wire [4:1] port_addr, input wire [15:0] dout,
    input wire [3:1] present, input wire [1:0] active, requested,
    input wire [3:0] buttons, profile, input wire mapped, query_enabled,
    output wire override_read, output reg [15:0] reply,
    output wire select_key, output wire [1:0] choice
);
    reg [2:0] phase;
    reg taken, answered, invalid;
    reg [15:0] held_reply, seq, query, result;
    reg [3:1] seen;
    reg [1:0] applied, wanted;
    wire online=phase[2];
    wire [3:0] mask={present,1'b1};
    wire pending=active!=requested;
    wire changed=seen!=present || applied!=active || wanted!=requested;
    wire write=port_cs && enabled && online && word_cycle && !taken && !rnw;
    wire select_write=write && !locked && port_addr==10;
    wire valid=dout<4 && mask[dout[1:0]];
    assign select_key=select_write && valid;
    assign choice=dout[1:0];
    assign control_write=raw && write && port_addr==15;
    assign play=raw && write && port_addr==14;
    // A query grants one PLAY only for this cue and this exact selection.
    assign ticket=result==3 && !changed && !invalid ? query : 16'hffff;
    // A direct selection is synchronous. Publish the changed snapshot
    // once, without a separate revision for the input edge.
    wire raw_error=select_write && !valid;
    wire clear_error=invalid && ((select_write && valid && choice==active) || buttons[active]);
    wire revise=raw ? raw_error || clear_error : select_write || |(buttons & mask);
    wire answer=probe_cs && word_cycle && (phase[1]);
    assign override_read=enabled && rnw && (taken ? answered && (probe_cs || port_cs) :
                         answer || (port_cs && word_cycle && online));
    always @* begin
        reply=0;
        if(taken) reply=held_reply;
        else if(probe_cs) reply=phase[1:0]==2 ? 16'h4155 : 16'h4421;
        else case(port_addr)
            0: reply=16'h4350;
            1: reply=raw ? 16'h0200 : 16'h0100;
            2: reply=raw ? (locked ? 20 : 23) : query_enabled ? 7 : 3;
            3: reply=raw ? domain : profile==1 ? 16'h4801 : profile==5 ? 16'h4101 :
                     profile==6 ? 16'h4201 : profile==7 ? 16'h5501 :
                     profile==8 ? 16'h4601 : profile==13 ? 16'h5302 : 16'h5401;
            4: reply=changed ? (seq | 16'd1) : seq;
            6: reply={12'd0,mask};
            7: reply={14'd0,active};
            8: reply=pending ? {14'd0,requested} : 16'hffff;
            9: reply={12'd0,!(|present),invalid,pending,1'b1};
            12: reply=query;
            13: reply=result;
            14: reply=raw ? last_cue : 0;
            15: reply=raw ? transport : 0;
            default: ;
        endcase
    end
    always @(posedge clk) begin
        if(reset || !enabled) begin
            taken<=0; answered<=0; phase<=0; seq<=2; invalid<=0;
            applied<=0; wanted<=0; seen<=0; query<=0; result<=0;
        end else begin
            taken<=port_cs || probe_cs;
            if(!taken) begin
                held_reply<=reply;
                answered<=override_read;
                if(probe_cs && (!online || profile!=1)) begin
                    if(!word_cycle) phase[1:0]<=0;
                    else case(phase[1:0])
                        0: phase[1:0]<=!rnw && dout==16'h4350 ? 1 : 0;
                        1: phase[1:0]<=!rnw && dout==16'h2b3f ? 2 : 0;
                        2: phase[1:0]<=rnw ? 3 : 0;
                        3: phase<={online || rnw,2'b0};
                        default: phase<=0;
                    endcase
                end
            end
            applied<=active; wanted<=requested; seen<=present;
            if(changed || revise) begin
                invalid<=select_write && !valid;
                result<=0;
                seq<=seq==16'hfffe ? 16'd2 : seq+16'd2;
            end else if(play || control_write) begin
                result<=0;
            end else if(write && query_enabled && port_addr==11) begin
                query<=dout;
                result<=pending || invalid ? 0 : 1;
            end else if(result==1) begin
                result<=active!=0 && mask[active] && mapped ? 3 : 2;
            end
        end
    end
endmodule
