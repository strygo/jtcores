// Only admitted EX pause receivers see an altered CFFB at the original
// music volume read. Stock Alpha 2 has no receiver. Check IX at D002.
module cps_slot_writer(
    input wire clk, reset, replace_music, z80_bus, m1_n, mreq_n, rd_n,
    input wire [16:0] stock_gain, input wire [3:0] profile, input wire [15:0] address, ix,
    input wire [7:0] value, output wire suppress_gain, override_read
);
    reg sync, muted, writer, volume;
    wire [15:0] voice={12'd0,value[6:3]};
    wire [15:0] music_ix=profile==14 && stock_gain[16] ?
        16'hf880+(voice<<6)+(voice<<5)+(voice<<3) : 16'hf600+{6'b0,value[6:3],6'd0};
    assign suppress_gain=muted && (profile==2 || profile==14) && volume && z80_bus && address==16'hd002 &&
        !value[7] && value[2:0]==6 && ix==music_ix;
    always @(posedge clk) begin
        if(reset) begin sync<=0; muted<=0; writer<=0; volume<=0; end
        else begin
            sync<=replace_music;
            muted<=sync;
            if(z80_bus && !m1_n && !mreq_n && !rd_n)
                begin
                    volume<=address==(profile==14 ? stock_gain[15:0] : 16'h0b03);
                    case(profile)
                        1,3: writer<=address==16'h6d01 || address==16'h6fa0;
                        4: writer<=address==16'h6fa0;
                        5: writer<=address==16'h6ebb;
                        6: writer<=address==16'h6eca;
                        // The newer Ultra receiver first branches on CFFB at
                        // 0ac9. Older receivers jump straight to the 4d37 guard.
                        7: writer<=address==16'h0ac9 || address==16'h4d37;
                        default: writer<=0;
                    endcase
                end
        end
    end
    assign override_read=muted && writer && z80_bus && m1_n && !mreq_n && !rd_n &&
                         address==16'hcffb;
endmodule
