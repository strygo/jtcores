// All supported crossfades are aligned stereo ADX (36 bytes per 32 samples).
// Divide by 36 over 24 clocks, well inside the first 16 KiB fill.
module cps_slot_position(input wire clk, input wire [23:0] offset, output wire [31:0] samples);
    reg [23:0] source, value;
    reg [5:0] remainder;
    reg [4:0] left;
    wire [6:0] step={remainder,value[23]};
    always @(posedge clk) begin
        if(source!=offset) begin
            source<=offset; value<=offset; remainder<=0; left<=24;
        end else if(|left) begin
            value<={value[22:0],step>=36};
            remainder<=step>=36 ? step[5:0]-6'd36 : step[5:0];
            left<=left-1'b1;
        end
    end
    assign samples={3'd0,value,5'd0};
endmodule
