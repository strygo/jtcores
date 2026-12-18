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

// Effective row kinds of every admitted slot, 4,608 rows per slot:
//   play row {1, suppress, one_shot}    other row {0, suppress, stop}
// Target rules (X3) are already applied. Each read port returns one
// command's kind in every slot (slot s at [s-1]) a clock later. Port A
// serves the controller, port B the gate.
//
// Storage: two identical simple dual-port block RAMs (one write, one read
// each), 4,608 words of SLOTS x 3 bits, every slot packed in one word.
// Admission writes one slot's field at a time as a read-modify-write:
// the old word is read through copy A's read port, the field merged, and
// the word written to both copies. Admission writes only while the slots
// boot (before they go live) and at most once per 16-byte index row, so
// borrowing port A for a clock never meets a controller read; a write
// arriving while one is in flight is a design error and stops simulation.
module cps_kind_table #(parameter integer SLOTS=6)(
    input wire clk,
    input wire we, input wire [2:0] wslot, input wire [12:0] wrow, input wire [2:0] wdata,
    input wire [12:0] a_row, output wire [SLOTS*3-1:0] a_kinds,
    input wire [12:0] b_row, output wire [SLOTS*3-1:0] b_kinds
);
    localparam integer W=SLOTS*3;
    (* ramstyle = "M10K, no_rw_check" *) reg [W-1:0] mem_a[0:4607];
    (* ramstyle = "M10K, no_rw_check" *) reg [W-1:0] mem_b[0:4607];
    reg [W-1:0] qa, qb, merged, merged_q;
    // Read-modify-write: 0 idle, 1 reading the old word, 2 merging.
    reg [1:0] rmw=0;
    reg mem_we=0;
    reg [2:0] m_slot, m_data;
    reg [12:0] m_row;
    wire [12:0] ra=rmw==1 ? m_row : a_row;
    integer s;
`ifdef SIMULATION
    // Mutation check: a write that clears the other slots' fields must fail.
    reg clobber;
    initial clobber=$test$plusargs("kt_clobber");
`endif
    always @* begin
        merged=qa;
`ifdef SIMULATION
        if(clobber) merged={W{1'b0}};
`endif
        for(s=1;s<=SLOTS;s=s+1)
            if(m_slot==s) merged[(s-1)*3+:3]=m_data;
    end
    always @(posedge clk) begin
        mem_we<=0;
        case(rmw)
            2'd0: if(we) begin m_slot<=wslot; m_row<=wrow; m_data<=wdata; rmw<=2'd1; end
            2'd1: rmw<=2'd2;                 // qa holds the old word next clock
            default: begin merged_q<=merged; mem_we<=1; rmw<=2'd0; end
        endcase
`ifdef SIMULATION
        if(we && rmw!=0) begin
            $display("cps_kind_table: write while a write is in flight");
            $stop;
        end
`endif
    end
    // Inference templates: one write port and one registered read port each.
    always @(posedge clk) begin
        if(mem_we) mem_a[m_row]<=merged_q;
        qa<=mem_a[ra];
    end
    always @(posedge clk) begin
        if(mem_we) mem_b[m_row]<=merged_q;
        qb<=mem_b[b_row];
    end
    assign a_kinds=qa;
    assign b_kinds=qb;
endmodule
