// Paired QSound slots. Match the writer, hardware voice and physical
// music slot before altering the gain word on the D002 commit.
module cps_early_gain(
    input wire clk, reset, replace_music, z80_bus, m1_n, mreq_n, rd_n,
    input wire [15:0] address, ix, input wire [7:0] value,
    output wire suppress_gain
);
    reg sync, muted, writer;
    assign suppress_gain=muted && writer && z80_bus && address==16'hd002 &&
        !value[7] && value[2:0]==6 && ix==16'hf600+{6'd0,value[6:3],6'd0};
    always @(posedge clk) begin
        if(reset) begin sync<=0; muted<=0; writer<=0; end
        else begin
            sync<=replace_music;
            muted<=sync;
            if(z80_bus && !m1_n && !mreq_n && !rd_n) writer<=address==16'h0a83;
        end
    end
endmodule
