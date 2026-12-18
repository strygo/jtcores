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

// CPS+ Audio 1.x bus decode, shared by the CPS-1, CPS-1.5 and CPS-2 68000s:
// the FF0000 work RAM word the detector watches and the 680000-68001F port.
// Data cycles only (FC 1 or 5). Neither address is decoded by a stock
// board: 680000 reads FFFF and FF0000 is plain work RAM.
module cps_audio_decode(
    input wire bus_cycle, input wire [2:0] fc, input wire [1:0] strobes_n,
    input wire [23:1] address,
    output wire probe_cs, port_cs, word_cycle, output wire [4:1] port_addr
);
    wire data_cycle=bus_cycle && (fc==1 || fc==5) && !(&strobes_n);
    assign probe_cs=data_cycle && address==23'h7f8000;
    assign port_cs=data_cycle && address[23:5]==19'h34000;
    assign port_addr=address[4:1];
    assign word_cycle=strobes_n==0;
endmodule
