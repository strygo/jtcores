// Match the board before allowing IOCTL index 6 to arm loose audio.
// An ordinary ROM download without a descriptor leaves the disk path off.
module cps_early_launch(
    input wire clk, powerup, qsound,
    input wire rom_wr, input wire [26:0] rom_addr, input wire [7:0] rom_data,
    input wire catalog, cat_wr, input wire [26:0] cat_addr, input wire [7:0] cat_data,
    output reg armed, output reg [2:0] driver, output reg [3:0] profile, output reg [39:0] ids
);
    function automatic [31:0] crc(input [31:0] prev, input [7:0] b);
        integer i;
        begin
            crc=prev ^ {24'b0,b};
            for(i=0;i<8;i=i+1) crc=(crc>>1) ^ (crc[0] ? 32'hedb88320 : 32'b0);
        end
    endfunction
    reg [26:0] count;
    reg [31:0] sum, header_sum, z80_sum;
    reg [15:0] z80_first, z80_end;
    reg [191:0] desc;
    reg [4:0] length;
    reg bad, invalid, sending;
    wire [26:0] first={1'b0,z80_first,10'b0}+27'd64;
    wire [26:0] limit={1'b0,z80_end,10'b0}+27'd64;
    wire [31:0] step=crc(sum,rom_data);
    wire [127:0] contract=desc[127:0];
    wire known;
    wire [2:0] decoded;
    cps_early_bindings bindings(.count(count),.layout(header_sum),.sound(~z80_sum),
        .contract(contract),.known(known),.driver(decoded));
    always @(posedge clk) begin
        if(powerup) begin
            count<=0; sum<='1; length<=0; bad<=1; invalid<=1; sending<=0;
            driver<=0; armed<=0; ids<=0; profile<=0;
        end else begin
            sending<=catalog;
            if(rom_wr || catalog) begin driver<=0; armed<=0; ids<=0; profile<=0; end
            if(rom_wr) begin
                if(rom_addr==0) begin
                    bad<=0; sum<=crc(32'hffffffff,rom_data); count<=1;
                end else begin
                    if(rom_addr!=count || &count) bad<=1;
                    sum<=step; count<=count+1'b1;
                end
                case(rom_addr)
                    0: z80_first[7:0]<=rom_data;
                    1: z80_first[15:8]<=rom_data;
                    2: z80_end[7:0]<=rom_data;
                    3: z80_end[15:8]<=rom_data;
                    63: header_sum<=~step;
                    default: ;
                endcase
                if(rom_addr>=first && rom_addr<limit)
                    z80_sum<=crc(rom_addr==first ? 32'hffffffff : z80_sum,rom_data);
            end
            if(catalog && !sending) begin
                invalid<=rom_wr || (cat_wr && cat_addr!=0);
                length<=cat_wr ? 1 : 0;
            end else if(catalog) begin
                if(rom_wr) invalid<=1;
                if(cat_wr) begin
                    if(cat_addr!={22'd0,length} || length>=24) invalid<=1;
                    length<=length+1'b1;
                end
            end
            if(catalog && cat_wr) desc<={cat_data,desc[191:8]};
            if(sending && !catalog && !rom_wr && !bad && !invalid && known &&
                first>64 && first<limit && limit<count && length==24 &&
                desc[191:128]=={~sum,5'b0,count} &&
                contract[47:40]==(qsound ? 8'd14 : 8'd13)) begin
                ids<={contract[119:112],contract[95:64]};
                profile<=contract[43:40];
                driver<=decoded; armed<=1;
            end
        end
    end
endmodule
