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

// CPS+ Audio 1.x on the 68000 bus (CONTRACT_2_0.md, contract_play.Device).
// The detector watches word accesses to FF0000 once per reset (D1): write
// 4350, write 2B3F, then two reads answer 4155 and 4421 and open the port.
// The port at 680000-68001F returns the published snapshot (D3-D7). Before
// discovery port words read FFFF and writes are ignored; byte accesses
// always read FF on both byte lanes and are ignored (D2).
module cps_audio1x(
    input wire clk, reset, ready,
    input wire [15:0] space_id,
    // FF0000 work RAM word: the detector's answer replaces the RAM's.
    input wire probe_cs, probe_we, probe_word, input wire [15:0] probe_din,
    output reg probe_hit, output reg [15:0] probe_dout,
    // 680000 port.
    input wire port_cs, port_we, port_word, input wire [4:0] port_addr, input wire [15:0] port_din,
    output reg [15:0] port_dout,
    output reg online,
    // To the controller.
    output reg sel_game, output reg [15:0] sel_key, output reg query_wr, output reg [15:0] query_cue,
    // The published snapshot.
    input wire [15:0] seq, input wire [3:0] pub_caps, input wire [6:0] pub_avail,
    input wire [2:0] pub_active, input wire [15:0] pub_pending, input wire [4:0] pub_status,
    input wire [15:0] q_cue, input wire [1:0] q_result
);
`include "cps_rules.svh"
    reg armed, ready_l;
    reg [1:0] phase;
    // Combinational answer of the current probe access.
    always @* begin
        probe_hit=0; probe_dout=0;
        if(probe_cs && !probe_we && armed && probe_word) begin
            if(phase==2) begin probe_hit=1; probe_dout=16'h4155; end
            if(phase==3) begin probe_hit=1; probe_dout=16'h4421; end
        end
        port_dout=16'h0000;
        if(!port_word) port_dout=16'hffff;
        else if(!online && `CPS_ON(R_D2)) port_dout=16'hffff;
        else case(port_addr)
            5'h00: port_dout=16'h4350;
            5'h02: port_dout=`CPS_ON(R_D3) ? 16'h0101 : 16'h0100;
            5'h04: port_dout={12'd0,pub_caps};
            5'h06: port_dout=`CPS_ON(R_D3) ? space_id : 16'h5401;
            5'h08: port_dout=seq;
            5'h0a: port_dout=16'd0;
            5'h0c: port_dout={9'd0,pub_avail};
            5'h0e: port_dout={13'd0,pub_active};
            5'h10: port_dout=pub_pending;
            5'h12: port_dout={11'd0,pub_status};
            5'h18: port_dout=q_cue;
            5'h1a: port_dout={14'd0,q_result};
            default: port_dout=16'd0;
        endcase
    end
    always @(posedge clk) begin
        sel_game<=0; query_wr<=0; ready_l<=ready;
        if(reset) begin
            armed<=0; phase<=0; online<=0;
        end else begin
            if(ready && !ready_l) begin armed<=space_id!=0; phase<=0; end
            if(probe_cs && armed) begin
                if(!probe_word) phase<=0;
                else if(probe_we ? (phase==0 && probe_din==16'h4350) || (phase==1 && probe_din==16'h2b3f)
                                 : phase>=2) begin
                    phase<=phase+1'b1;
                    if(!probe_we && phase==3) begin
                        online<=1;
                        if(`CPS_ON(R_D1)) armed<=0; else phase<=0;
                    end
                end else phase<=probe_we && probe_din==16'h4350 ? 2'd1 : 2'd0;
            end
            if(port_cs && port_we && port_word && (online || !`CPS_ON(R_D2))) begin
                if(port_addr==5'h14) begin sel_game<=1; sel_key<=port_din; end
                if(port_addr==5'h16) begin query_wr<=1; query_cue<=port_din; end
            end
        end
    end
endmodule
