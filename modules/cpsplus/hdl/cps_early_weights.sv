// Exact Q15 samples. One initial value followed by three 4-bit or seven
// 2-bit decrements. Both ports read the same table in opposite directions.
module cps_early_weights(
    input wire clk, input wire [15:0] samples, index,
    output reg [15:0] outgoing, incoming
);
    reg [29:0] table_rom[0:13311];
    initial $readmemh("cps_early_weights.hex",table_rom);
    wire narrow=samples==7200;
    wire [13:0] base=narrow ? 0 : samples==44096 ? 1800 : 7312;
    wire [15:0] bounded=index<samples ? index : 0;
    wire [15:0] mirror=samples==0 ? 0 : samples-1'b1-bounded;
    reg [29:0] a, b;
    reg [2:0] i, j;
    reg short_row;
    function automatic [15:0] value(input [29:0] row, input [2:0] n, input small_row);
        integer k;
        reg [5:0] delta;
        begin
            delta=0;
            if(small_row) begin
                for(k=0;k<3;k=k+1)
                    if(k<n) delta=delta+{2'b0,row[16+k*4+:4]};
            end else begin
                for(k=0;k<7;k=k+1)
                    if(k<n) delta=delta+{4'b0,row[16+k*2+:2]};
            end
            value=row[15:0]-{10'b0,delta};
        end
    endfunction
    always @(posedge clk) begin
        a<=table_rom[base+(narrow ? bounded[15:2] : {1'b0,bounded[15:3]})];
        b<=table_rom[base+(narrow ? mirror[15:2] : {1'b0,mirror[15:3]})];
        i<=narrow ? {1'b0,bounded[1:0]} : bounded[2:0];
        j<=narrow ? {1'b0,mirror[1:0]} : mirror[2:0];
        short_row<=narrow;
        outgoing<=value(a,i,short_row);
        incoming<=value(b,j,short_row);
    end
endmodule
