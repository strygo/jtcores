module cps_slot_bindings(
    input wire [26:0] board_n, input wire [31:0] board_sum,
    input wire [17:0] desc_n, input wire [31:0] desc_sum,
    input wire hyper, output reg [3:0] profile, output reg [23:0] keys, output reg [31:0] legacy_routes
);
    always @* begin
        profile=0; keys=0; legacy_routes=0;
        if(hyper && desc_n==18'd124104 && desc_sum==32'h58ac1241) profile=1;
        if(hyper && desc_n==18'd16 && desc_sum==32'he0a97898) begin profile=1; keys=24'h030801; legacy_routes=32'h00000000; end
        if(board_n==27'd28581952 && board_sum==32'h46869081 && desc_n==18'd48652 && desc_sum==32'h506bc70d) profile=2;
        if(board_n==27'd28581952 && board_sum==32'h46869081 && desc_n==18'd16 && desc_sum==32'h392a68ad) begin profile=2; keys=24'h000504; legacy_routes=32'h00000000; end
        if(board_n==27'd24911936 && board_sum==32'h033ddd19 && desc_n==18'd49264 && desc_sum==32'h9385fc34) profile=3;
        if(board_n==27'd24911936 && board_sum==32'h033ddd19 && desc_n==18'd16 && desc_sum==32'h094b2dad) begin profile=3; keys=24'h000001; legacy_routes=32'h00000000; end
        if(board_n==27'd24911936 && board_sum==32'hac96471f && desc_n==18'd49264 && desc_sum==32'h09c84c7d) profile=4;
        if(board_n==27'd24911936 && board_sum==32'hac96471f && desc_n==18'd16 && desc_sum==32'h2070382e) begin profile=4; keys=24'h000001; legacy_routes=32'h00000000; end
        if(board_n==27'd23339072 && board_sum==32'h16749162 && desc_n==18'd28776 && desc_sum==32'h8d5acc77) profile=5;
        if(board_n==27'd23339072 && board_sum==32'h16749162 && desc_n==18'd16 && desc_sum==32'heb3beef7) begin profile=5; keys=24'h000006; legacy_routes=32'h00000000; end
        if(board_n==27'd23339072 && board_sum==32'hef62dabe && desc_n==18'd28776 && desc_sum==32'h8d5acc77) profile=5;
        if(board_n==27'd23339072 && board_sum==32'hef62dabe && desc_n==18'd16 && desc_sum==32'heb3beef7) begin profile=5; keys=24'h000006; legacy_routes=32'h00000000; end
        if(board_n==27'd23339072 && board_sum==32'ha750b1b9 && desc_n==18'd28776 && desc_sum==32'h8d5acc77) profile=5;
        if(board_n==27'd23339072 && board_sum==32'ha750b1b9 && desc_n==18'd16 && desc_sum==32'heb3beef7) begin profile=5; keys=24'h000006; legacy_routes=32'h00000000; end
        if(board_n==27'd32776256 && board_sum==32'h4ae2fb41 && desc_n==18'd28932 && desc_sum==32'hf4044f93) profile=6;
        if(board_n==27'd32776256 && board_sum==32'h4ae2fb41 && desc_n==18'd16 && desc_sum==32'hbe738868) begin profile=6; keys=24'h000007; legacy_routes=32'h00000000; end
        if(board_n==27'd32776256 && board_sum==32'h6f731285 && desc_n==18'd28932 && desc_sum==32'hf4044f93) profile=6;
        if(board_n==27'd32776256 && board_sum==32'h6f731285 && desc_n==18'd16 && desc_sum==32'hbe738868) begin profile=6; keys=24'h000007; legacy_routes=32'h00000000; end
        if(board_n==27'd46407744 && board_sum==32'h1908c098 && desc_n==18'd36256 && desc_sum==32'h59b52feb) profile=7;
        if(board_n==27'd46407744 && board_sum==32'h1908c098 && desc_n==18'd16 && desc_sum==32'ha6dd4504) begin profile=7; keys=24'h000008; legacy_routes=32'h00000000; end
        if(board_n==27'd46407744 && board_sum==32'hf4e121e2 && desc_n==18'd36256 && desc_sum==32'h59b52feb) profile=7;
        if(board_n==27'd46407744 && board_sum==32'hf4e121e2 && desc_n==18'd16 && desc_sum==32'ha6dd4504) begin profile=7; keys=24'h000008; legacy_routes=32'h00000000; end
        if(board_n==27'd46407744 && board_sum==32'hbf49ac59 && desc_n==18'd32172 && desc_sum==32'h0b9f4af8) profile=8;
        if(board_n==27'd46407744 && board_sum==32'hbf49ac59 && desc_n==18'd16 && desc_sum==32'hf98fb15c) begin profile=8; keys=24'h000009; legacy_routes=32'h00000000; end
        if(board_n==27'd46407744 && board_sum==32'hde632d0b && desc_n==18'd32712 && desc_sum==32'ha187d030) profile=8;
        if(board_n==27'd46407744 && board_sum==32'hde632d0b && desc_n==18'd16 && desc_sum==32'h7700b6bf) begin profile=8; keys=24'h00000a; legacy_routes=32'h00000000; end
        if(board_n==27'd46407744 && board_sum==32'hefd2d4ed && desc_n==18'd35720 && desc_sum==32'h4064eb2d) profile=8;
        if(board_n==27'd46407744 && board_sum==32'hefd2d4ed && desc_n==18'd16 && desc_sum==32'hbbaab621) begin profile=8; keys=24'h00000b; legacy_routes=32'h00000000; end
        if(board_n==27'd109322368 && board_sum==32'h0654a4aa && desc_n==18'd77248 && desc_sum==32'he2c16737) profile=9;
        if(board_n==27'd109322368 && board_sum==32'h0654a4aa && desc_n==18'd16 && desc_sum==32'h679a74bb) begin profile=9; keys=24'h00000c; legacy_routes=32'h1f2817a3; end
        if(board_n==27'd109322368 && board_sum==32'hc0391bf0 && desc_n==18'd77552 && desc_sum==32'h9924e41f) profile=10;
        if(board_n==27'd109322368 && board_sum==32'hc0391bf0 && desc_n==18'd16 && desc_sum==32'h32d21224) begin profile=10; keys=24'h00000d; legacy_routes=32'hca0d4296; end
    end
endmodule
module cps_device_binding(
    input wire [31:0] layout64, layout128, sound_sum, board_sum,
    input wire [26:0] board_n, input wire [127:0] contract,
    output wire extended, output reg [3:0] binding, policy_id, output reg [31:0] routes, output reg [16:0] stock_gain
);
    assign extended=layout128==32'h3bb90bc3 || layout128==32'h62f9cb14 || layout128==32'h7df8519d || layout128==32'h991698b9 || layout128==32'hbbd4da9a || layout128==32'hc707cf76;
    always @* begin
        binding=0; policy_id=0; routes=0; stock_gain=0;
        if(board_n==27'd46407744 && layout64==32'h9126fbe6 && sound_sum==32'hf4b0729e &&
           contract==128'h0000010000030801000301044d535043) begin binding=4'd1; policy_id=4'd8; routes=32'h00000000; end
        if(board_n==27'd46407744 && layout64==32'h9126fbe6 && sound_sum==32'hfb0426ce &&
           contract==128'h0000010000030801000301044d535043) begin binding=4'd1; policy_id=4'd8; routes=32'h00000000; end
        if(board_n==27'd28581952 && layout64==32'h329c26a6 && sound_sum==32'h5d18eb4c &&
           contract==128'h0000010000000504000202044d535043) begin binding=4'd2; policy_id=4'd2; routes=32'h00000000; end
        if(board_n==27'd24911936 && layout64==32'h25492382 && sound_sum==32'h0a7b94d9 &&
           contract==128'h0000010000000001000103044d535043) begin binding=4'd3; policy_id=4'd3; routes=32'h00000000; end
        if(board_n==27'd24911936 && layout64==32'h25492382 && sound_sum==32'h03e52ac4 &&
           contract==128'h0000010000000001000104044d535043) begin binding=4'd4; policy_id=4'd3; routes=32'h00000000; end
        if(board_n==27'd23339072 && layout64==32'h163a956b && sound_sum==32'he8238a67 &&
           contract==128'h0000010000000006000105044d535043) begin binding=4'd5; policy_id=4'd5; routes=32'h00000000; end
        if(board_n==27'd32776256 && layout64==32'h6656c189 && sound_sum==32'h13e39a17 &&
           contract==128'h0000010000000007000106044d535043) begin binding=4'd6; policy_id=4'd6; routes=32'h00000000; end
        if(board_n==27'd32776256 && layout64==32'h031065b8 && sound_sum==32'h13e39a17 &&
           contract==128'h0000010000000007000106044d535043) begin binding=4'd6; policy_id=4'd6; routes=32'h00000000; end
        if(board_n==27'd46407744 && layout64==32'h9e6eb551 && sound_sum==32'hd360f2d6 &&
           contract==128'h0000010000000008000107044d535043) begin binding=4'd7; policy_id=4'd7; routes=32'h00000000; end
        if(board_n==27'd46407744 && layout64==32'h9e6eb551 && sound_sum==32'h136eaefe &&
           contract==128'h0000010000000008000107044d535043) begin binding=4'd7; policy_id=4'd7; routes=32'h00000000; end
        if(board_n==27'd46407744 && layout64==32'ha494d3c5 && sound_sum==32'hb9e3ebb4 &&
           contract==128'h0000010000000009000108044d535043) begin binding=4'd8; policy_id=4'd0; routes=32'h00000000; end
        if(board_n==27'd46407744 && layout64==32'ha494d3c5 && sound_sum==32'hb47fe2a0 &&
           contract==128'h000001000000000a000108044d535043) begin binding=4'd8; policy_id=4'd0; routes=32'h00000000; end
        if(board_n==27'd46407744 && layout64==32'ha494d3c5 && sound_sum==32'hdc2e0e33 &&
           contract==128'h000001000000000b000108044d535043) begin binding=4'd8; policy_id=4'd0; routes=32'h00000000; end
        if(board_n==27'd109322368 && layout128==32'h991698b9 && sound_sum==32'h5a7a13ca && board_sum==32'h0654a4aa &&
           contract==128'h000001000000000c010109044d535043) begin binding=4'd9; policy_id=4'd0; routes=32'h1f2817a3; end
        if(board_n==27'd109322368 && layout128==32'h991698b9 && sound_sum==32'h5a7a13ca && board_sum==32'hc0391bf0 &&
           contract==128'h000001000000000d01010a044d535043) begin binding=4'd10; policy_id=4'd0; routes=32'hca0d4296; end
        if(board_n==27'd92545152 && layout128==32'h3bb90bc3 && sound_sum==32'h3668bb9f &&
           contract==128'h0000010000030801000301044d535043) begin binding=4'd1; policy_id=4'd1; routes=32'h00000000; end
        if(board_n==27'd92545152 && layout128==32'h3bb90bc3 && sound_sum==32'h39dcefcf &&
           contract==128'h0000010000030801000301044d535043) begin binding=4'd1; policy_id=4'd1; routes=32'h00000000; end
        if(board_n==27'd46407744 && layout64==32'h9e6eb551 && sound_sum==32'h51656b31 &&
           contract==128'h0000010000000008000107044d535043) begin binding=4'd7; policy_id=4'd7; routes=32'h00000000; end
        if(board_n==27'd46407744 && layout64==32'h9e6eb551 && sound_sum==32'h51198ca7 &&
           contract==128'h0000010000000008000107044d535043) begin binding=4'd7; policy_id=4'd7; routes=32'h00000000; end
        if(board_n==27'd46407744 && layout64==32'h9e6eb551 && sound_sum==32'hd903958d &&
           contract==128'h0000010000000008000107044d535043) begin binding=4'd7; policy_id=4'd11; routes=32'h00000000; end
        if(board_n==27'd46407744 && layout64==32'h9e6eb551 && sound_sum==32'hd97f721b &&
           contract==128'h0000010000000008000107044d535043) begin binding=4'd7; policy_id=4'd11; routes=32'h00000000; end
        if(board_n==27'd46407744 && layout64==32'ha494d3c5 && sound_sum==32'hbdd27afa &&
           contract==128'h000001000000002100010d044d535043) begin binding=4'd13; policy_id=4'd0; routes=32'h00000000; end
        if(board_n==27'd92807296 && layout128==32'h62f9cb14 && sound_sum==32'h2aa398b6 &&
           contract==128'h000001000000000e01010b044d535043) begin binding=4'd11; policy_id=4'd0; routes=32'hb22d5c43; end
        if(board_n==27'd92545152 && layout128==32'hc707cf76 && sound_sum==32'h070aa349 &&
           contract==128'h000001000000000e01010b044d535043) begin binding=4'd11; policy_id=4'd0; routes=32'hb22d5c43; end
        if(board_n==27'd92807296 && layout128==32'hbbd4da9a && sound_sum==32'hdab89a4a &&
           contract==128'h000001000000000e01010b044d535043) begin binding=4'd11; policy_id=4'd0; routes=32'hb22d5c43; end
        if(board_n==27'd97525888 && layout128==32'h7df8519d && sound_sum==32'hcb239534 &&
           contract==128'h000001000000000f01010c044d535043) begin binding=4'd12; policy_id=4'd0; routes=32'h5e257d1e; end
        if(board_n==27'd46407744 && layout64==32'h74f8b9bc && sound_sum==32'h27a7d7c8 && contract==128'h03080100012a292401060e044d535043) begin binding=14; policy_id=4'd3; stock_gain=17'h00b03; end
        if(board_n==27'd46407744 && layout64==32'h74f8b9bc && sound_sum==32'h27a7d7c8 && contract==128'h2c2b01002827262502060e044d535043) begin binding=14; policy_id=4'd3; stock_gain=17'h00b03; end
        if(board_n==27'd46407744 && layout64==32'ha4ba4aec && sound_sum==32'h27a7d7c8 && contract==128'h03080100012a292401060e044d535043) begin binding=14; policy_id=4'd3; stock_gain=17'h00b03; end
        if(board_n==27'd46407744 && layout64==32'ha4ba4aec && sound_sum==32'h27a7d7c8 && contract==128'h2c2b01002827262502060e044d535043) begin binding=14; policy_id=4'd3; stock_gain=17'h00b03; end
        if(board_n==27'd46407744 && layout64==32'h9126fbe6 && sound_sum==32'h27a7d7c8 && contract==128'h03080100012a292401060e044d535043) begin binding=14; policy_id=4'd3; stock_gain=17'h00b03; end
        if(board_n==27'd46407744 && layout64==32'h9126fbe6 && sound_sum==32'h27a7d7c8 && contract==128'h2c2b01002827262502060e044d535043) begin binding=14; policy_id=4'd3; stock_gain=17'h00b03; end
        if(board_n==27'd32776256 && layout64==32'h6656c189 && sound_sum==32'hd675a294 && contract==128'h000001000000000700010e044d535043) begin binding=14; policy_id=4'd6; stock_gain=17'h00b03; end
        if(board_n==27'd28581952 && layout64==32'h329c26a6 && sound_sum==32'h5d18eb4c && contract==128'h000001000000050400020e044d535043) begin binding=14; policy_id=4'd2; stock_gain=17'h00b03; end
        if(board_n==27'd23339072 && layout64==32'h3eb7895e && sound_sum==32'h8b2e7cc8 && contract==128'h000001000000000600010e044d535043) begin binding=14; policy_id=4'd5; stock_gain=17'h00b00; end
        if(board_n==27'd28581952 && layout64==32'h0f6ac411 && sound_sum==32'h5d18eb4c && contract==128'h000001000000050400020e044d535043) begin binding=14; policy_id=4'd2; stock_gain=17'h00b03; end
        if(board_n==27'd28581952 && layout64==32'h51152177 && sound_sum==32'h5d18eb4c && contract==128'h000001000000000700010e044d535043) begin binding=14; policy_id=4'd10; stock_gain=17'h00b03; end
        if(board_n==27'd28581952 && layout64==32'h34538546 && sound_sum==32'h5d18eb4c && contract==128'h000001000000000700010e044d535043) begin binding=14; policy_id=4'd10; stock_gain=17'h00b03; end
        if(board_n==27'd32776256 && layout64==32'h031065b8 && sound_sum==32'hd675a294 && contract==128'h000001000000000700010e044d535043) begin binding=14; policy_id=4'd6; stock_gain=17'h00b03; end
        if(board_n==27'd28581952 && layout64==32'h3d4a67d1 && sound_sum==32'h5d18eb4c && contract==128'h000001000000050400020e044d535043) begin binding=14; policy_id=4'd2; stock_gain=17'h00b03; end
        if(board_n==27'd23339072 && layout64==32'h09c1bcb0 && sound_sum==32'h8b2e7cc8 && contract==128'h000001000000000600010e044d535043) begin binding=14; policy_id=4'd5; stock_gain=17'h00b00; end
        if(board_n==27'd23339072 && layout64==32'h163a956b && sound_sum==32'h8b2e7cc8 && contract==128'h000001000000000600010e044d535043) begin binding=14; policy_id=4'd5; stock_gain=17'h00b00; end
        if(board_n==27'd18096192 && layout64==32'h6b0aed08 && sound_sum==32'h285dc46b && contract==128'h000001000000002300010e044d535043) begin binding=14; policy_id=4'd12; stock_gain=17'h12009; end
        if(board_n==27'd18096192 && layout64==32'h5798c2f8 && sound_sum==32'h285dc46b && contract==128'h000001000000002300010e044d535043) begin binding=14; policy_id=4'd12; stock_gain=17'h12009; end
        if(board_n==27'd18096192 && layout64==32'hd6da2a24 && sound_sum==32'h285dc46b && contract==128'h000001000000002300010e044d535043) begin binding=14; policy_id=4'd12; stock_gain=17'h12009; end
        if(board_n==27'd19537984 && layout64==32'h9e0286fe && sound_sum==32'heb247e8c && contract==128'h03080100012a292401060e044d535043) begin binding=14; policy_id=4'd9; stock_gain=17'h00ad1; end
        if(board_n==27'd19537984 && layout64==32'h9e0286fe && sound_sum==32'heb247e8c && contract==128'h2c2b01002827262502060e044d535043) begin binding=14; policy_id=4'd9; stock_gain=17'h00ad1; end
        if(board_n==27'd19537984 && layout64==32'h7d10db03 && sound_sum==32'heb247e8c && contract==128'h03080100012a292401060e044d535043) begin binding=14; policy_id=4'd9; stock_gain=17'h00ad1; end
        if(board_n==27'd19537984 && layout64==32'h7d10db03 && sound_sum==32'heb247e8c && contract==128'h2c2b01002827262502060e044d535043) begin binding=14; policy_id=4'd9; stock_gain=17'h00ad1; end
        if(board_n==27'd24911936 && layout64==32'hf25b9f4f && sound_sum==32'h400f5fab && contract==128'h03080100012a292401060e044d535043) begin binding=14; policy_id=4'd3; stock_gain=17'h00ad8; end
        if(board_n==27'd24911936 && layout64==32'hf25b9f4f && sound_sum==32'h400f5fab && contract==128'h2c2b01002827262502060e044d535043) begin binding=14; policy_id=4'd3; stock_gain=17'h00ad8; end
        if(board_n==27'd24911936 && layout64==32'h25492382 && sound_sum==32'h400f5fab && contract==128'h03000100012a292401050e044d535043) begin binding=14; policy_id=4'd3; stock_gain=17'h00ad8; end
        if(board_n==27'd24911936 && layout64==32'h25492382 && sound_sum==32'h400f5fab && contract==128'h2c2b01002827262502060e044d535043) begin binding=14; policy_id=4'd3; stock_gain=17'h00ad8; end
        if(board_n==27'd24911936 && layout64==32'hc4921a49 && sound_sum==32'h400f5fab && contract==128'h03080100012a292401060e044d535043) begin binding=14; policy_id=4'd3; stock_gain=17'h00ad8; end
        if(board_n==27'd24911936 && layout64==32'hc4921a49 && sound_sum==32'h400f5fab && contract==128'h2c2b01002827262502060e044d535043) begin binding=14; policy_id=4'd3; stock_gain=17'h00ad8; end
        if(board_n==27'd19537984 && layout64==32'heefb095c && sound_sum==32'heb247e8c && contract==128'h03080100012a292401060e044d535043) begin binding=14; policy_id=4'd9; stock_gain=17'h00ad1; end
        if(board_n==27'd19537984 && layout64==32'heefb095c && sound_sum==32'heb247e8c && contract==128'h2c2b01002827262502060e044d535043) begin binding=14; policy_id=4'd9; stock_gain=17'h00ad1; end
        if(board_n==27'd24911936 && layout64==32'h25492382 && sound_sum==32'h400f5fab && contract==128'h03080100012a292401060e044d535043) begin binding=14; policy_id=4'd3; stock_gain=17'h00ad8; end
    end
endmodule
module cps_stock_media(input wire [7:0] id,
    output reg [31:0] actions, output reg [2:0] mode);
    always @* begin
        actions=0; mode=0;
        case(id)
            8'd6: begin actions=32'hae29e176; mode=3'd0; end
            8'd4: begin actions=32'h53862a29; mode=3'd0; end
            8'd5: begin actions=32'hacf8f885; mode=3'd0; end
            8'd7: begin actions=32'h777d7fc8; mode=3'd0; end
            8'd35: begin actions=32'h189587ff; mode=3'd4; end
            8'd36: begin actions=32'h69571a41; mode=3'd1; end
            8'd1: begin actions=32'hbaf09b99; mode=3'd0; end
            8'd3: begin actions=32'hbaf09b99; mode=3'd0; end
            8'd37: begin actions=32'h46339906; mode=3'd1; end
            8'd38: begin actions=32'h513380b9; mode=3'd3; end
            8'd39: begin actions=32'hd4f1cd4e; mode=3'd2; end
            8'd40: begin actions=32'hd4f1cd4e; mode=3'd2; end
            8'd41: begin actions=32'h1e9cdbb8; mode=3'd1; end
            8'd42: begin actions=32'h171db9d6; mode=3'd0; end
            8'd43: begin actions=32'hf6afa19f; mode=3'd2; end
            8'd44: begin actions=32'hf6afa19f; mode=3'd2; end
            8'd8: begin actions=32'h698188f7; mode=3'd0; end
            default: ;
        endcase
    end
endmodule
