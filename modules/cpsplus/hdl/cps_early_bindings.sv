module cps_early_bindings(input wire [26:0] count,
    input wire [31:0] layout, sound, input wire [127:0] contract,
    output wire known, output reg [2:0] driver);
    always @* case(sound)
        32'h08f6b60e: driver=3'd1;
        32'ha4823a1b: driver=3'd1;
        32'h698e8b58: driver=3'd1;
        32'h4d4255b7: driver=3'd1;
        32'he21a03c4: driver=3'd1;
        32'hf3dd1367: driver=3'd2;
        32'h08d63519: driver=3'd2;
        32'h3692f6e5: driver=3'd2;
        32'h59df2a63: driver=3'd2;
        32'hb8367eb5: driver=3'd3;
        32'h57b29519: driver=3'd4;
        default: driver=0;
    endcase
    assign known=
        (count==27'd3473472 && layout==32'h32390b55 && sound==32'h57b29519 && contract==128'h000001000000001a00010d044d535043) ||
        (count==27'd3473472 && layout==32'hb9780006 && sound==32'hf3dd1367 && contract==128'h000001000000002000010d044d535043) ||
        (count==27'd3473472 && layout==32'hc450dcac && sound==32'h4d4255b7 && contract==128'h000001000000001b00010d044d535043) ||
        (count==27'd3473472 && layout==32'hc4c40c6e && sound==32'hf3dd1367 && contract==128'h000001000000002000010d044d535043) ||
        (count==27'd3473472 && layout==32'he74ce2fc && sound==32'hb8367eb5 && contract==128'h001601001514111300050d044d535043) ||
        (count==27'd3473472 && layout==32'he74ce2fc && sound==32'hb8367eb5 && contract==128'h001601001514121300050d044d535043) ||
        (count==27'd4522048 && layout==32'h39fdb888 && sound==32'h3692f6e5 && contract==128'h000001000000001800010d044d535043) ||
        (count==27'd4522048 && layout==32'h89634fdc && sound==32'h3692f6e5 && contract==128'h000001000000001800010d044d535043) ||
        (count==27'd5570624 && layout==32'h0b5051f3 && sound==32'h59df2a63 && contract==128'h000001000000001700010d044d535043) ||
        (count==27'd5570624 && layout==32'h1f1d58de && sound==32'h08d63519 && contract==128'h0000010000001f1e00020d044d535043) ||
        (count==27'd5570624 && layout==32'h3730b2fb && sound==32'h59df2a63 && contract==128'h000001000000001700010d044d535043) ||
        (count==27'd5570624 && layout==32'h7e6cf24a && sound==32'h08d63519 && contract==128'h0000010000001f1e00020d044d535043) ||
        (count==27'd5832768 && layout==32'h80c697d6 && sound==32'h698e8b58 && contract==128'h000001000000001000010d044d535043) ||
        (count==27'd7667776 && layout==32'h0284fbb0 && sound==32'ha4823a1b && contract==128'h0000010000001d1c00020d044d535043) ||
        (count==27'd8192064 && layout==32'h9472e10d && sound==32'h08f6b60e && contract==128'h0000010000001d1c00020d044d535043) ||
        (count==27'd12722240 && layout==32'h42fe991f && sound==32'he21a03c4 && contract==128'h000001000000001900010e044d535043);
endmodule
