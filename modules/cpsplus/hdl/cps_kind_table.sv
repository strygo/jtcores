// Effective row kinds of every admitted slot, 4,608 rows per slot:
//   play row {1, suppress, one_shot}    other row {0, suppress, stop}
// Target rules (X3) are already applied. Admission writes one slot at a
// time; each read port returns one command's kind in every slot (slot s at
// [s-1]) a clock later. Port A serves the controller, port B the gate.
module cps_kind_table #(parameter integer SLOTS=6)(
    input wire clk,
    input wire we, input wire [2:0] wslot, input wire [12:0] wrow, input wire [2:0] wdata,
    input wire [12:0] a_row, output wire [SLOTS*3-1:0] a_kinds,
    input wire [12:0] b_row, output wire [SLOTS*3-1:0] b_kinds
);
    genvar s;
    generate for(s=1;s<=SLOTS;s=s+1) begin: slot
        reg [2:0] kinds[0:4607];
        reg [2:0] a, b;
        always @(posedge clk) begin
            if(we && wslot==s) kinds[wrow]<=wdata;
            a<=kinds[a_row];
        end
        always @(posedge clk) b<=kinds[b_row];
        assign a_kinds[(s-1)*3+:3]=a;
        assign b_kinds[(s-1)*3+:3]=b;
    end endgenerate
endmodule
