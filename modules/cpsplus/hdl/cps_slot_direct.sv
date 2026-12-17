// CPS+ v2 is a transport. No QSound bus, game RAM or driver identity.
module cps_slot_direct(
    input wire clk, reset, locked, select_key, play, control_write,
    input wire [15:0] dout, ticket, input wire [1:0] choice,
    input wire [3:1] present, input wire [3:0] buttons,
    input wire [127:0] entry, input wire entry_valid, primed, finished,
    output reg [1:0] active, output reg [11:0] cue,
    output reg [127:0] row, output reg prepare, flush, start, stop, held,
    output reg [15:0] last_cue, output wire [15:0] transport
);
    localparam IDLE=0, LOOK=1, RESOLVE=2, FILL=3, LIVE=4;
    reg [2:0] state;
    reg rejected, fault;
    wire [3:0] available={present,1'b1};
    wire [3:0] pressed=buttons & available;
    wire [1:0] selected=locked ? {1'b0,present[1]} : select_key ? choice :
        pressed[0] ? 0 : pressed[1] ? 1 : pressed[2] ? 2 :
        pressed[3] ? 3 : available[active] ? active : 0;
    wire lost=!available[active];
    wire cancel=selected!=active || (control_write && dout==1);
    assign transport={11'd0,fault,rejected,held,state==LIVE,state!=IDLE && state!=LIVE};

    always @(posedge clk) begin
        prepare<=0; start<=0; stop<=0; flush<=0;
        if(reset) begin
            state<=IDLE; active<=0; held<=0; rejected<=0; fault<=0;
            cue<=0; last_cue<=16'hffff; row<=0;
        end else begin
            active<=selected;
            if(cancel) begin
                stop<=1; flush<=1; state<=IDLE; held<=0;
                fault<=lost; rejected<=play; last_cue<=16'hffff;
            end else if(play) begin
                rejected<=ticket!=dout || dout>=4096 || active==0;
                if(ticket==dout && dout<4096 && active!=0) begin
                    cue<=dout[11:0]; last_cue<=dout; state<=LOOK;
                    stop<=1; flush<=1; fault<=0;
                end
            end else begin
                if(control_write) begin
                    rejected<=dout!=2 && dout!=3;
                    if(dout==2 && state!=IDLE) held<=1;
                    if(dout==3) held<=0;
                end
                case(state)
                    LOOK: state<=RESOLVE;
                    RESOLVE: if(entry_valid) begin
                        if(entry[31:0]==0) begin
                            state<=IDLE; fault<=1; held<=0;
                        end else begin row<=entry; prepare<=1; state<=FILL; end
                    end
                    FILL: if(!prepare && primed) begin start<=1; state<=LIVE; end
                    LIVE: if(finished && !start) begin state<=IDLE; held<=0; end
                    default: ;
                endcase
            end
        end
    end
endmodule
