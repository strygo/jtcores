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

// Each lane owns three 16 KiB pages. Fill only inactive ways. Publish the
// tag after CRC, and discard a canceled fill even when its ACK arrives late.
// A failed fill stops its lane until the lane is prepared again: the disk
// has reported the slot (X17), so asking again would only fail again.
module cps_slot_cache #(parameter integer BANK_BITS=2)(
    input wire clk, reset, flush, prepare, commit,
    input wire [BANK_BITS-1:0] target, input wire [15:0] xfade_bytes, input wire [127:0] row,
    output wire primed,
    input wire mem_rd, input wire [28:0] mem_addr,
    output reg mem_ack, output reg [63:0] mem_data,
    output reg request, output reg [BANK_BITS-1:0] bank, output reg [13:0] page,
    input wire accept, done, failed, store,
    input wire [10:0] word_addr, input wire [63:0] word_data
);
    reg [63:0] memory[0:12287];
    reg [BANK_BITS-1:0] source[0:1];
    reg [13:0] tag[0:5], next_page[0:1], last[0:1], wrap[0:1];
    reg [5:0] valid;
    reg [1:0] running, loops, finished, broken;
    reg live, busy, stale, turn;
    reg [2:0] destination;
    reg [1:0] first[0:1], tail[0:1], wraps[0:1];
    reg [13:0] outro[0:1];
    function automatic [1:0] successor(input [1:0] k);
        successor=k==2 ? 0 : k+1'b1;
    endfunction
    function automatic [2:0] way(input lane,input [1:0] k);
        way=(lane ? 3'd3 : 3'd0)+{1'b0,k};
    endfunction
    wire incoming=~live;
    wire [1:0] free_lane={running[1] && !finished[1] && !broken[1] && !valid[way(1,tail[1])],
                          running[0] && !finished[0] && !broken[0] && !valid[way(0,tail[0])]};
    wire pick=free_lane[turn] ? turn : ~turn;
    wire [2:0] head=way(live,first[live]);
    wire [2:0] next_way=way(live,successor(first[live]));
    wire [13:0] wanted=mem_addr[24:11];
    wire hit=valid[head] && tag[head]==wanted;
    wire advance=valid[next_way] && tag[next_way]==wanted;
    wire [2:0] slot=hit ? head : next_way;
    // ADX crossfades consume the declared tail and resume past
    // the cached head. The last pass of a finite loop includes the outro.
    wire [31:0] extra=row[124] ? {16'b0,xfade_bytes} : 0;
    wire [31:0] end_file=row[31:0]+{8'd0,row[55:32]}-1;
    wire [31:0] endpoint=|row[119:96] ? row[31:0]+{8'd0,row[119:96]}+extra-1 : end_file;
    wire [31:0] restart=row[31:0]+{8'd0,row[87:64]}+extra;
    assign primed=running[incoming] && (finished[incoming] ||
        (incoming ? &valid[5:3] : &valid[2:0]));

    always @* begin
        request=!busy && |free_lane && !prepare && !commit && !flush && !reset;
        bank=source[pick];
        page=next_page[pick];
    end
    always @(posedge clk) begin
        if(store && busy && !stale) memory[{destination,word_addr}]<=word_data;
        mem_data<=memory[{slot,mem_addr[10:0]}];
        mem_ack<=0;
        if(reset) begin
            valid<=0; running<=0; live<=0; busy<=0; stale<=0; turn<=0;
            first[0]<=0; first[1]<=0; tail[0]<=0; tail[1]<=0;
            finished<=0; broken<=0;
        end else begin
            if(accept) begin
                busy<=1; stale<=0; turn<=~pick;
                destination<=way(pick,tail[pick]);
            end
            if(done || failed) busy<=0;
            if(failed && busy && !stale) broken[~turn]<=1;
            if(done && busy && !stale) begin
                tag[destination]<=next_page[~turn];
                valid[destination]<=1;
                tail[~turn]<=successor(tail[~turn]);
                if(next_page[~turn]==last[~turn]) begin
                    next_page[~turn]<=wrap[~turn];
                    finished[~turn]<=!loops[~turn];
                    if(wraps[~turn]!=0) begin
                        wraps[~turn]<=wraps[~turn]-1'b1;
                        if(wraps[~turn]==1) begin
                            last[~turn]<=outro[~turn];
                            loops[~turn]<=0;
                        end
                    end
                end else next_page[~turn]<=next_page[~turn]+1'b1;
            end
            if(mem_rd && !mem_ack) begin
                // A stopped player still drains its one outstanding fetch.
                if(!running[live] || flush || commit) mem_ack<=1;
                else if(hit || advance) begin
                    mem_ack<=1;
                    if(!hit) begin
                        valid[head]<=0;
                        first[live]<=successor(first[live]);
                    end
                end
            end
            if(prepare) begin
                if(busy && (~turn)==incoming) stale<=1;
                if(incoming) valid[5:3]<=0;
                else valid[2:0]<=0;
                running[incoming]<=target!=0;
                source[incoming]<=target;
                first[incoming]<=0; tail[incoming]<=0;
                next_page[incoming]<=row[27:14];
                last[incoming]<=endpoint[27:14]; wrap[incoming]<=restart[27:14];
                wraps[incoming]<=row[127:126]; outro[incoming]<=end_file[27:14];
                loops[incoming]<=|row[119:96]; finished[incoming]<=0; broken[incoming]<=0;
            end
            if(commit) begin
                live<=incoming;
                running[live]<=0;
                if(busy) stale<=1;
            end
            if(flush) begin
                running<=0; valid<=0; stale<=1; broken<=0;
            end
        end
    end
endmodule
