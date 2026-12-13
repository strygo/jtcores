// One pending switch. New cues cancel any outstanding swap. The board
// continues receiving normal writes, including effects, pause and stop.
module cps_slot_control(
    input wire clk, reset, paused, finished,
    input wire cs, rnw, input wire [1:0] dsn, input wire [23:1] addr, input wire [7:0] data,
    input wire [3:1] present, input wire [255:0] music, input wire [3:0] osd,
    input wire select_key, input wire [1:0] choice,
    output reg [1:0] active, output reg [1:0] target, output reg [7:0] cue,
    input wire [127:0] entry, input wire primed,
    output reg [127:0] row, output reg prepare, flush, start, stop,
    output reg held, replacing, fade, output reg [15:0] fade_arg
);
    localparam IDLE=0, LOOK=1, RESOLVE=2, FILL=3;
    reg [1:0] state, requested, playing_key;
    reg [3:0] prev;
    reg [15:0] cmd, argument;
    reg last_wr, switching, fading;
    wire [3:0] mask={present,1'b1};
    wire [3:0] pressed=osd & ~prev & mask;
    wire [1:0] selected=select_key ? choice :
        pressed[0] ? 0 : pressed[1] ? 1 : pressed[2] ? 2 : 3;
    wire bus=cs && !rnw && !dsn[0] && addr[23:5]==19'h30c00;
    wire issue=bus && !last_wr && dsn[1] && addr[4:1]==15 && data==0;
    wire play=issue && cmd[15:8]==0 && music[cmd[7:0]];
    wire halt=issue && (cmd==16'hff00 || cmd==16'hff05);
    wire pause_now=issue && cmd==16'hff0e;
    wire fade_now=issue && cmd==16'hff07;
    wire lost=replacing && !mask[playing_key];

    always @(posedge clk) begin
        last_wr<=bus; prev<=osd;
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
            if(!mask[requested]) requested<=mask[active] ? active : 0;
            if((select_key || |pressed) && mask[selected]) requested<=selected;
            if(pause_now) held<=1;
            if(issue && cmd==16'hff0f) held<=0;
            if(fade_now) begin
                fade<=replacing; fade_arg<=argument; fading<=1;
            end
            if(play || halt || lost || finished) begin
                state<=IDLE; stop<=1; flush<=1; replacing<=0;
                cue<=0; fading<=0;
                if(play || halt) held<=0;
                if(play) begin
                    cue<=cmd[7:0]; target<=mask[requested] ? requested : 0;
                    switching<=0; state<=LOOK;
                end
                if(lost) begin requested<=0; active<=0; end
            end else if(state!=IDLE && (target!=requested || !mask[target] || fade_now)) begin
                // target zero invalidates only the incoming lane.
                state<=IDLE; prepare<=1; target<=0;
            end else if(!paused && !held && !pause_now) case(state)
                IDLE: if(requested!=active && mask[requested]) begin
                    if(cue==0 || fading || (replacing && row[119:96]==0))
                        active<=requested;
                    else begin
                        switching<=1; target<=requested; state<=LOOK;
                    end
                end
                LOOK: state<=RESOLVE;
                RESOLVE: begin
                    if(target==0 || entry[31:0]==0 || (switching && entry[119:96]==0)) begin
                        active<=target; state<=IDLE;
                        if(target==0) begin stop<=1; flush<=1; replacing<=0; end
                    end else begin
                        row<=entry; prepare<=1; state<=FILL;
                    end
                end
                FILL: if(!prepare && primed) begin
                    active<=target; playing_key<=target; replacing<=1; start<=1; state<=IDLE;
                end
                default: state<=IDLE;
            endcase
        end
    end
endmodule
