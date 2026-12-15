// Store the loop opening as the exact ADX bytes already accepted by the
// main decoder. Its predictor at the first byte belongs to the opening,
// distinct from the player's snapshot at the post-crossfade resume point.
module cps_early_head(
    input wire clk, reset, capture, first, take, rewind,
    input wire [7:0] data, input wire [63:0] history,
    input wire [15:0] c1, c2, length,
    output wire [31:0] pair
);
    reg [7:0] bytes[0:53999];
    reg [63:0] initial_history;
    reg [15:0] written, cursor;
    reg [7:0] sample_byte;
    reg reload;
    wire ready, valid;
    wire [15:0] left, right;
    // Overlap the synchronous read with consumption of the previous byte.
    // No reads are consumed until the complete opening has been captured.
    wire send=written==length && cursor<length && !reload;
    wire [15:0] following=cursor+{15'b0,send && ready};
    always @(posedge clk) begin
        if(capture && written<length) bytes[written]<=data;
        if(capture && first) initial_history<=history;
        if(reset) written<=0;
        else if(capture && written<length) written<=written+1'b1;
        sample_byte<=bytes[following];
        if(reset || rewind) cursor<=0;
        else cursor<=following;
        reload<=!reset && (rewind || (capture && first));
    end

    // Cover the decoder's frame collection gap with a short stereo FIFO.
    // Only the output player's actual sample advance consumes an entry.
    reg [31:0] fifo[0:15];
    reg [4:0] put, get;
    wire space=put!={~get[4],get[3:0]};
    assign pair=fifo[get[3:0]];
    always @(posedge clk) begin
        if(valid && space) fifo[put[3:0]]<={right,left};
        if(reset || rewind) begin put<=0; get<=0; end
        else begin
            if(valid && space) put<=put+1'b1;
            if(take) get<=get+1'b1;
        end
    end
    cpsplus_adx decode(.clk(clk),.rst(reset),.clr(rewind),.stereo(1'b1),
        .c1(c1),.c2(c2),.din(sample_byte),.din_valid(send),.din_ready(ready),
        .pcm_l(left),.pcm_r(right),.pcm_valid(valid),.pcm_ready(space),
        .hist_in(initial_history),.hist_load(reload),.hist_out(),.busy(),.eof());
endmodule
