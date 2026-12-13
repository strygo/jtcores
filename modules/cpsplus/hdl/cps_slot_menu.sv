// Hyper EX profile 4801. Mirror only completed writes to the known menu
// records. Read overlay never writes RAM or claims the Training workspace.
module cps_slot_menu(
    input wire clk, reset, ram_cs, ram_ok, rnw, input wire [1:0] dsn,
    input wire [15:1] addr, input wire [15:0] dout, ram,
    input wire [3:1] present, input wire [1:0] active,
    output reg select_key, output reg [1:0] choice, output wire [15:0] result
);
    reg [15:0] training, mode_word, phase, option_state, seq, caller, op, arg, profile, ticket;
    reg [31:0] generation, echo;
    reg open, written;
    wire [15:0] a={addr,1'b0};
    wire write=ram_cs && !rnw && !(&dsn);
    wire [3:0] mask={present,1'b1};
    wire allowed=training!=16'h4854 && (option_state[2:0]==2 || (mode_word==4 && phase==6));
    wire valid=open && allowed && |present;
    wire [15:0] next_seq=seq==16'hfffe ? 16'd2 : seq+16'd2;
    function automatic [15:0] merged(input [15:0] old_value);
        merged={dsn[1] ? old_value[15:8] : dout[15:8],dsn[0] ? old_value[7:0] : dout[7:0]};
    endfunction
    always @(posedge clk) begin
        select_key<=0;
        if(reset) begin
            training<=0; mode_word<=0; phase<=0; option_state<=0;
            open<=0; written<=0; seq<=0; caller<=0; profile<=0; op<=0; arg<=0;
            ticket<=0; generation<=0; echo<=0; choice<=0;
        end else begin
            if(!write) written<=0;
            if(write && ram_ok && !written) begin
                written<=1;
                case(a)
                    16'hfa20: training<=merged(training);
                    16'h8000: mode_word<=merged(mode_word);
                    16'h8004: phase<=merged(phase);
                    16'h1e16: option_state<=merged(option_state);
                    16'hfa24: open<=0;
                    16'hfa46: caller<=merged(caller);
                    16'hfa48: op<=merged(op);
                    16'hfa4a: arg<=merged(arg);
                    16'hfa4c: echo[31:16]<=merged(echo[31:16]);
                    16'hfa4e: echo[15:0]<=merged(echo[15:0]);
                    16'hfa50: ticket<=merged(ticket);
                    16'hfa52: profile<=merged(profile);
                    16'hfa44: if(dsn==0 && caller==16'h472b && profile==16'h4801 &&
                                  ticket==0 && |present && training!=16'h4854) begin
                        // Options publishes HELLO just before entering state 2.
                        if(!open && dout==2 && op==1 && arg==256 && echo==0) begin
                            open<=1; seq<=2;
                            generation<=generation==32'hffffffff ? 1 : generation+1'b1;
                        end else if(valid && dout==next_seq && op==2 && echo==generation &&
                                    arg<4 && mask[arg[1:0]]) begin
                            choice<=arg[1:0]; select_key<=1; seq<=dout;
                        end
                    end
                    default: ;
                endcase
            end
            if(training==16'h4854 || !(|present)) open<=0;
        end
    end
    reg [15:0] response;
    always @* case(a)
        16'hfa24,16'hfa3c: response=seq;
        16'hfa26: response=16'h432b;
        16'hfa28: response=16'h0100;
        16'hfa2a: response=1;
        16'hfa2c: response=generation[31:16];
        16'hfa2e: response=generation[15:0];
        16'hfa32: response={12'd0,mask};
        16'hfa34: response={14'd0,active};
        16'hfa36: response=16'hffff;
        16'hfa40: response=16'h4801;
        default: response=0;
    endcase
    assign result=valid && ram_cs && rnw && a>=16'hfa24 && a<16'hfa44 ? response : ram;
endmodule
