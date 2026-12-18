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
    Date: 18-12-2026 */

// CPS+ 2.0 Soundtrack page. Its text: hps_io numbers the runs of core
// text in the config string (field) and gives the position in the run
// (idx); see {{ text N }} in cfgstr.
//   fields 0-6  the rows of keys 0-6: "Original", then each slot's pack
//               title, followed by " *" on the active key
//   field 7     the status row (cps_osd_status)
// A pack's title is the 64 bytes at 0x18 of its header, which is the
// start of its image: the core reads LBA 0 of every mounted slot while it
// admits it. A title ends at its first NUL. Printable ASCII is shown; ';'
// and ',' (config string separators) and other bytes become spaces. A
// title longer than NAME characters is cut after its last word that ends
// within them, or at NAME if none does. An empty title reads
// "Soundtrack N". With the leading space Main adds and the " *" marker,
// a row is 1+NAME+2 = 29 characters, the OSD's width.
// hps_io reads a string byte only every few clocks, so the character may
// take three clocks to settle after field or idx changes.
module cps_osd_page #(parameter integer NAME=26)(
    input wire clk,
    // Image slots 1-6 as hps_io serves them.
    input wire [6:1] mounted, input wire [6:1] ack, input wire [31:0] lba,
    input wire wr, input wire [13:0] addr, input wire [7:0] data,
    input wire [2:0] effective,          // active key: 0 Original, 1-6 slots
    input wire [2:0] who, input wire [5:0] rule,
    input wire [3:0] field, input wire [6:0] idx,
    output reg [7:0] chr,
    // The page's rows are triggers T[64+key] (osd). A choice is written back
    // as saved (status[73:71], with the saved flag status[74]) once the
    // trigger has cleared; Main keeps it with the game's settings and the
    // core selects it again at boot (D12).
    input wire [6:0] osd, input wire [3:0] saved,
    output reg [2:0] chosen=0, output reg save=0
);
    localparam [13:0] TITLE=14'h18, TITLE_END=14'h57;

    // ------------------------------------------------ title capture
    reg  [7:0] names[0:8*32-1];      // {slot, position}
    reg  [4:0] len[1:6];
    reg  [6:1] ack_l=0;
    reg  [2:0] cur=0;               // slot whose LBA 0 is being read
    reg        hdr=0, ended=0, after_word=0;
    reg  [6:0] n=0;                 // title length so far (to the first NUL)
    reg  [4:0] cut=0;               // end of the last word within NAME characters
    integer s;
    wire [5:0] pos=addr-TITLE;
    wire in_title=hdr && wr && addr>=TITLE && addr<=TITLE_END;
    wire [7:0] shown_chr=data>=8'h20 && data<8'h7f && data!=";" && data!="," ? data : " ";
    wire live=!ended && data!=0;    // this byte is part of the title
    // Total length once the last title byte arrives, and the length shown.
    wire [6:0] total=live ? 7'd64 : n;
    wire [4:0] fit=total<=NAME ? total[4:0] : cut!=0 ? cut : NAME[4:0];
    always @(posedge clk) begin
        ack_l<=ack;
        for(s=1;s<=6;s=s+1) begin
            if(mounted[s]) len[s]<=0;
            if(ack[s] && !ack_l[s]) begin
                cur<=s[2:0]; hdr<=lba==0; ended<=0; n<=0; cut<=0; after_word<=0;
            end
        end
        if(ack==0) hdr<=0;
        if(in_title) begin
            if(!live) ended<=1;
            else begin
                n<=pos+1'd1;
                if(pos<NAME) names[{cur,pos[4:0]}]<=shown_chr;
                // A space right after a word ends that word.
                if(shown_chr==" " && after_word && pos<=NAME) cut<=pos[4:0];
                after_word<=shown_chr!=" ";
            end
            if(addr==TITLE_END) len[cur]<=fit;
        end
    end

    // ------------------------------------------------ saved choice
    reg  [6:0] osd_l=0;
    reg        want=0;
    wire [6:0] press=osd & ~osd_l;
    integer b;
    always @(posedge clk) begin
        osd_l<=osd;
        save<=0;
        if(|press) begin
            for(b=6;b>=0;b=b-1) if(press[b]) chosen<=b[2:0];   // the lowest wins
            want<=1;
        end else if(want && osd==0) begin
            want<=0;
            save<=!saved[3] || chosen!=saved[2:0];
        end
    end

    // ------------------------------------------------ row text
    wire [7:0] status_chr;
    cps_osd_status u_status(.clk(clk), .who(who), .rule(rule), .idx(idx), .chr(status_chr));

    localparam [ 8*8-1:0] ORIGINAL="Original";
    localparam [10*8-1:0] SOUNDTRACK="Soundtrack";
    reg  [7:0] ram_q;
    reg  [3:0] field_q; reg [6:0] idx_q;
    always @(posedge clk) begin
        ram_q<=names[{field[2:0],idx[4:0]}];
        field_q<=field; idx_q<=idx;
    end
    // Row text before the marker, and its length.
    reg [7:0] base; reg [4:0] l;
    always @* begin
        base=" "; l=0;
        if(field_q==0) begin
            l=8; if(idx_q<8) base=ORIGINAL[(7-idx_q)*8+:8];
        end else if(field_q<=6) begin
            if(len[field_q[2:0]]!=0) begin
                l=len[field_q[2:0]]; if(idx_q<l) base=ram_q;
            end else begin
                l=12;
                if(idx_q<10)       base=SOUNDTRACK[(9-idx_q)*8+:8];
                else if(idx_q==11) base=8'd48+{5'd0,field_q[2:0]};
            end
        end
    end
    always @(posedge clk)
        chr<= field_q==7 ? status_chr :
              field_q<=6 && field_q[2:0]==effective && idx_q=={2'd0,l}+7'd1 ? "*" : base;
endmodule
