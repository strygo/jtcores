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

    Author: Jose Tejada Gomez. Twitter: @topapate
    Version: 1.0
    Date: 30-1-2020 */

module jtcps1_prom_we #(
parameter        CPS=1, // 1, 15, or 2
                 REGSIZE=24, // This is defined at _game level
parameter [22:0] CPU_OFFSET =23'h0,
                 SND_OFFSET =23'h0,
                 PCM_OFFSET =23'h0,
                 GFX_OFFSET =23'h0,
parameter [ 5:0] CFG_BYTE   =6'd39  // location of the byte with encoder information
)(
    input                clk,
    input                ioctl_rom,
`ifdef CPS2_QSND24
    input      [26:0]    ioctl_addr,    // max 128 MB (JTFRAME_SDRAM_XL): the flat QSound image is 64.25 MiB
`else
    input      [25:0]    ioctl_addr,    // max 64 MB
`endif
    input      [ 7:0]    ioctl_dout,
    input                ioctl_wr,
    input                ioctl_ram,
`ifdef CPS2_OBJEXT
    output reg [23:0]    prog_addr, // 128 MiB module: bank 2 holds the object slice above 16 MiB
`else
    output reg [22:0]    prog_addr,
`endif
    output     [15:0]    prog_data,
    output reg [ 1:0]    prog_mask, // active low
    output reg [ 1:0]    prog_ba,
    output reg           prog_we,
    output reg           prom_we,   // for Q-Sound internal ROM
    input                prog_rdy,
    output reg           cfg_we,
    output               dwnld_busy,
    // Kabuki decoder (CPS 1.5)
    output               kabuki_we,
    // CPS2 keys
    output reg           cps2_key_we,
    output reg [ 1:0]    joymode
`ifdef CPS2_PRG8
    ,output reg         cps2_prog_ext = 1'b0
`endif
`ifdef CPS2_OBJEXT
    ,output reg         cps2_obj_ext = 1'b0
`endif
`ifdef CPS2_QSND24
    ,output reg         cps2_qsnd_ext = 1'b0
`endif
`ifdef CPS2_QSND32
    ,output reg         cps2_qsnd32 = 0
`ifdef CPS2_Z80_512
    ,output reg         cps2_z80_ext = 0
`ifdef CPS2_Z80_1M
    ,output reg         cps2_z80_1m = 0
`endif
`ifdef CPS2_PRG12
    ,output reg         cps2_prog_ext2 = 0
`endif
`ifdef CPS2_GFX96
    ,output reg         cps2_gfx96 = 0
`endif
`endif
`endif
`ifdef CPS2_GFX64
    ,output reg         cps2_gfx_full = 1'b0
`endif
);

`ifdef CPS2_NATIVE128
`include "jtframe_cps2_native.vh"
reg native_mode=0, native_bad=0, native_header_ok=0, native_finish=0;
reg native_last_rom=0;
reg [26:0] native_next=0;
`ifdef CPS2_QSND32
reg native_sample32=0;
`ifdef CPS2_Z80_1M
// Z80 size code from header byte 3 relative to byte 1 (0x21/0x31 256 KiB,
// 0x22/0x32 512 KiB, 0x24/0x34 1 MiB); any other value expects 256 KiB and is
// refused. The 12 MiB CPU profile (byte 1 0x30) and the sample profile compose.
reg [1:0] native_z80_size=0;
reg native_large_prg=0;
`ifdef CPS2_PRG12
wire native_early_prg = ioctl_addr==1 ? ioctl_dout==8'h30 : native_large_prg;
`else
wire native_early_prg = 1'b0;
`endif
wire [1:0] native_dout_z80 = ioctl_dout==(native_large_prg ? 8'h34 : 8'h24) ? 2'd2 :
                             ioctl_dout==(native_large_prg ? 8'h32 : 8'h22) ? 2'd1 : 2'd0;
wire [1:0] native_early_z80 = ioctl_addr==3 ? native_dout_z80 : native_z80_size;
`ifdef CPS2_GFX96
// Version 4 at header byte 14: 16 MiB samples in bank 0, 96 MiB graphics.
reg native_gfx96=0;
wire native_early_gfx96 = ioctl_addr==14 ? ioctl_dout==4 : native_gfx96;
wire [26:0] native_end = (native_sample32 ? NATIVE32_END : NATIVE_END) +
                         (native_z80_size==2'd2 ? 27'hc0000 : native_z80_size==2'd1 ? 27'h40000 : 27'd0) +
                         (native_large_prg ? 27'h400000 : 27'd0) +
                         (native_gfx96 ? GFX96_EXTRA : 27'd0);
wire native_early_wide = ioctl_addr==14 ? ioctl_dout==3 : native_sample32;
wire native_header_match = ioctl_addr<8 ?
    (ioctl_dout==native_expected_size(ioctl_addr[6:0],0,native_early_z80,native_early_prg) ||
     ioctl_dout==native_expected_size(ioctl_addr[6:0],1,native_early_z80,native_early_prg)) :
    ioctl_dout==native_expected_gfx(ioctl_addr[6:0],native_early_wide,native_z80_size,native_large_prg,native_early_gfx96);
`else
wire [26:0] native_end = (native_sample32 ? NATIVE32_END : NATIVE_END) +
                         (native_z80_size==2'd2 ? 27'hc0000 : native_z80_size==2'd1 ? 27'h40000 : 27'd0) +
                         (native_large_prg ? 27'h400000 : 27'd0);
wire native_early_wide = ioctl_addr==14 ? ioctl_dout==3 : native_sample32;
wire native_header_match = ioctl_addr<8 ?
    (ioctl_dout==native_expected_size(ioctl_addr[6:0],0,native_early_z80,native_early_prg) ||
     ioctl_dout==native_expected_size(ioctl_addr[6:0],1,native_early_z80,native_early_prg)) :
    ioctl_dout==native_expected_size(ioctl_addr[6:0],native_early_wide,native_z80_size,native_large_prg);
`endif
wire [15:0] native_delta = (native_z80_size==2'd2 ? 16'h0300 : native_z80_size==2'd1 ? 16'h0100 : 16'd0) +
                           (native_large_prg ? 16'h1000 : 16'd0);
wire native_mirror_ok = snd_start==(native_large_prg ? 16'h3000 : 16'h2000) && pcm_start==16'h2100+native_delta &&
    qsnd_start==(native_sample32 ? 16'ha100 : 16'h6100)+native_delta &&
    gfx_start==(native_sample32 ? 16'ha108 : 16'h6108)+native_delta;
always @(posedge clk) begin
    if((ioctl_rom && !native_last_rom) || (ioctl_wr && ioctl_rom && ioctl_addr==0)) begin
        native_z80_size<=0;
        native_large_prg<=0;
        cps2_z80_ext<=0;
        cps2_z80_1m<=0;
`ifdef CPS2_PRG12
        cps2_prog_ext2<=0;
`endif
`ifdef CPS2_GFX96
        native_gfx96<=0;
        cps2_gfx96<=0;
`endif
    end else begin
`ifdef CPS2_PRG12
        if(ioctl_wr && ioctl_rom && !ioctl_ram && ioctl_addr==1) native_large_prg<=ioctl_dout==8'h30;
`endif
        if(ioctl_wr && ioctl_rom && !ioctl_ram && ioctl_addr==3) native_z80_size<=native_dout_z80;
`ifdef CPS2_GFX96
        if(ioctl_wr && ioctl_rom && !ioctl_ram && ioctl_addr==14) native_gfx96<=ioctl_dout==4;
`endif
        if(native_finish && !ioctl_rom && !native_bad && (!prog_we || prog_rdy)) begin
            cps2_z80_ext<=native_z80_size!=2'd0;
            cps2_z80_1m<=native_z80_size==2'd2;
`ifdef CPS2_PRG12
            cps2_prog_ext2<=native_large_prg;
`endif
`ifdef CPS2_GFX96
            cps2_gfx96<=native_gfx96;
`endif
        end
    end
end
`elsif CPS2_PRG12
// 12 MiB CPU region: header byte 1 (the Z80 start, 0x3000 KiB) selects it and
// every later start moves by 4 MiB. The Z80 and sample profiles compose.
reg native_large_z80=0, native_large_prg=0;
wire native_early_prg = ioctl_addr==1 ? ioctl_dout==8'h30 : native_large_prg;
wire native_early_z80 = ioctl_addr==3 ? ioctl_dout==(native_large_prg ? 8'h32 : 8'h22) : native_large_z80;
wire [26:0] native_end = (native_sample32 ? NATIVE32_END : NATIVE_END) +
                         (native_large_z80 ? 27'h40000 : 27'd0) +
                         (native_large_prg ? 27'h400000 : 27'd0);
wire native_early_wide = ioctl_addr==14 ? ioctl_dout==3 : native_sample32;
wire native_header_match = ioctl_addr<8 ?
    (ioctl_dout==native_expected_prg(ioctl_addr[6:0],0,native_early_z80,native_early_prg) ||
     ioctl_dout==native_expected_prg(ioctl_addr[6:0],1,native_early_z80,native_early_prg)) :
    ioctl_dout==native_expected_prg(ioctl_addr[6:0],native_early_wide,native_large_z80,native_large_prg);
wire [15:0] native_delta = (native_large_z80 ? 16'h0100 : 16'd0) + (native_large_prg ? 16'h1000 : 16'd0);
wire native_mirror_ok = snd_start==(native_large_prg ? 16'h3000 : 16'h2000) && pcm_start==16'h2100+native_delta &&
    qsnd_start==(native_sample32 ? 16'ha100 : 16'h6100)+native_delta &&
    gfx_start==(native_sample32 ? 16'ha108 : 16'h6108)+native_delta;
always @(posedge clk) begin
    if((ioctl_rom && !native_last_rom) || (ioctl_wr && ioctl_rom && ioctl_addr==0)) begin
        native_large_z80<=0;
        native_large_prg<=0;
        cps2_z80_ext<=0;
        cps2_prog_ext2<=0;
    end else begin
        if(ioctl_wr && ioctl_rom && !ioctl_ram && ioctl_addr==1) native_large_prg<=ioctl_dout==8'h30;
        if(ioctl_wr && ioctl_rom && !ioctl_ram && ioctl_addr==3)
            native_large_z80<=ioctl_dout==(native_large_prg ? 8'h32 : 8'h22);
        if(native_finish && !ioctl_rom && !native_bad && (!prog_we || prog_rdy)) begin
            cps2_z80_ext<=native_large_z80;
            cps2_prog_ext2<=native_large_prg;
        end
    end
end
`elsif CPS2_Z80_512
reg native_large_z80=0;
wire native_early_z80 = ioctl_addr==3 ? ioctl_dout==8'h22 : native_large_z80;
wire [26:0] native_end = (native_sample32 ? NATIVE32_END : NATIVE_END) +
                         (native_large_z80 ? 27'h40000 : 27'd0);
wire native_early_wide = ioctl_addr==14 ? ioctl_dout==3 : native_sample32;
wire native_header_match = ioctl_addr<8 ?
    (ioctl_dout==native_expected_z80(ioctl_addr[6:0],0,native_early_z80) ||
     ioctl_dout==native_expected_z80(ioctl_addr[6:0],1,native_early_z80)) :
    ioctl_dout==native_expected_z80(ioctl_addr[6:0],native_early_wide,native_large_z80);
wire [15:0] native_delta = native_large_z80 ? 16'h0100 : 16'd0;
wire native_mirror_ok = snd_start==16'h2000 && pcm_start==16'h2100+native_delta &&
    qsnd_start==(native_sample32 ? 16'ha100 : 16'h6100)+native_delta &&
    gfx_start==(native_sample32 ? 16'ha108 : 16'h6108)+native_delta;
always @(posedge clk) begin
    if((ioctl_rom && !native_last_rom) || (ioctl_wr && ioctl_rom && ioctl_addr==0)) begin
        native_large_z80<=0;
        cps2_z80_ext<=0;
    end else begin
        if(ioctl_wr && ioctl_rom && !ioctl_ram && ioctl_addr==3) native_large_z80<=ioctl_dout==8'h22;
        if(native_finish && !ioctl_rom && !native_bad && (!prog_we || prog_rdy))
            cps2_z80_ext<=native_large_z80;
    end
end
`else
wire [26:0] native_end = native_sample32 ? NATIVE32_END : NATIVE_END;
wire native_early_wide = ioctl_addr==14 ? ioctl_dout==3 : native_sample32;
wire native_header_match = ioctl_addr<8 ?
    (ioctl_dout==native_expected_profile(ioctl_addr[6:0],0) ||
     ioctl_dout==native_expected_profile(ioctl_addr[6:0],1)) :
    ioctl_dout==native_expected_profile(ioctl_addr[6:0],native_early_wide);
wire native_mirror_ok = snd_start==16'h2000 && pcm_start==16'h2100 &&
    qsnd_start==(native_sample32 ? 16'ha100 : 16'h6100) &&
    gfx_start==(native_sample32 ? 16'ha108 : 16'h6108);
`endif
always @(posedge clk) begin
    if((ioctl_rom && !native_last_rom) || (ioctl_wr && ioctl_rom && ioctl_addr==0)) native_sample32<=0;
    else if(ioctl_wr && ioctl_rom && !ioctl_ram && ioctl_addr==14) native_sample32<=ioctl_dout==3;
end
`endif
`ifdef CPS2_QSND32
wire native_write = !native_mode || (native_header_ok && !native_bad &&
                    ioctl_addr>=128 && ioctl_addr<native_end && ioctl_addr==native_next);
`else
wire native_write = !native_mode || (native_header_ok && !native_bad &&
                    ioctl_addr>=128 && ioctl_addr<NATIVE_END && ioctl_addr==native_next);
`endif
wire native_load = native_mode && native_header_ok && !native_bad;
wire load_prog_ext = native_load || cps2_prog_ext;
wire load_obj_ext  = native_load || cps2_obj_ext;
wire load_qsnd_ext = native_load || cps2_qsnd_ext;
wire load_gfx_full = native_load || cps2_gfx_full;
assign dwnld_busy = ioctl_rom || (native_mode && (native_bad || native_finish));
// Check all header fields again at the native boundary, then require every
// payload byte in order. A user reset is deliberately not an image reload.
always @(posedge clk) begin
    native_last_rom <= ioctl_rom;
    if(ioctl_rom && !native_last_rom) begin
        native_mode <= 0;
        native_bad <= 0;
        native_header_ok <= 0;
        native_finish <= 0;
        native_next <= 0;
    end
    if(ioctl_wr && ioctl_rom && !ioctl_ram) begin
        if(ioctl_addr==0) begin
            native_mode <= 0;
            native_next <= 1;
            native_bad <= ioctl_dout!=native_expected(0);
            native_header_ok <= 0;
            native_finish <= 0;
        end else begin
            native_next <= native_next+1'b1;
`ifdef CPS2_QSND32
            if(ioctl_addr!=native_next ||
               (ioctl_addr<128 && native_fixed(ioctl_addr[6:0]) &&
                !native_header_match) ||
               (native_mode && ioctl_addr>=native_end)) native_bad <= 1;
`else
            if(ioctl_addr!=native_next ||
               (ioctl_addr<128 && native_fixed(ioctl_addr[6:0]) &&
                ioctl_dout!=native_expected(ioctl_addr[6:0])) ||
               (native_mode && ioctl_addr>=NATIVE_END)) native_bad <= 1;
`endif
            if(ioctl_addr==14 && ext_header_step==2)
                native_mode <= ioctl_dout!=1 && ioctl_dout!=8'h7f;
            if(ioctl_addr==127)
                native_header_ok <= !native_bad && ioctl_addr==native_next &&
`ifdef CPS2_QSND32
                                    ioctl_dout==native_expected(127) && native_mirror_ok;
`else
                                    ioctl_dout==native_expected(127);
`endif
        end
    end
    if(!ioctl_rom && native_last_rom && native_mode) begin
        native_finish <= 1;
`ifdef CPS2_QSND32
        if(native_next!=native_end || !native_header_ok) native_bad <= 1;
`else
        if(native_next!=NATIVE_END || !native_header_ok) native_bad <= 1;
`endif
    end
    if(native_finish && !ioctl_rom && !native_bad && (!prog_we || prog_rdy)) native_finish <= 0;
end
`else
assign dwnld_busy = ioctl_rom;
`endif

// The start position header has 16 bytes, from which 6 are actually used and
// 10 are reserved
localparam [25:0] START_BYTES   = 8,
                  START_HEADER  = 16,
                  STARTW        = START_BYTES<<3;

localparam [25:0] FULL_HEADER   = 26'd64,
                  KABUKI_HEADER = 26'd48,
                  KABUKI_END    = KABUKI_HEADER + 26'd11,
                  CPS2_KEYS     = 26'd44,
                  CPS2_END      = 26'd64;

localparam [ 5:0] JOY_BYTE      = 6'h28;

reg  [STARTW-1:0] starts;
wire       [15:0] snd_start, pcm_start, gfx_start, qsnd_start;
reg        [ 7:0] pre_data;
reg        [ 1:0] kabuki_sr; // For 96MHz the write pulse must last two cycles

assign snd_start  = starts[15: 0];
assign pcm_start  = starts[31:16];
assign gfx_start  = starts[47:32];
assign qsnd_start = starts[63:48];
assign prog_data  = {2{pre_data}};
`ifdef CPS15
assign kabuki_we  = kabuki_sr[0];
`else
assign kabuki_we  = 0;
`endif

`ifdef CPS2_QSND24
// Flat QSound (marker bit 04) orders the image CPU, Z80, samples, DSP
// firmware, graphics: the four 16-bit KiB start fields keep their meaning and
// stay below 64 MiB, and graphics become the open-ended top region. The
// download address is therefore 27 bits wide and every region compare uses
// all of it, so an address above 64 MiB never aliases a low region. Without
// the capability the regions are the stock ones (firmware open-ended on top).
`ifdef CPS2_NATIVE128
wire [26:0] bulk_addr = ioctl_addr - (native_mode ? 27'd128 : 27'd64);
`else
wire [26:0] bulk_addr = ioctl_addr - FULL_HEADER; // the header is excluded
`endif
wire [26:0] cpu_addr  = bulk_addr ; // the header is excluded
wire [26:0] snd_addr  = bulk_addr - { snd_start[15:0], 10'd0 };
wire [26:0] pcm_addr  = bulk_addr - { pcm_start[15:0], 10'd0 };
wire [26:0] gfx_off   = bulk_addr - { gfx_start, 10'd0 };
wire [16:0] bulk_kib  = bulk_addr[26:10];
reg  [25:0] gfx_addr;
reg  [ 1:0] gfx_bank;

wire is_cps    = ioctl_addr > 7 && ioctl_addr < (REGSIZE+START_HEADER);
wire is_kabuki = ioctl_addr >= KABUKI_HEADER && ioctl_addr < KABUKI_END;
wire is_cps2   = ioctl_addr >= CPS2_KEYS && ioctl_addr < CPS2_END;
wire is_cpu    = bulk_kib < {1'b0, snd_start};
wire is_snd    = bulk_kib < {1'b0, pcm_start}  && bulk_kib >= {1'b0, snd_start};
`ifdef CPS2_NATIVE128
wire is_oki    = bulk_kib < {1'b0, load_qsnd_ext ? qsnd_start : gfx_start} && bulk_kib >= {1'b0, pcm_start};
wire is_gfx    = bulk_kib >= {1'b0, gfx_start} && (load_qsnd_ext || bulk_kib < {1'b0, qsnd_start});
wire is_qsnd   = ioctl_addr >= (native_mode ? 27'd128 : 27'd64) && bulk_kib >= {1'b0, qsnd_start} &&
                 (!load_qsnd_ext || bulk_kib < {1'b0, gfx_start});
`else
wire is_oki    = bulk_kib < {1'b0, cps2_qsnd_ext ? qsnd_start : gfx_start} && bulk_kib >= {1'b0, pcm_start};
wire is_gfx    = bulk_kib >= {1'b0, gfx_start} && (cps2_qsnd_ext || bulk_kib < {1'b0, qsnd_start});
wire is_qsnd   = ioctl_addr >= FULL_HEADER && bulk_kib >= {1'b0, qsnd_start} && // Q-Sound ROM
                 (!cps2_qsnd_ext || bulk_kib < {1'b0, gfx_start});
`endif
// The flat order: exactly 16 MiB of samples, then exactly 8 KiB of DSP
// firmware on an 8 KiB boundary (its bytes address the DSP ROM with
// bulk_addr[12:0]), then graphics.
wire qsnd_flat_ok = (qsnd_start - pcm_start) == 16'h4000 && (gfx_start - qsnd_start) == 16'd8 &&
                    qsnd_start[2:0] == 3'd0;
`else
wire [25:0] bulk_addr = ioctl_addr - FULL_HEADER; // the header is excluded
wire [25:0] cpu_addr  = bulk_addr ; // the header is excluded
wire [25:0] snd_addr  = bulk_addr - { snd_start[15:0], 10'd0 };
wire [25:0] pcm_addr  = bulk_addr - { pcm_start[15:0], 10'd0 };
reg  [25:0] gfx_addr;
reg  [ 1:0] gfx_bank;

wire is_cps    = ioctl_addr > 7 && ioctl_addr < (REGSIZE+START_HEADER);
wire is_kabuki = ioctl_addr >= KABUKI_HEADER && ioctl_addr < KABUKI_END;
wire is_cps2   = ioctl_addr >= CPS2_KEYS && ioctl_addr < CPS2_END;
wire is_cpu    = bulk_addr[25:10] < snd_start;
wire is_snd    = bulk_addr[25:10] < pcm_start  && bulk_addr[25:10] >=snd_start;
wire is_oki    = bulk_addr[25:10] < gfx_start  && bulk_addr[25:10] >=pcm_start;
wire is_gfx    = bulk_addr[25:10] < qsnd_start && bulk_addr[25:10] >=gfx_start;
wire is_qsnd   = ioctl_addr >= FULL_HEADER && bulk_addr[25:10] >=qsnd_start; // Q-Sound ROM
`endif

`ifdef CPS2_PRG8
// Prototype header bytes 12..15: "C2", version 1, program capability 1.
// A fresh download clears authorization at byte 0; a user reset retains it.
// Only a complete, ordered marker with an exact 8 MiB CPU region enables it.
reg [2:0] ext_header_step = 0;
`ifdef CPS2_GFX64
`ifndef CPS2_QSND24
    `CPS2_GFX64_requires_CPS2_QSND24
`endif
// Development-only version 7f. Version 1 retains its 40 MiB slice semantics.
// M2 will replace this diagnostic envelope with the bounded release format.
reg full_header = 0;
wire full_header_ok = ioctl_dout==8'h07 && qsnd_flat_ok &&
                      pcm_start > snd_start && qsnd_start > pcm_start && gfx_start > qsnd_start;
`endif
`ifdef CPS2_QSND24
`ifdef CPS2_GFX64
wire cap_ok = ext_header_step==3 && snd_start==16'h2000 && (
                full_header ? full_header_ok :
                (ioctl_dout==8'h01 ||
                (ioctl_dout==8'h03 && gfx_slice_ok) ||
               ((ioctl_dout==8'h05 || ioctl_dout==8'h07) && qsnd_flat_ok)));
`else
wire cap_ok = ext_header_step==3 && snd_start==16'h2000 && (
                ioctl_dout==8'h01 ||
               (ioctl_dout==8'h03 && gfx_slice_ok) ||
              ((ioctl_dout==8'h05 || ioctl_dout==8'h07) && qsnd_flat_ok));
`endif
`endif
always @(posedge clk) begin
`ifdef CPS2_NATIVE128
    if(ioctl_rom && !native_last_rom) begin
        cps2_prog_ext <= 0;
        cps2_obj_ext <= 0;
        cps2_qsnd_ext <= 0;
`ifdef CPS2_QSND32
        cps2_qsnd32 <= 0;
`endif
        cps2_gfx_full <= 0;
    end
`endif
    if (ioctl_wr && ioctl_rom && !ioctl_ram) begin
        if (ioctl_addr==0) begin
            cps2_prog_ext <= 0;
`ifdef CPS2_OBJEXT
            cps2_obj_ext  <= 0;
`endif
`ifdef CPS2_QSND24
            cps2_qsnd_ext <= 0;
`ifdef CPS2_QSND32
            cps2_qsnd32 <= 0;
`endif
`endif
`ifdef CPS2_GFX64
            cps2_gfx_full <= 0;
            full_header <= 0;
`endif
            ext_header_step <= 0;
        end else if (ioctl_addr==12) begin
            cps2_prog_ext <= 0;
`ifdef CPS2_OBJEXT
            cps2_obj_ext  <= 0;
`endif
`ifdef CPS2_QSND24
            cps2_qsnd_ext <= 0;
`ifdef CPS2_QSND32
            cps2_qsnd32 <= 0;
`endif
`endif
`ifdef CPS2_GFX64
            cps2_gfx_full <= 0;
            full_header <= 0;
`endif
            ext_header_step <= ioctl_dout==8'h43 ? 1 : 0;
        end else if (ioctl_addr==13) begin
            ext_header_step <= ext_header_step==1 && ioctl_dout==8'h32 ? 2 : 0;
        end else if (ioctl_addr==14) begin
`ifdef CPS2_GFX64
            ext_header_step <= ext_header_step==2 && (ioctl_dout==8'h01 || ioctl_dout==8'h7f) ? 3 : 0;
            full_header <= ext_header_step==2 && ioctl_dout==8'h7f;
`else
            ext_header_step <= ext_header_step==2 && ioctl_dout==8'h01 ? 3 : 0;
`endif
        end else if (ioctl_addr==15) begin
`ifdef CPS2_QSND24
            // Byte 15 is a capability mask: 01 program window, 02 object slice,
            // 04 flat QSound. Accepted: 01, 03, 05 and 07. 03 needs the 40 MiB
            // graphics region of the stock order; 05 and 07 need the flat
            // order (qsnd_flat_ok), where graphics are open-ended and the 07
            // slice size is bounded at download instead (gfx_allowed). Any
            // other value or a failed condition leaves every capability off.
            cps2_prog_ext <= cap_ok;
            cps2_obj_ext  <= cap_ok && ioctl_dout[1];
            cps2_qsnd_ext <= cap_ok && ioctl_dout[2];
`ifdef CPS2_GFX64
            cps2_gfx_full <= cap_ok && full_header;
`endif
`elsif CPS2_OBJEXT
            // Byte 15 is a capability mask: 01 = program window, 03 = program
            // window plus the 8 MiB object extension slice. 03 additionally
            // requires a graphics region of exactly 40 MiB (32 MiB library +
            // slice). Any other value or an incomplete marker fails closed.
            cps2_prog_ext <= ext_header_step==3 && snd_start==16'h2000 &&
                             (ioctl_dout==8'h01 || (ioctl_dout==8'h03 && gfx_slice_ok));
            cps2_obj_ext  <= ext_header_step==3 && snd_start==16'h2000 &&
                             ioctl_dout==8'h03 && gfx_slice_ok;
`else
            cps2_prog_ext <= ext_header_step==3 && ioctl_dout==8'h01 && snd_start==16'h2000;
`endif
            ext_header_step <= 0;
        end
    end
`ifdef CPS2_NATIVE128
    if(native_finish && !ioctl_rom && !native_bad && (!prog_we || prog_rdy)) begin
        cps2_prog_ext <= 1;
        cps2_obj_ext <= 1;
        cps2_qsnd_ext <= 1;
`ifdef CPS2_QSND32
        cps2_qsnd32 <= native_sample32;
`endif
        cps2_gfx_full <= 1;
    end
`endif
end
`ifdef CPS2_PRG12
// CPU bytes 8..12 MiB go to bank-0 bytes 12..16 MiB; without the profile the
// cap stays 8 MiB, so bit 23 is never set and the mapping is the 8 MiB one.
wire [22:0] cpu_phys = load_prog_ext ? {cpu_addr[23]|cpu_addr[22], cpu_addr[23], cpu_addr[21:1]} : cpu_addr[23:1];
wire cpu_allowed = !is_cpu || (load_prog_ext ? bulk_addr<(native_large_prg ? 27'h0c00000 : 27'h0800000) : bulk_addr<27'h0400000);
`elsif CPS2_NATIVE128
wire [22:0] cpu_phys = load_prog_ext ? {cpu_addr[22], 1'b0, cpu_addr[21:1]} : cpu_addr[23:1];
wire cpu_allowed = !is_cpu || (load_prog_ext ? bulk_addr<27'h0800000 : bulk_addr<27'h0400000);
`else
wire [22:0] cpu_phys = cps2_prog_ext ? {cpu_addr[22], 1'b0, cpu_addr[21:1]} : cpu_addr[23:1];
wire cpu_allowed = !is_cpu || (cps2_prog_ext ? bulk_addr<26'h0800000 : bulk_addr<26'h0400000);
`endif
`else
wire [22:0] cpu_phys = cpu_addr[23:1];
wire cpu_allowed = 1'b1;
`endif

`ifdef CPS2_OBJEXT
// Object extension slice: graphics region byte offsets 32..40 MiB keep the
// bank-2/bit-22 rule of the 32 MiB library and set SDRAM word address bit 23,
// so they land in bank 2 bytes 16..24 MiB, where the OBJ slot reads tile code
// bit 18 (ext=1, bank bits 00). Region starts are 16-bit KiB counts, so the
// 40 MiB region still fits the stock header; without the capability the
// bytes above 32 MiB are dropped instead of overwriting the library.
wire        gfx_slice_ok  = (qsnd_start - gfx_start) == 16'ha000;
`ifdef CPS2_NATIVE128
wire        gfx_slice     = load_obj_ext && gfx_addr[25];
`else
wire        gfx_slice     = cps2_obj_ext && gfx_addr[25];
`endif
wire [23:0] gfx_phys      = {gfx_slice, gfx_addr[24], gfx_addr[22:1]};
`ifdef CPS2_QSND24
// In the flat order graphics are the open-ended top region: bytes past the
// library (32 MiB, 40 MiB with the slice) are dropped, never wrapped.
`ifdef CPS2_GFX96
// Graphics bytes 64..96 MiB (plane 2) fill SDRAM bank 1 in the library order
// of one 32 MiB plane: word address {lib[24], lib[23], lib[22:1]}.
wire        gfx_plane2  = native_load && native_gfx96 && gfx_off[26:25]==2'b10;
wire        gfx_allowed = !is_gfx || (load_qsnd_ext ?
                            gfx_off < (native_load && native_gfx96 ? 27'h6000000 :
                                      load_gfx_full ? 27'h4000000 :
                                      (load_obj_ext ? 27'h2800000 : 27'h2000000)) :
                            !gfx_addr[25] || load_obj_ext);
`elsif CPS2_NATIVE128
wire        gfx_allowed = !is_gfx || (load_qsnd_ext ?
                            gfx_off < (load_gfx_full ? 27'h4000000 :
                                      (load_obj_ext ? 27'h2800000 : 27'h2000000)) :
                            !gfx_addr[25] || load_obj_ext);
`elsif CPS2_GFX64
wire        gfx_allowed   = !is_gfx || (cps2_qsnd_ext ?
                                gfx_off < (cps2_gfx_full ? 27'h4000000 :
                                           (cps2_obj_ext ? 27'h2800000 : 27'h2000000)) :
                                !gfx_addr[25] || cps2_obj_ext);
`else
wire        gfx_allowed   = !is_gfx || (cps2_qsnd_ext ?
                                gfx_off < (cps2_obj_ext ? 27'h2800000 : 27'h2000000) :
                                !gfx_addr[25] || cps2_obj_ext);
`endif
`else
wire        gfx_allowed   = !is_gfx || !gfx_addr[25] || cps2_obj_ext;
`endif
`else
wire [22:0] gfx_phys      = {gfx_addr[24], gfx_addr[22:1]};
wire        gfx_allowed   = 1'b1;
`endif

reg       decrypt, pang3, pang3_bit;
reg [7:0] pang3_decrypt;

always @(*) begin
`ifdef CPS2_QSND24
    gfx_addr  = gfx_off[25:0];
`else
    gfx_addr  = bulk_addr - { gfx_start, 10'd0 };
`endif
`ifdef CPS2
    // CPS2 address lines are scrambled
    gfx_addr = { gfx_addr[25:21], gfx_addr[3], gfx_addr[20:4], gfx_addr[2:0] };
    gfx_bank = { 1'b1, gfx_addr[23]};
`else
    gfx_bank  = 2'b11;
`endif
end


// The decryption is literally copied from MAME, it is up to
// the synthesizer to optimize the code. And it will.
always @(*) begin
    if( CPS==1 ) begin
        pang3 = is_cpu && cpu_addr[19] && decrypt  && (cpu_addr[0]^pang3_bit);
        pang3_decrypt =
            (((((((ioctl_dout[0] ? 8'h04 : 8'h00)  ^
                  (ioctl_dout[1] ? 8'h21 : 8'h00)) ^
                  (ioctl_dout[2] ? 8'h01 : 8'h00)) ^
                  (ioctl_dout[3] ? 8'h00 : 8'h50)) ^
                  (ioctl_dout[4] ? 8'h40 : 8'h00)) ^
                  (ioctl_dout[5] ? 8'h06 : 8'h00)) ^
                  (ioctl_dout[6] ? 8'h08 : 8'h00)) ^
                  (ioctl_dout[7] ? 8'h00 : 8'h88);
    end else begin
        pang3 = 0;
        pang3_decrypt = 8'd0;
    end
end

always @(posedge clk) begin
    if ( ioctl_wr && !ioctl_ram ) begin
        pre_data  <= pang3 ?
            pang3_decrypt : ioctl_dout;
        prog_mask <= !ioctl_addr[0] ? 2'b10 : 2'b01;
`ifdef CPS2_GFX96
        // gfx96: samples at bank-0 bytes 16..32 MiB, graphics plane 2 in bank 1
        prog_addr <= is_cpu ? cpu_phys + CPU_OFFSET : (
                     is_snd ?  snd_addr[23:1] + SND_OFFSET : (
                     is_oki ? (native_load && native_gfx96 ? {1'b1,pcm_addr[23:1]} :
                               native_load && native_sample32 ? pcm_addr[24:1] : {1'b0,pcm_addr[23:1]}) + PCM_OFFSET :
                     is_gfx ? (gfx_plane2 ? {gfx_addr[24], gfx_addr[23], gfx_addr[22:1]} : gfx_phys + GFX_OFFSET) :
                              {10'd0, bulk_addr[12:0]}));
        prog_ba   <= (is_cpu||is_snd||(is_oki && native_load && native_gfx96)) ? 2'd0 :
                     ( is_gfx ? (gfx_plane2 ? 2'd1 : gfx_bank) : 2'd1 );
`else
        prog_addr <= is_cpu ? cpu_phys + CPU_OFFSET : (
                     is_snd ?  snd_addr[23:1] + SND_OFFSET : (
`ifdef CPS2_QSND32
                     is_oki ? (native_load && native_sample32 ? pcm_addr[24:1] : {1'b0,pcm_addr[23:1]}) + PCM_OFFSET :
`else
                     is_oki ?  pcm_addr[23:1] + PCM_OFFSET :
`endif
                     is_gfx ?  gfx_phys + GFX_OFFSET : {10'd0, bulk_addr[12:0]}));
        prog_ba   <= (is_cpu||is_snd) ? 2'd0 : ( is_gfx ? gfx_bank : 2'd1 );
`endif
        if( is_kabuki )
            kabuki_sr <= 2'b11;
        if( is_cps2 ) begin
            cps2_key_we <= 1;
        end
        if( ioctl_addr < START_BYTES ) begin
            starts  <= { ioctl_dout, starts[STARTW-1:8] };
            cfg_we  <= 1'b0;
            prog_we <= 1'b0;
            prom_we <= 1'b0;
        end else begin
            if( is_cps ) begin
                cfg_we    <= 1'b1;
                prog_we   <= 1'b0;
                prom_we   <= 1'b0;
                if( ioctl_addr[5:0] == CFG_BYTE )
                    {decrypt, pang3_bit} <= ioctl_dout[7:6];
            `ifdef CPS2_NATIVE128
            end else if(native_mode && ioctl_addr<128) begin
                cfg_we <= 0;
                prog_we <= 0;
                prom_we <= 0;
`endif
            end else if(ioctl_addr>=FULL_HEADER) begin
                cfg_we    <= 1'b0;
                `ifdef CPS2_NATIVE128
                prog_we   <= ~is_qsnd && cpu_allowed && gfx_allowed && native_write;
                prom_we   <=  is_qsnd && native_write;
`else
                prog_we   <= ~is_qsnd && cpu_allowed && gfx_allowed;
                prom_we   <=  is_qsnd;
`endif
            end else if( ioctl_addr[5:0] == JOY_BYTE ) begin
                joymode <= ioctl_dout[1:0]; // only CPS2
            end
        end
    end
    else begin
        cps2_key_we <= 0;
        `ifdef CPS2_NATIVE128
        if((!native_mode && !ioctl_rom) || prog_rdy) prog_we <= 0;
`else
        if(!ioctl_rom || prog_rdy) prog_we  <= 1'b0;
`endif
        if( !ioctl_rom ) begin
            decrypt    <= 0;
            prom_we    <= 0;
        end
        kabuki_sr <= kabuki_sr>>1;
        cfg_we    <= 0;
    end
end

endmodule
