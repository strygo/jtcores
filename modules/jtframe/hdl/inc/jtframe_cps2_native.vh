// Native-only CPS2 capacity profile. Included inside both loader modules.
// Generated metadata is checked against the executable image_format.py gate.
`ifdef CPS2_NATIVE128
`ifndef CPS2_GFX64
    `CPS2_NATIVE128_requires_CPS2_GFX64
`endif
localparam [26:0] NATIVE_END = 27'd92545152;
function [7:0] native_expected;
    input [6:0] address;
    reg [31:0] word_value;
    begin
        case(address[6:2])
            5'd0: word_value = 32'h21002000;
            5'd1: word_value = 32'h61006108;
            5'd2: word_value = 32'h00000000;
            5'd3: word_value = 32'h07023243;
            5'd16: word_value = 32'h58453243;
            5'd17: word_value = 32'h00400002;
            5'd18: word_value = 32'h00000080;
            5'd19: word_value = 32'h00800000;
            5'd20: word_value = 32'h00800080;
            5'd21: word_value = 32'h00040000;
            5'd22: word_value = 32'h00840080;
            5'd23: word_value = 32'h01000000;
            5'd24: word_value = 32'h01840080;
            5'd25: word_value = 32'h00002000;
            5'd26: word_value = 32'h01842080;
            5'd27: word_value = 32'h04000000;
            5'd28: word_value = 32'h05842080;
            5'd29: word_value = 32'h00000000;
            5'd30: word_value = 32'h00000000;
            5'd31: word_value = 32'h00000000;
            default: word_value = 0; // configuration/keys are unconstrained
        endcase
        native_expected = word_value[{address[1:0],3'b000}+:8];
    end
endfunction
`ifdef CPS2_QSND32
`ifndef CPS2_QSND24
    `CPS2_QSND32_requires_CPS2_QSND24
`endif
localparam [26:0] NATIVE32_END = 27'd109322368;
function [7:0] native_expected_profile;
    input [6:0] address;
    input wide;
    reg [31:0] word_value;
    begin
        case(address[6:2])
            5'd0: word_value = 32'h21002000;
            5'd1: word_value = 32'ha100a108;
            5'd2: word_value = 32'h00000000;
            5'd3: word_value = 32'h07033243;
            5'd16: word_value = 32'h58453243;
            5'd17: word_value = 32'h00400003;
            5'd18: word_value = 32'h00000080;
            5'd19: word_value = 32'h00800000;
            5'd20: word_value = 32'h00800080;
            5'd21: word_value = 32'h00040000;
            5'd22: word_value = 32'h00840080;
            5'd23: word_value = 32'h02000000;
            5'd24: word_value = 32'h02840080;
            5'd25: word_value = 32'h00002000;
            5'd26: word_value = 32'h02842080;
            5'd27: word_value = 32'h04000000;
            5'd28: word_value = 32'h06842080;
            5'd29: word_value = 32'h00000000;
            5'd30: word_value = 32'h00000000;
            5'd31: word_value = 32'h00000000;
            default: word_value = 0;
        endcase
        native_expected_profile = wide ? word_value[{address[1:0],3'b000}+:8] : native_expected(address);
    end
endfunction
`endif
function native_fixed;
    input [6:0] address;
    begin native_fixed = address < 16 || address >= 64; end
endfunction
`endif

`ifdef CPS2_Z80_512
`ifndef CPS2_QSND32
    `CPS2_Z80_512_requires_CPS2_QSND32
`endif
// Same descriptor, with the Z80 extent and every following start checked.
function [7:0] native_expected_z80;
    input [6:0] address;
    input wide, expanded;
    reg [31:0] word_value;
    integer lane;
    begin
        for(lane=0;lane<4;lane=lane+1)
            word_value[lane*8+:8]=native_expected_profile({address[6:2],2'b00}+lane[6:0],wide);
        if(expanded) case(address[6:2])
            5'd0: word_value=word_value+32'h01000000;
            5'd1: word_value=word_value+32'h01000100;
            5'd21: word_value=32'h00080000;
            5'd22,5'd24,5'd26,5'd28: word_value=word_value+32'h00040000;
            default: ;
        endcase
        native_expected_z80=word_value[{address[1:0],3'b000}+:8];
    end
endfunction
`endif

`ifdef CPS2_PRG12
`ifndef CPS2_Z80_512
    `CPS2_PRG12_requires_CPS2_Z80_512
`endif
// 12 MiB CPU region (program windows E and F): the same descriptor with the
// CPU extent, the four KiB starts and every following offset moved by 4 MiB.
function [7:0] native_expected_prg;
    input [6:0] address;
    input wide, expanded, prg12;
    reg [31:0] word_value;
    integer lane;
    begin
        for(lane=0;lane<4;lane=lane+1)
            word_value[lane*8+:8]=native_expected_z80({address[6:2],2'b00}+lane[6:0],wide,expanded);
        if(prg12) case(address[6:2])
            5'd0,5'd1: word_value=word_value+32'h10001000;
            5'd19: word_value=32'h00c00000;
            5'd20,5'd22,5'd24,5'd26,5'd28: word_value=word_value+32'h00400000;
            default: ;
        endcase
        native_expected_prg=word_value[{address[1:0],3'b000}+:8];
    end
endfunction
`endif

`ifdef CPS2_Z80_1M
`ifndef CPS2_Z80_512
    `CPS2_Z80_1M_requires_CPS2_Z80_512
`endif
// Z80 size code (header byte 3 - byte 1): 0 = 256 KiB (1), 1 = 512 KiB (2),
// 2 = 1 MiB (4). Each dimension adds its own deltas; prg12 is the 12 MiB CPU
// region of the program-window profile.
function [7:0] native_expected_size;
    input [6:0] address;
    input wide;
    input [1:0] z80_size;
    input prg12;
    reg [31:0] word_value;
    integer lane;
    begin
        for(lane=0;lane<4;lane=lane+1)
            word_value[lane*8+:8]=native_expected_z80({address[6:2],2'b00}+lane[6:0],wide,z80_size==2'd1);
        if(z80_size==2'd2) case(address[6:2])
            5'd0: word_value=word_value+32'h03000000;
            5'd1: word_value=word_value+32'h03000300;
            5'd21: word_value=32'h00100000;
            5'd22,5'd24,5'd26,5'd28: word_value=word_value+32'h000c0000;
            default: ;
        endcase
        if(prg12) case(address[6:2])
            5'd0,5'd1: word_value=word_value+32'h10001000;
            5'd19: word_value=32'h00c00000;
            5'd20,5'd22,5'd24,5'd26,5'd28: word_value=word_value+32'h00400000;
            default: ;
        endcase
        native_expected_size=word_value[{address[1:0],3'b000}+:8];
    end
endfunction
`endif

`ifdef CPS2_GFX96
`ifndef CPS2_Z80_1M
    `CPS2_GFX96_requires_CPS2_Z80_1M
`endif
// Experimental 96 MiB graphics profile, identity version 4 (header byte 14
// and the C2EX version). The layout is the 16 MiB sample one with a 96 MiB
// graphics region: the region starts are unchanged, the graphics length is
// 0x06000000 and the native end moves by 32 MiB. The loader places the
// samples in SDRAM bank 0 (bytes 16..32 MiB) and graphics bytes 64..96 MiB
// in bank 1. It composes with the Z80 and 12 MiB program profiles; a gfx96
// image never declares 32 MiB of samples.
localparam [26:0] GFX96_EXTRA = 27'h2000000;
function [7:0] native_expected_gfx;
    input [6:0] address;
    input wide;
    input [1:0] z80_size;
    input prg12;
    input gfx96;
    reg [31:0] word_value;
    integer lane;
    begin
        for(lane=0;lane<4;lane=lane+1)
            word_value[lane*8+:8]=native_expected_size({address[6:2],2'b00}+lane[6:0],wide&~gfx96,z80_size,prg12);
        if(gfx96) case(address[6:2])
            5'd3:  word_value=32'h07043243;
            5'd17: word_value=32'h00400004;
            5'd27: word_value=32'h06000000;
            5'd28: word_value=word_value+32'h02000000;
            default: ;
        endcase
        native_expected_gfx=word_value[{address[1:0],3'b000}+:8];
    end
endfunction
`endif
