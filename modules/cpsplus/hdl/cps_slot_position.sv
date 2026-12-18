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
    Date: 13-12-2026 */

// All supported crossfades are aligned stereo ADX (36 bytes per 32 samples).
// Divide by 36 over 24 clocks, well inside the first 16 KiB fill.
module cps_slot_position(input wire clk, input wire [23:0] offset, output wire [31:0] samples);
    reg [23:0] source, value;
    reg [5:0] remainder;
    reg [4:0] left;
    wire [6:0] step={remainder,value[23]};
    always @(posedge clk) begin
        if(source!=offset) begin
            source<=offset; value<=offset; remainder<=0; left<=24;
        end else if(|left) begin
            value<={value[22:0],step>=36};
            remainder<=step>=36 ? step[5:0]-6'd36 : step[5:0];
            left<=left-1'b1;
        end
    end
    assign samples={3'd0,value,5'd0};
endmodule
