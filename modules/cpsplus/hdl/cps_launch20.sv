/*  This file is part of JTCORES.
    JTCORES program is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    JTCORES program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with JTCORES.  If not, see <http://www.gnu.org/licenses/>.

    Author: Steve Gordon
    Date: 17-12-2026 */

// CPS+ 2.0 launcher descriptor (CPSM version 0x20, 64 bytes on IOCTL 6).
// Rules L1-L11 of cpsplus/CONTRACT_2_0.md, first failure reported, and C1
// of cpsplus/SUPPLEMENT_CONTRACT.md: slot flag 2 marks the supplement. The
// image size and CRC32 (L11) cover the assembled ROM download (index 0).
// A new ROM download or descriptor clears the launcher until checked.
module cps_launch20(
    input wire clk, reset,
    input wire rom_wr, input wire [26:0] rom_addr, input wire [7:0] rom_data,
    input wire catalog, cat_wr, input wire [26:0] cat_addr, input wire [7:0] cat_data,
    output reg armed, output reg [6:0] reject,
    output reg [1:0] family, output reg [2:0] count, output reg auto_launch,
    output reg [95:0] ids, output reg [5:0] companions,
    output reg [15:0] space_id, output reg [23:0] mailbox_base,
    output reg [127:0] set_name,
    output reg [2:0] fill              // the supplement's slot, 0 = none
);
`include "cps_rules.svh"
    function automatic [31:0] crc(input [31:0] prev, input [7:0] b);
        integer i;
        begin
            crc=prev ^ {24'b0,b};
            for(i=0;i<8;i=i+1) crc=(crc>>1) ^ (crc[0] ? 32'hedb88320 : 32'b0);
        end
    endfunction
    reg [511:0] d;
    reg [6:0] n_bytes;
    reg [31:0] desc_crc, image_crc;
    reg [27:0] image_n;
    reg image_bad, desc_bad, sending;
    function automatic [7:0] b(input integer at); b=d[at*8+:8]; endfunction
    function automatic [15:0] w(input integer at); w={d[at*8+8+:8],d[at*8+:8]}; endfunction
    function automatic [31:0] l(input integer at); l={w(at+2),w(at)}; endfunction
    wire [7:0] fam=b(5), n=b(6), flags=b(7);
    wire [15:0] space=w(26);
    wire [31:0] base=l(28);
    // Effective mailbox and the family window (L8).
    wire [31:0] lo=fam==1 ? 32'h800180 : fam==2 ? 32'hf18000 : 32'h618000;
    wire [31:0] hi=fam==1 ? 32'h800180 : fam==2 ? 32'hf19fe0 : 32'h619fe0;
    reg l4, l5, l6, l9, c1;
    reg [2:0] fill_c;
    integer i, j;
    reg ended;
    // A descriptor transfer starts afresh on its first byte.
    wire [6:0] at=sending ? n_bytes : 7'd0;
    wire [31:0] sum=sending ? desc_crc : 32'hffffffff;
    always @* begin
        // L4: count 0-6, last counted slot nonzero, distinct, zero after.
        l4=n<=6 && (n==0 || w(8+2*(n-1))!=0);
        for(i=0;i<6;i=i+1) begin
            if(i>=n && w(8+2*i)!=0) l4=0;
            for(j=0;j<i;j=j+1)
                if(i<n && w(8+2*i)!=0 && w(8+2*i)==w(8+2*j)) l4=0;
        end
        // C1: flag 2 is the last counted slot, beside no companion, and the
        // automatic flag is clear.
        c1=1; fill_c=0;
        for(i=0;i<6;i=i+1) if(i<n && b(20+i)==2) begin
            fill_c=i[2:0]+3'd1;
            if(i+1!=n || flags[0]) c1=0;
        end
        for(i=0;i<6;i=i+1) if(fill_c!=0 && i<n && b(20+i)==1) c1=0;
        // L5: album, companion or supplement; zero for empty slots and after
        // the count.
        l5=1;
        for(i=0;i<6;i=i+1)
            if(i<n ? (b(20+i)>2 || (b(20+i)!=0 && w(8+2*i)==0)) : b(20+i)!=0) l5=0;
        // L6: companions only alone, and then the automatic flag.
        l6=1;
        for(i=0;i<6;i=i+1) if(i<n && b(20+i)!=1) l6=0;     // all companion
        l6=flags[0]==(n!=0 && l6);
        for(i=0;i<6;i=i+1) if(i<n && b(20+i)==1 && n!=1) l6=0;
        // L9: 1-16 of [a-z0-9_], then NUL padding only.
        l9=b(40)!=0;
        ended=0;
        for(i=0;i<16;i=i+1)
            if(b(40+i)==0) ended=1;
            else if(ended || !((b(40+i)>="a" && b(40+i)<="z") ||
                               (b(40+i)>="0" && b(40+i)<="9") || b(40+i)=="_")) l9=0;
    end
    wire [6:0] first=
        `CPS_ON(R_L1) && (n_bytes!=64 || desc_bad || l(0)!=32'h4d535043 || b(4)!=8'h20) ? R_L1 :
        `CPS_ON(R_L2) && ~desc_crc!=l(60) ? R_L2 :
        `CPS_ON(R_L3) && (fam<1 || fam>3) ? R_L3 :
        `CPS_ON(R_L4) && !l4 ? R_L4 :
        `CPS_ON(R_C1) && !c1 ? R_C1 :
        `CPS_ON(R_L5) && !l5 ? R_L5 :
        `CPS_ON(R_L6) && !l6 ? R_L6 :
        `CPS_ON(R_L7) && (|flags[7:2] || flags[1]!=(space!=0)) ? R_L7 :
        `CPS_ON(R_L8) && base!=0 && (base<lo || base>hi || base[0]) ? R_L8 :
        `CPS_ON(R_L9) && !l9 ? R_L9 :
        `CPS_ON(R_L10) && l(56)!=0 ? R_L10 :
        `CPS_ON(R_L11) && (image_bad || {4'd0,image_n}!=l(32) || ~image_crc!=l(36)) ? R_L11 : R_NONE;
    // The descriptor's fields, registered: they settle a clock after its
    // last byte, before armed rises, and stay fixed while it is armed.
    integer k;
    always @(posedge clk) begin
        family<=fam[1:0];
        count<=n[2:0];
        auto_launch<=flags[0];
        ids<=d[64+:96];
        for(k=0;k<6;k=k+1) companions[k]<=d[(20+k)*8];
        fill<=fill_c;
        space_id<=space;
        mailbox_base<=base!=0 ? base[23:0] : lo[23:0];
        set_name<=d[320+:128];
    end
    always @(posedge clk) begin
        sending<=catalog;
        if(reset) begin
            // No image yet matches an empty one (size 0, CRC 0).
            armed<=0; reject<=R_L1; n_bytes<=0; desc_bad<=1; image_bad<=0;
            image_n<=0; image_crc<='1; sending<=0;
        end else begin
            if(rom_wr) begin
                armed<=0;
                if(rom_addr==0) begin
                    image_n<=1; image_bad<=0; image_crc<=crc(32'hffffffff,rom_data);
                end else begin
                    if(rom_addr!={1'b0,image_n} || &image_n) image_bad<=1;
                    image_n<=image_n+1'b1; image_crc<=crc(image_crc,rom_data);
                end
            end
            if(catalog && !sending) begin
                armed<=0; n_bytes<=0; desc_bad<=0; desc_crc<='1;
            end
            if(catalog && cat_wr) begin
                if(cat_addr!={20'd0,at} || at>=64) desc_bad<=1;
                else begin
                    d[at*8+:8]<=cat_data;
                    desc_crc<=at<60 ? crc(sum,cat_data) : sum;
                end
                n_bytes<=at==127 ? at : at+1'b1;
            end
            if(sending && !catalog && !rom_wr) begin
                reject<=first;
                armed<=first==R_NONE;
            end
        end
    end
endmodule
