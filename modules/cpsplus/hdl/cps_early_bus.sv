// Consume the selected command flags from the disk reader. A dry or
// rejected slot must never change a command observed by the sound CPU.
// The caller keeps the flags for lookup stable through issue.
module cps_early_bus(
    input wire clk, reset, admitted, qsound,
    input wire [7:0] latch, fade_latch, idle,
    input wire [15:0] stops,
    input wire cs, rnw, input wire [1:0] dsn,
    input wire [23:1] addr, input wire [7:0] data,
    input wire [2:0] action,
    output wire [7:0] prefetch, output wire [15:0] lookup, output wire [7:0] native_latch,
    output wire issue, gate, play, stop, fade, output wire [15:0] level
);
    // Same 2-FF synchronizer and three stable samples as the resident tap.
    reg [7:0] s0, s1, s2, current, fade0, fade1;
    reg [1:0] stable;
    reg edge_latch, held;
    reg [15:0] cmd;
    reg [15:0] arg;
    wire bus=cs && !rnw && !dsn[0] && addr[23:5]==19'h78c00;
    wire post=bus && dsn[1] && addr[4:1]==15 && data==0;
    always @(posedge clk) begin
        if(reset) begin
            s0<=255; s1<=255; s2<=255; current<=255;
            fade0<=0; fade1<=0; stable<=0; edge_latch<=0;
            held<=0; cmd<=0; arg<=0;
        end else begin
            s0<=latch; s1<=s0; fade0<=fade_latch; fade1<=fade0;
            edge_latch<=0;
            if(s1!=s2) begin s2<=s1; stable<=3; end
            else if(stable!=0) begin
                stable<=stable-1'b1;
                if(stable==1 && s1!=current) begin current<=s1; edge_latch<=1; end
            end
            held<=post;
            if(bus) case(addr[4:1])
                0: cmd[15:8]<=data;
                1: cmd[7:0]<=data;
                3: arg[15:8]<=data;
                4: arg[7:0]<=data;
                default: ;
            endcase
        end
    end
    // Read each slot alongside the command register. Even a QSound
    // strobe immediately following the low byte sees the new flags.
    wire [7:0] next_low=bus && addr[4:1]==1 ? data : cmd[7:0];
    wire [7:0] next_latch=stable==1 && s1==s2 ? s1 : current;
    assign prefetch=qsound ? (reset ? 8'd0 : next_low) : (reset ? 8'hff : next_latch);
    assign lookup=qsound ? cmd : {8'b0,current};
    wire direct=qsound ? cmd<256 : current<240;
    assign issue=admitted && (qsound ? post && !held : edge_latch);
    assign play=issue && direct && action[0];
    assign stop=issue && (direct ? action[1] :
                          qsound ? cmd==16'hff00 : stops[current[3:0]]);
    assign fade=issue && qsound && (cmd==16'hff06 || cmd==16'hff07);
    assign level=qsound ? arg : {8'b0,fade1};
    assign gate=admitted && direct && action[2] && (!qsound || post);
    assign native_latch=gate && !qsound ? idle : latch;
endmodule
