// Mirror completed CPU writes only. The host response occupies the first
// 32 bytes of a session. All guest fields and native RAM stay untouched.
// The session reads no other game RAM or VRAM; the guest selects with
// SELECT (op 2) alone.
module cps_slot_menu(
    input wire clk, reset, ram_cs, vram_cs, ram_ok, rnw, input wire [1:0] dsn,
    input wire [17:1] addr, input wire [15:0] dout, ram, input wire [3:0] profile,
    input wire [3:1] present, input wire [1:0] active,
    output reg select_key, output reg [1:0] choice, output wire [15:0] result
);
    reg [15:0] seq, caller, op, arg, binding, ticket;
    reg [31:0] generation, echo;
    reg open, written;
    wire hyper=profile==1;
    wire ff=profile==8;
    wire video=profile>=3 && profile<=6;
    wire [15:0] id=hyper ? 16'h4801 : ff ? 16'h4601 :
        profile==5 ? 16'h4101 : profile==6 ? 16'h4201 : 16'h5401;
    wire [15:0] a={addr[15:1],1'b0};
    wire [15:0] base=hyper ? 16'hfa24 : ff ? 16'hfd90 : 16'hfe80;
    wire [15:0] offset=a-base;
    wire access=video ? vram_cs && addr[17:16]==2 : (ff || hyper) && ram_cs;
    wire write=(ram_cs || vram_cs) && !rnw && !(&dsn);
    wire [3:0] mask={present,1'b1};
    wire valid=open && |present;
    wire [15:0] next_seq=seq==16'hfffe ? 16'd2 : seq+16'd2;
    wire [31:0] new_gen=generation==32'hffffffff ? 1 : generation+1'b1;
    function automatic [15:0] merged(input [15:0] old_value);
        merged={dsn[1] ? old_value[15:8] : dout[15:8],dsn[0] ? old_value[7:0] : dout[7:0]};
    endfunction
    always @(posedge clk) begin
        select_key<=0;
        if(reset || !(|present)) begin
            open<=0; written<=0; seq<=0; caller<=0; binding<=0; op<=0; arg<=0;
            ticket<=0; generation<=0; echo<=0; choice<=0;
        end else begin
            if(!write) written<=0;
            if(write && ram_ok && !written) begin
                written<=1;
                if(access) case(offset)
                    0: open<=0;
                    34: caller<=merged(caller);
                    36: op<=merged(op);
                    38: arg<=merged(arg);
                    40: echo[31:16]<=merged(echo[31:16]);
                    42: echo[15:0]<=merged(echo[15:0]);
                    44: ticket<=merged(ticket);
                    46: binding<=merged(binding);
                    32: if(dsn==0 && caller==16'h472b && binding==id) begin
                        if(!open && dout==2 && op==1 && arg==256 && echo==0 && ticket==0) begin
                            open<=1; seq<=2; generation<=new_gen;
                        end else if(valid && echo==generation && dout==next_seq &&
                                    op==2 && ticket==0 && arg<4 && mask[arg[1:0]]) begin
                            choice<=arg[1:0]; select_key<=1; seq<=dout;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end
    reg [15:0] response;
    always @* case(offset)
        0: response=seq;
        2: response=16'h432b;
        4: response=16'h0100;
        6: response=1;
        8: response=generation[31:16];
        10: response=generation[15:0];
        14: response={12'd0,mask};
        16: response={14'd0,active};
        18: response=16'hffff;
        24: response=seq;
        28: response=id;
        default: response=0;
    endcase
    assign result=valid && access && rnw && offset<32 ? response : ram;
endmodule
