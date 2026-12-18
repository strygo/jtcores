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

// CPS+ 2.0 rendered level (contract F2). The controller's frame level
// (0-32, 32 = unity) sets a Q15 target of level*1024. Every output sample
// moves the applied level towards it by at most 32/32768, so a full swing
// takes 1,024 samples. A start sets the level at once; the player cuts the
// output on a stop, and pause and hold freeze the level because no sample
// is produced. `next` is the level of the next output sample; it updates
// a clock after the target, thousands of clocks before the sample.
module cps_level_glide(
    input  wire        clk,
    input  wire        start,       // a recording starts: no glide in
    input  wire        step,        // one output sample was produced
    input  wire [ 5:0] level,       // frame level, Q5
    output wire [15:0] next         // Q15, 0..32768
);
`include "cps_rules.svh"
    localparam signed [16:0] GLIDE = 17'sd32;
    reg  [15:0] applied = 16'h8000;
    wire [15:0] target = {level, 10'd0};
    wire signed [16:0] diff = $signed({1'b0, target}) - $signed({1'b0, applied});
    assign next = !`CPS_ON(R_F2) ? target :
                  diff >  GLIDE  ? applied + 16'd32 :
                  diff < -GLIDE  ? applied - 16'd32 : target;
    always @(posedge clk) begin
        if(start)     applied <= target;
        else if(step) applied <= next;
    end
endmodule
