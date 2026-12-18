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
    Date: 15-12-2026 */

// CPS-1 and CPS-1.5 soundtrack slots: the shared CPS+ 2.0 slot unit on six
// HPS disks (port 0 stays JTFRAME's) and the shared slot player. The
// resident player keeps the board whenever no 2.0 launcher armed the unit:
// every output then equals its legacy input.
module cps_early_unit #(
    parameter bit QSOUND=0,
    parameter integer BOOT_LIMIT=192000000, READ_LIMIT=768000000
)(
    input wire clk, reset, native_ready, pause, cen_sample, cen_frame,
    input wire [145:0] rx, output wire [62:0] tx,
    input wire rom_wr, input wire [26:0] rom_addr, input wire [7:0] rom_data,
    // 68000: the CPS-1 latch or the QSound mailbox byte writes.
    input wire game_wr, input wire [23:0] game_addr, input wire [7:0] game_data,
    // Audio 1.x device (cps_audio_decode in jtcps1_main).
    input wire probe_cs, port_cs, word_cycle, rnw, input wire [4:1] port_addr,
    input wire [15:0] bus_dout, output wire override_read, output wire [15:0] reply,
    // CPS-1.5 sound CPU RAM; CPS-1 reads z80_latch instead of the 68000 latch.
    input wire snd_wt, input wire [12:0] snd_wa, input wire [7:0] snd_wd,
    output wire inj_we, output wire [12:0] inj_addr, output wire [7:0] inj_data,
    output wire [7:0] z80_latch,
    // The resident player.
    input wire legacy_gate, legacy_playing, input wire [15:0] legacy_rate,
    input wire signed [15:0] legacy_l, legacy_r,
    output wire armed, live, hold, gate, playing,
    output wire [15:0] rate, output wire signed [15:0] audio_l, audio_r
);
    wire mem_rd, mem_ack, finished, start, stop, held, slot_gate;
    wire [31:3] mem_addr;
    wire [63:0] mem_data;
    wire [5:0] level;
    wire [127:0] row;
    cps_slot_unit #(.SLOTS(6),.BOOT_LIMIT(BOOT_LIMIT),.READ_LIMIT(READ_LIMIT),
        .FAMILIES(QSOUND ? 4'b0100 : 4'b0010)) slots(
        .clk(clk), .game_reset(reset), .native_ready(native_ready), .paused(pause),
        .frame(cen_frame), .rx(rx), .tx(tx), .rom_wr(rom_wr), .rom_addr(rom_addr),
        .rom_data(rom_data), .game_wr(game_wr), .game_addr(game_addr),
        .game_data(game_data), .hold(hold), .gate(slot_gate), .z80_latch(z80_latch),
        .probe_cs(probe_cs), .port_cs(port_cs), .word_cycle(word_cycle), .rnw(rnw),
        .port_addr(port_addr), .bus_dout(bus_dout), .override_read(override_read),
        .reply(reply), .snd_wt(snd_wt), .snd_wa(snd_wa), .snd_wd(snd_wd),
        .inj_we(inj_we), .inj_addr(inj_addr), .inj_data(inj_data),
        .mem_rd(mem_rd), .mem_addr(mem_addr), .finished(finished), .mem_ack(mem_ack),
        .mem_data(mem_data), .dynamic_mode(live), .start(start), .stop(stop),
        .held(held), .level(level), .row(row));
    assign armed=hold || live;

    // Registered local reset, as in cps_slot_top.
    reg rst_p=1, rst_i=1;
    always @(posedge clk) begin rst_p<=reset || !live; rst_i<=rst_p; end
    // Rows: ADX, four rate codes, one 7,200-sample crossfade window.
    wire [1:0] code=row[123:122];
    wire [15:0] c1=code==1 ? 7334 : code==2 ? 7034 : code==3 ? 7200 : 7400;
    wire [15:0] c2=code==1 ? -3283 : code==2 ? -3020 : code==3 ? -3164 : -3343;
    reg [15:0] slot_rate=48000;
    always @(posedge clk) begin
        if(rst_i) slot_rate<=48000;
        else if(start) slot_rate<=code==1 ? 44100 : code==2 ? 32000 : code==3 ? 37800 : 48000;
    end
    wire [31:0] ls, le;
    cps_slot_position left_end(clk,row[87:64],ls);
    cps_slot_position right_end(clk,row[119:96],le);
    wire slot_playing;
    wire signed [15:0] left, right;
    cps_slot_player player(.rst(rst_i), .clk(clk), .cen_sample(cen_sample), .cen_frame(cen_frame),
        .start(start), .stop(stop), .osd_pause(pause || held),
        .trk_addr({4'd0,row[27:0]}), .trk_len({8'd0,row[55:32]}),
        .trk_loop_start({8'd0,row[87:64]}), .trk_loop_end({8'd0,row[119:96]}),
        .trk_loop_cnt(row[127:126]), .trk_stereo(!row[125]), .trk_codec(1'b0),
        .trk_gain(row[62:56]), .trk_c1(c1), .trk_c2(c2), .trig_gain(row[94:88]),
        .trk_window(16'd7200), .trk_xfade_en(row[124]),
        .trk_loop_start_smp(ls), .trk_loop_end_smp(le),
        .fade_law(2'd0), .fade_const1(32'd0), .fade_const2(32'd0), .fade_trig(1'b0),
        .fade_target(7'd0), .fade_arg(16'd0), .fade_loop_off(1'b0), .fade_stop_at0(1'b0),
        .restore_trig(1'b0), .ext_level_en(1'b1), .ext_level(level),
        .mem_rd(mem_rd), .mem_addr(mem_addr), .mem_data(mem_data), .mem_ack(mem_ack),
        .audio_l(left), .audio_r(right), .sample_vld(), .playing(slot_playing),
        .track_done(finished), .dbg_fst(), .dbg_end(), .dbg_fempty());

    assign gate=armed ? slot_gate : legacy_gate;
    assign playing=armed ? slot_playing : legacy_playing;
    assign rate=armed ? slot_rate : legacy_rate;
    assign audio_l=armed ? left : legacy_l;
    assign audio_r=armed ? right : legacy_r;
endmodule
