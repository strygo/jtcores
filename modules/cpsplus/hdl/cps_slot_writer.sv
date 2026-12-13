// Hyper EX's 6D01 fast dispatch and 6FA0 music-gain check both read CFFB.
// Leave all storage, pause state, sequence traversal and other reads alone.
module cps_slot_writer(
    input wire clk, reset, replace_music, z80_bus, m1_n, mreq_n, rd_n,
    input wire [15:0] address, output wire override_read
);
    reg sync, muted, writer;
    always @(posedge clk) begin
        if(reset) begin sync<=0; muted<=0; writer<=0; end
        else begin
            sync<=replace_music;
            muted<=sync;
            if(z80_bus && !m1_n && !mreq_n && !rd_n)
                writer<=address==16'h6d01 || address==16'h6fa0;
        end
    end
    assign override_read=muted && writer && z80_bus && m1_n && !mreq_n && !rd_n &&
                         address==16'hcffb;
endmodule
