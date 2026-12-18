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

// CPS+ 2.0 status row on the Soundtrack page: the first reason the launcher
// or a slot is out, as the contract names it (CONTRACT_2_0.md). The config
// string reserves WIDTH characters ({{ status 24 }}); hps_io asks for
// character idx while the menu reads the string.
//   who 7, rule n   "Launcher: L4"
//   who 7, rule 0   "Launcher: other board"   (a family this core does not serve)
//   who s, rule n   "Pack 3: B1"
//   who s, rule 63  "Pack 3: read error"      (a read failed or never answered)
//   who 0           blank
module cps_osd_status #(parameter integer WIDTH=24)(
    input wire clk,
    input wire [2:0] who, input wire [5:0] rule,
    input wire [6:0] idx, output wire [7:0] chr
);
`include "cps_rules.svh"
    // Rule names: a letter and up to two digits.
    function automatic [23:0] name(input [5:0] r);
        reg [7:0] c, tens, ones; reg [5:0] n;
        begin
            if(r>=R_L1 && r<=R_L11)      begin c="L"; n=r-R_L1+1; end
            else if(r==R_P1)             begin c="P"; n=1; end
            else if(r>=R_P4 && r<=R_P9)  begin c="P"; n=r-R_P4+4; end
            else if(r==R_S1 || r==R_S2)  begin c="S"; n=r-R_S1+1; end
            else if(r==R_S4)             begin c="S"; n=4; end
            else if(r>=R_M1 && r<=R_M7)  begin c="M"; n=r-R_M1+1; end
            else if(r==R_B1 || r==R_B2)  begin c="B"; n=r-R_B1+1; end
            else if(r==R_B4 || r==R_B5)  begin c="B"; n=r-R_B4+4; end
            else if(r==R_R1)             begin c="R"; n=1; end
            else if(r>=R_X1 && r<=R_X17) begin c="X"; n=r-R_X1+1; end
            else if(r==R_F1)             begin c="F"; n=1; end
            else if(r==R_V1)             begin c="V"; n=1; end
            else if(r>=R_D1 && r<=R_D10) begin c="D"; n=r-R_D1+1; end
            else                         begin c="?"; n=0; end
            tens = 8'd48 + {2'd0, n/6'd10};
            ones = 8'd48 + {2'd0, n%6'd10};
            name = n>=6'd10 ? {c, tens, ones} : {c, ones, " "};
        end
    endfunction

    reg [7:0] text[0:WIDTH-1];
    integer i;
    always @(posedge clk) begin
        for(i=0;i<WIDTH;i=i+1) text[i]<=" ";
        if(who==7) begin
            {text[0],text[1],text[2],text[3],text[4],text[5],text[6],text[7],text[8]}<="Launcher:";
            if(rule==0)
                {text[10],text[11],text[12],text[13],text[14],text[15],text[16],text[17],text[18],
                 text[19],text[20]}<="other board";
            else {text[10],text[11],text[12]}<=name(rule);
        end else if(who!=0) begin
            {text[0],text[1],text[2],text[3],text[4],text[5],text[6]}<={"Pack ",8'd48+{5'd0,who},":"};
            if(rule==63)
                {text[8],text[9],text[10],text[11],text[12],text[13],text[14],text[15],text[16],
                 text[17]}<="read error";
            else {text[8],text[9],text[10]}<=name(rule);
        end
    end
    assign chr=idx<WIDTH ? text[idx] : " ";
endmodule
