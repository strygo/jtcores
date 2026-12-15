// Main pulses T[64:69]. Never accept a held button from an earlier load.
// Use the nine available mask bits for one of two mutually exclusive pages.
module cps_early_menu(
    input wire clk, enabled, input wire [7:0] first_id,
    input wire [4:0] present, input wire [5:0] buttons,
    output reg [2:0] choice, output wire [8:0] mask
);
    reg [5:0] previous;
    wire [5:0] legal={present,1'b1};
    wire [5:0] pressed=buttons & ~previous & legal;
    wire five=first_id==19;
    reg [2:0] labels;
    always @* case(first_id)
        16: labels=1;
        24: labels=2;
        26: labels=3;
        28: labels=4;
        30: labels=5;
        32: labels=6;
        default: labels=0;
    endcase
    assign mask=!enabled || !(|present) ? 9'b0 :
        five ? {1'b1,choice,present} : {2'b01,labels,choice[1:0],present[1:0]};
    always @(posedge clk) begin
        previous<=buttons;
        if(!enabled || !legal[choice]) choice<=0;
        else case(pressed)
            1: choice<=0;
            2: choice<=1;
            4: choice<=2;
            8: choice<=3;
            16: choice<=4;
            32: choice<=5;
            default: ;
        endcase
    end
endmodule
