// CPS+ 2.0, CPS-1: the controller's latch byte (clk, 96 MHz) handed to the
// sound CPU's clock (clk48) with a toggle and an acknowledge.
//
// The fast side registers the byte in q only while no hand-off is pending,
// and flips tog when it does. The slow side synchronizes tog with two flops
// and loads dout from q on a change, then acknowledges. q is stable for at
// least two clk48 periods before dout samples it, so dout never holds a byte
// made of two values. cps_latch_cdc.sdc bounds the q -> dout bus path.
// A change that comes while a hand-off is pending is taken by the next one:
// dout always ends on the current byte, about three clk48 periods late.
//
// DIRECT (bench mutation only) samples din straight into clk48, as the core
// did before.
module cps_latch_cdc #(parameter DIRECT=1'b0) (
    input  wire       clk,          // 96 MHz
    input  wire       clk48,
    input  wire [7:0] din,          // clk domain
    output reg  [7:0] dout=8'hff    // clk48 domain
);
    (* preserve *) reg [7:0] q=8'hff;
    reg       tog=1'b0;
    reg [1:0] ack_s=2'b00;
    reg [1:0] tog_s=2'b00;
    reg       ack=1'b0;

    always @(posedge clk) begin
        ack_s <= {ack_s[0], ack};
        if (ack_s[1]==tog && din!=q) begin
            q   <= din;
            tog <= ~tog;
        end
    end

    always @(posedge clk48) begin
        tog_s <= {tog_s[0], tog};
        if (DIRECT) dout <= din;
        else if (tog_s[1]!=ack) begin
            dout <= q;
            ack  <= tog_s[1];
        end
    end
endmodule
