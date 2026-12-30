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

// CPS+ 2.0 contract rule codes (cpsplus/CONTRACT_2_0.md, contract.RULES).
// A host reports the first failing rule. Simulation can switch one rule
// off at run time (+rules_off=<hex mask>) to prove a vector depends on it.
// Synthesis keeps every rule on.
localparam [5:0] R_NONE=0,
    R_L1=1, R_L2=2, R_L3=3, R_L4=4, R_L5=5, R_L6=6, R_L7=7, R_L8=8, R_L9=9, R_L10=10, R_L11=11,
    R_P1=12, R_P4=13, R_P5=14, R_P6=15, R_P7=16, R_P8=17, R_P9=18,
    R_S1=19, R_S2=20, R_S4=21,
    R_M1=22, R_M2=23, R_M3=24, R_M4=25, R_M5=26, R_M6=27, R_M7=28,
    R_B1=29, R_B2=30, R_B4=31, R_B5=32, R_R1=33,
    R_X1=34, R_X2=35, R_X3=36, R_X4=37, R_X5=38, R_X6=39, R_X7=40, R_X8=41, R_X9=42,
    R_X10=43, R_X11=44, R_X12=45, R_X13=46, R_X14=47, R_X15=48, R_X16=49, R_X17=50,
    R_F1=51, R_V1=52, R_D1=53, R_D2=54, R_D3=55, R_D4=56, R_D5=57, R_D6=58, R_D7=59, R_D8=60,
    R_D9=61, R_D10=62;
// Rules the RTL never reports as a rejection; codes past the 6-bit range
// only switch the rule off in simulation.
localparam [6:0] R_B6=64, R_X18=65, R_F2=66, R_D11=67, R_D12=68, R_X19=69;
// The supplement (cpsplus/SUPPLEMENT_CONTRACT.md). C1 and C2 are reported.
localparam [6:0] R_C1=70, R_C2=71, R_C3=72, R_C4=73, R_C5=74, R_C6=75, R_C7=76, R_C8=77, R_C9=78;
`ifdef SIMULATION
reg [127:0] rules_off;
initial if(!$value$plusargs("rules_off=%h", rules_off)) rules_off=0;
`define CPS_ON(c) (!rules_off[c])
`else
`define CPS_ON(c) 1'b1
`endif
