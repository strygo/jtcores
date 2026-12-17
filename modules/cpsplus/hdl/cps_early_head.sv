// Store the loop opening as the exact ADX bytes already accepted by the
// main decoder. Its predictor at the first byte belongs to the opening,
// distinct from the player's snapshot at the post-crossfade resume point.
module cps_early_head(
    input wire clk, reset, capture, first, take, rewind,
    input wire [7:0] data, input wire [63:0] history,
    input wire [15:0] c1, c2, length, input wire stereo,
    output wire [31:0] pair
);
    reg [7:0] bytes[0:53999];
    reg [63:0] initial_history;
    reg [15:0] written, cursor;
    reg [7:0] sample_byte;
    reg reload;
    wire ready, valid;
    wire [15:0] left, right;
    // Read directly at the registered cursor. Keep the returned byte
    // stable through decoder stalls. A bubble between bytes is hidden
    // by the stereo FIFO, even at the accelerated simulation sample rate.
    reg [15:0] limit;
    reg complete, send;
    wire fetch=complete && !send && cursor<limit;
    always @(posedge clk) begin
        limit<=length;
        if(capture && !complete) bytes[written]<=data;
        if(capture && first) initial_history<=history;
        if(reset) begin written<=0; complete<=0; end
        else if(capture && !complete) begin
            written<=written+1'b1;
            complete<=written+1'b1==limit;
        end

        if(fetch) sample_byte<=bytes[cursor];
        if(reset || rewind) begin cursor<=0; send<=0; end
        else if(fetch) begin cursor<=cursor+1'b1; send<=1; end
        else if(ready) send<=0;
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
    cpsplus_adx decode(.clk(clk),.rst(reset),.clr(rewind),.stereo(stereo),
        .c1(c1),.c2(c2),.din(sample_byte),.din_valid(send),.din_ready(ready),
        .pcm_l(left),.pcm_r(right),.pcm_valid(valid),.pcm_ready(space),
        .hist_in(initial_history),.hist_load(reload),.hist_out(),.busy(),.eof());
endmodule
