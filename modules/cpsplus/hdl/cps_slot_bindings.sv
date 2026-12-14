module cps_slot_bindings(
    input wire [26:0] board_n, input wire [31:0] board_sum,
    input wire [17:0] desc_n, input wire [31:0] desc_sum,
    input wire hyper, output reg [3:0] profile, output reg [23:0] keys
);
    always @* begin
        profile=0; keys=0;
        if(hyper && desc_n==18'd124104 && desc_sum==32'h58ac1241) profile=1;
        if(hyper && desc_n==18'd16 && desc_sum==32'he0a97898) begin profile=1; keys=24'h030801; end
        if(board_n==27'd28581952 && board_sum==32'h46869081 && desc_n==18'd48652 && desc_sum==32'h506bc70d) profile=2;
        if(board_n==27'd28581952 && board_sum==32'h46869081 && desc_n==18'd16 && desc_sum==32'h392a68ad) begin profile=2; keys=24'h000504; end
        if(board_n==27'd24911936 && board_sum==32'h033ddd19 && desc_n==18'd49264 && desc_sum==32'h9385fc34) profile=3;
        if(board_n==27'd24911936 && board_sum==32'h033ddd19 && desc_n==18'd16 && desc_sum==32'h094b2dad) begin profile=3; keys=24'h000001; end
        if(board_n==27'd24911936 && board_sum==32'hac96471f && desc_n==18'd49264 && desc_sum==32'h09c84c7d) profile=4;
        if(board_n==27'd24911936 && board_sum==32'hac96471f && desc_n==18'd16 && desc_sum==32'h2070382e) begin profile=4; keys=24'h000001; end
        if(board_n==27'd23339072 && board_sum==32'h16749162 && desc_n==18'd28776 && desc_sum==32'h8d5acc77) profile=5;
        if(board_n==27'd23339072 && board_sum==32'h16749162 && desc_n==18'd16 && desc_sum==32'heb3beef7) begin profile=5; keys=24'h000006; end
        if(board_n==27'd23339072 && board_sum==32'hef62dabe && desc_n==18'd28776 && desc_sum==32'h8d5acc77) profile=5;
        if(board_n==27'd23339072 && board_sum==32'hef62dabe && desc_n==18'd16 && desc_sum==32'heb3beef7) begin profile=5; keys=24'h000006; end
        if(board_n==27'd23339072 && board_sum==32'ha750b1b9 && desc_n==18'd28776 && desc_sum==32'h8d5acc77) profile=5;
        if(board_n==27'd23339072 && board_sum==32'ha750b1b9 && desc_n==18'd16 && desc_sum==32'heb3beef7) begin profile=5; keys=24'h000006; end
        if(board_n==27'd32776256 && board_sum==32'h4ae2fb41 && desc_n==18'd28932 && desc_sum==32'hf4044f93) profile=6;
        if(board_n==27'd32776256 && board_sum==32'h4ae2fb41 && desc_n==18'd16 && desc_sum==32'hbe738868) begin profile=6; keys=24'h000007; end
        if(board_n==27'd32776256 && board_sum==32'h6f731285 && desc_n==18'd28932 && desc_sum==32'hf4044f93) profile=6;
        if(board_n==27'd32776256 && board_sum==32'h6f731285 && desc_n==18'd16 && desc_sum==32'hbe738868) begin profile=6; keys=24'h000007; end
        if(board_n==27'd46407744 && board_sum==32'h1908c098 && desc_n==18'd36256 && desc_sum==32'h59b52feb) profile=7;
        if(board_n==27'd46407744 && board_sum==32'h1908c098 && desc_n==18'd16 && desc_sum==32'ha6dd4504) begin profile=7; keys=24'h000008; end
        if(board_n==27'd46407744 && board_sum==32'hf4e121e2 && desc_n==18'd36256 && desc_sum==32'h59b52feb) profile=7;
        if(board_n==27'd46407744 && board_sum==32'hf4e121e2 && desc_n==18'd16 && desc_sum==32'ha6dd4504) begin profile=7; keys=24'h000008; end
        if(board_n==27'd46407744 && board_sum==32'hbf49ac59 && desc_n==18'd32172 && desc_sum==32'h0b9f4af8) profile=8;
        if(board_n==27'd46407744 && board_sum==32'hbf49ac59 && desc_n==18'd16 && desc_sum==32'hf98fb15c) begin profile=8; keys=24'h000009; end
        if(board_n==27'd46407744 && board_sum==32'hde632d0b && desc_n==18'd32712 && desc_sum==32'ha187d030) profile=8;
        if(board_n==27'd46407744 && board_sum==32'hde632d0b && desc_n==18'd16 && desc_sum==32'h7700b6bf) begin profile=8; keys=24'h00000a; end
        if(board_n==27'd46407744 && board_sum==32'hefd2d4ed && desc_n==18'd35720 && desc_sum==32'h4064eb2d) profile=8;
        if(board_n==27'd46407744 && board_sum==32'hefd2d4ed && desc_n==18'd16 && desc_sum==32'hbbaab621) begin profile=8; keys=24'h00000b; end
        if(board_n==27'd109322368 && board_sum==32'h0654a4aa && desc_n==18'd77248 && desc_sum==32'he2c16737) profile=9;
        if(board_n==27'd109322368 && board_sum==32'h0654a4aa && desc_n==18'd16 && desc_sum==32'h679a74bb) begin profile=9; keys=24'h00000c; end
        if(board_n==27'd109322368 && board_sum==32'hc0391bf0 && desc_n==18'd77552 && desc_sum==32'h9924e41f) profile=10;
        if(board_n==27'd109322368 && board_sum==32'hc0391bf0 && desc_n==18'd16 && desc_sum==32'h32d21224) begin profile=10; keys=24'h00000d; end
    end
endmodule
