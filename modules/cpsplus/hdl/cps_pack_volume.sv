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

// CPS+ Pack Volume (contract V1), shared by the CPS-1, CPS-1.5 and CPS-2
// game tops. Steps 100, 125, 150 and 75 percent are the Q8 multipliers
// 256, 320, 384 and 192: (x*m)>>>8, rounded down and saturated to signed
// 16 bits. Shift-add only, and registered: a 4-way mux straight into the
// mixer cost ~0.44 ns of setup slack on jtcps15, and one clock (~10 ns) is
// inaudible at 48 kHz. Saturating instead of wrapping keeps a loud passage
// from turning into a click.
module cps_pack_volume(
    input  wire               clk,
    input  wire        [ 1:0] step,     // status[15:14]: 0=100% 1=125% 2=150% 3=75%
    input  wire signed [15:0] l_in, r_in,
    output reg  signed [15:0] l_out, r_out
);
`include "cps_rules.svh"

function automatic signed [15:0] scale(input [1:0] s, input signed [15:0] x);
    reg signed [17:0] w, v;
    begin
        w = {{2{x[15]}}, x};
        case( s )
            2'd0:    v = w;
            2'd1:    v = w + (w>>>2);           // floor(x*320/256)
            2'd2:    v = w + (w>>>1);           // floor(x*384/256)
            default: v = (w + (w<<<1)) >>> 2;   // floor(x*192/256)
        endcase
        // 16'sh8000 rather than -16'sd32768, which overflows a signed literal
        scale = v >  18'sd32767 ? 16'sh7fff :
                v < -18'sd32768 ? 16'sh8000 : v[15:0];
    end
endfunction

wire [1:0] s = `CPS_ON(R_V1) ? step : 2'd0;

always @(posedge clk) begin
    l_out <= scale(s, l_in);
    r_out <= scale(s, r_in);
end

endmodule
