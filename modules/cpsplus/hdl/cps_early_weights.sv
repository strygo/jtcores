// Exact Q15 samples. One initial value followed by three 4-bit or seven
// 2-bit decrements. Both ports read the same table in opposite directions.
module cps_early_weights(
    input wire clk, input wire [15:0] samples, index,
    output reg [15:0] outgoing, incoming
);
    reg [29:0] table_rom[0:13311];
    initial $readmemh("cps_early_weights.hex",table_rom);

    // All three windows contain whole rows. Reverse the row number and
    // the position within a row independently, without a sample subtract.
    reg [13:0] first, last, offset, addr_a, addr_b;
    reg [2:0] digit, digit_addr, digit_rom;
    reg narrow, narrow_addr, narrow_rom;
    reg [29:0] a, b;
    wire [15:0] bounded=index<samples ? index : 0;
    always @(posedge clk) begin
        case(samples)
            7200:  begin first<=0;    last<=1799; end
            44096: begin first<=1800; last<=7311; end
            default: begin first<=7312; last<=13311; end
        endcase
        narrow<=samples==7200;
        offset<=samples==7200 ? bounded[15:2] : {1'b0,bounded[15:3]};
        digit<=bounded[2:0];

        addr_a<=first+offset;
        addr_b<=last-offset;
        digit_addr<=digit;
        narrow_addr<=narrow;

        a<=table_rom[addr_a];
        b<=table_rom[addr_b];
        digit_rom<=digit_addr;
        narrow_rom<=narrow_addr;
    end

    // Keep the ROM output mux, delta addition and Q15 subtraction in
    // separate stages. The player holds its sample until the next tick.
    function automatic [5:0] delta(input [13:0] row, input [2:0] n, input small_row);
        integer k;
        reg [5:0] total;
        begin
            total=0;
            if(small_row) begin
                for(k=0;k<3;k=k+1)
                    if(k<n[1:0]) total=total+{2'b0,row[k*4+:4]};
            end else begin
                for(k=0;k<7;k=k+1)
                    if(k<n) total=total+{4'b0,row[k*2+:2]};
            end
            delta=total;
        end
    endfunction
    reg [29:0] row_a, row_b;
    reg [2:0] pos_a, pos_b;
    reg short_row;
    reg [15:0] start_a, start_b;
    reg [5:0] diff_a, diff_b;
    always @(posedge clk) begin
        row_a<=a; row_b<=b;
        pos_a<=digit_rom; pos_b<=~digit_rom;
        short_row<=narrow_rom;

        start_a<=row_a[15:0]; start_b<=row_b[15:0];
        diff_a<=delta(row_a[29:16],pos_a,short_row);
        diff_b<=delta(row_b[29:16],pos_b,short_row);

        outgoing<=start_a-{10'b0,diff_a};
        incoming<=start_b-{10'b0,diff_b};
    end
endmodule
