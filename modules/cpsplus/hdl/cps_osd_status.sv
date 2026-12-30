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
// string reserves WIDTH characters ({{ text 24 }}, field 7 of
// cps_osd_page); hps_io asks for character idx while the menu reads it.
//   who 7, rule n   "Launcher: L4"
//   who 7, rule 0   "Launcher: B6"            (a family this core does not serve)
//   who s, rule n   "Pack 3: B1"
//   who s, rule 63  "Pack 3: read error"      (a read failed or never answered)
//   who 0           blank
module cps_osd_status #(parameter integer WIDTH=24)(
    input wire clk,
    input wire [2:0] who, input wire [6:0] rule,
    input wire [6:0] idx, output wire [7:0] chr
);
`include "cps_rules.svh"
    // The page is read character by character, so the text may follow the
    // report by a few clocks: the inputs, then the rule's letter and number,
    // then its characters are registered.
    reg [2:0] who_q=0, who_n=0;
    reg [6:0] rule_q=0;
    // Rule names: a letter and a number up to 19.
    reg [7:0] c, letter=" "; reg [4:0] n, number=0;
    reg none=0, unread=0;
    always @* begin
        if(rule_q>=R_L1 && rule_q<=R_L11)        begin c="L"; n=rule_q-R_L1+1; end
        else if(rule_q==R_P1)                    begin c="P"; n=1; end
        else if(rule_q>=R_P4 && rule_q<=R_P9)    begin c="P"; n=rule_q-R_P4+4; end
        else if(rule_q==R_S1 || rule_q==R_S2)    begin c="S"; n=rule_q-R_S1+1; end
        else if(rule_q==R_S4)                    begin c="S"; n=4; end
        else if(rule_q>=R_M1 && rule_q<=R_M7)    begin c="M"; n=rule_q-R_M1+1; end
        else if(rule_q==R_B1 || rule_q==R_B2)    begin c="B"; n=rule_q-R_B1+1; end
        else if(rule_q==R_B4 || rule_q==R_B5)    begin c="B"; n=rule_q-R_B4+4; end
        else if(rule_q==R_R1)                    begin c="R"; n=1; end
        else if(rule_q>=R_X1 && rule_q<=R_X17)   begin c="X"; n=rule_q-R_X1+1; end
        else if(rule_q==R_F1)                    begin c="F"; n=1; end
        else if(rule_q==R_V1)                    begin c="V"; n=1; end
        else if(rule_q>=R_D1 && rule_q<=R_D10)   begin c="D"; n=rule_q-R_D1+1; end
        else if(rule_q>=R_C1 && rule_q<=R_C9)    begin c="C"; n=rule_q-R_C1+1; end
        else                                     begin c="?"; n=0; end
    end
    always @(posedge clk) begin
        who_q<=who; rule_q<=rule;
        who_n<=who_q; letter<=c; number<=n; none<=rule_q==0; unread<=rule_q==63;
    end
    wire two=number>=10;
    wire [3:0] ones=number[3:0]-(two ? 4'd10 : 4'd0);
    wire [23:0] name=two ? {letter, "1", 4'h3, ones} : {letter, 4'h3, ones, " "};

    reg [7:0] text[0:WIDTH-1];
    integer i;
    always @(posedge clk) begin
        for(i=0;i<WIDTH;i=i+1) text[i]<=" ";
        if(who_n==7) begin
            {text[0],text[1],text[2],text[3],text[4],text[5],text[6],text[7],text[8]}<="Launcher:";
            // B6 has no 6-bit code: the RTL reports it as rule 0.
            {text[10],text[11],text[12]}<=none ? "B6 " : name;
        end else if(who_n!=0) begin
            {text[0],text[1],text[2],text[3],text[4],text[5],text[6]}<={"Pack ",8'd48+{5'd0,who_n},":"};
            if(unread)
                {text[8],text[9],text[10],text[11],text[12],text[13],text[14],text[15],text[16],
                 text[17]}<="read error";
            else {text[8],text[9],text[10]}<=name;
        end
    end
    assign chr=idx<WIDTH ? text[idx] : " ";
endmodule
