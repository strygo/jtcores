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

// CPS+ 2.0 soundtrack slots, shared by every family: the engine on the HPS
// disks, the mailbox taps, the page cache and the OSD page. 96 MHz.
// Every core serves six slots: CPS-2 and CPS-1.5 through the QSound
// mailbox, CPS-1 through the byte latch (z80_latch).
// Host pins are packed only across the generic JTFRAME game boundary
// (jtframe_mister slices the same layout):
//   rx = {catalog, cat_wr, cat_addr, cat_data, mounted, size, ack, sd_wr,
//         sd_addr, sd_data, saved_key[3:0], osd[SLOTS:0]}
//   tx = {status_rule[6:0], status_who[2:0], !any, rd, lba, blocks,
//         effective, ~offered}
module cps_slot_unit #(
    parameter integer SLOTS=6, BOOT_LIMIT=192000000, READ_LIMIT=768000000,
    // Launcher families this core serves: bit 1 CPS-1, bit 2 CPS-1.5, bit 3 CPS-2.
    parameter [3:0] FAMILIES=4'b1000,
    parameter integer RXW=2+27+8+SLOTS+64+SLOTS+1+14+8+4+SLOTS+1,
    parameter integer TXW=10+1+SLOTS+32+6+3+SLOTS
)(
    input wire clk, game_reset, native_ready, paused, frame,
    input wire [RXW-1:0] rx, output wire [TXW-1:0] tx,
    input wire rom_wr, input wire [26:0] rom_addr, input wire [7:0] rom_data,
    // 68000: the mailbox or latch byte writes (a level for the whole access).
    input wire game_wr, input wire [23:0] game_addr, input wire [7:0] game_data,
    output wire hold, gate, output wire [7:0] z80_latch,
    // Audio 1.x device (cps_audio_decode).
    input wire probe_cs, port_cs, word_cycle, rnw, input wire [4:1] port_addr,
    input wire [15:0] bus_dout, output wire override_read, output wire [15:0] reply,
    // QSound sound CPU RAM (jtcps15_sound): its writes, and the injection port.
    input wire snd_wt, input wire [12:0] snd_wa, input wire [7:0] snd_wd,
    output wire inj_we, output wire [12:0] inj_addr, output wire [7:0] inj_data,
    // Player.
    input wire mem_rd, input wire [28:0] mem_addr, input wire finished,
    output wire mem_ack, output wire [63:0] mem_data,
    output wire dynamic_mode, start, stop, held, output wire [5:0] level,
    output wire [127:0] row
);
    wire catalog, cat_wr, sd_wr;
    wire [26:0] cat_addr;
    wire [7:0] cat_data, sd_data;
    wire [SLOTS:1] mounted, ack, rd, present;
    wire [63:0] size;
    wire [13:0] sd_addr;
    wire [SLOTS:0] osd;
    wire [31:0] lba;
    wire [5:0] blocks;
    // The host bus, registered once at the unit's edge.
    reg [RXW-1:0] rx_q=0;
    always @(posedge clk) rx_q<=rx;
    wire [3:0] saved_key;
    assign {catalog,cat_wr,cat_addr,cat_data,mounted,size,ack,sd_wr,sd_addr,sd_data,saved_key,osd}=rx_q;
    // Power-up pulse: the first cycles after configuration.
    reg [1:0] age=0;
    wire powerup=!age[1];
    reg [SLOTS:0] last_osd=0;
    always @(posedge clk) begin if(powerup) age<=age+2'd1; last_osd<=osd; end

    // OSD: Original and the slots. The lowest new press wins.
    wire [SLOTS:0] pressed=osd & ~last_osd;
    reg [2:0] osd_key;
    integer b;
    always @* begin
        osd_key=0;
        for(b=SLOTS;b>=0;b=b-1) if(pressed[b]) osd_key=b[2:0];
    end
    wire [2:0] effective, status_who;
    wire [6:0] status_rule;
    // Menu mask: absent slots and the supplement (set hides), the active key
    // for the "*" entry and the page rows (hidden while no slot is offered).
    wire [2:0] fill;
    reg [SLOTS:1] offered;
    integer o;
    always @* for(o=1;o<=SLOTS;o=o+1) offered[o]=present[o] && o!=fill;
    assign tx={status_rule,status_who,!(|offered),rd,lba,blocks,effective,~offered};

    // QSound: the sound CPU's writes inside the mailbox, and injections.
    wire [1:0] family;
    wire [23:0] mailbox_base;
    wire [12:0] box=mailbox_base[13:1];
    reg snd_l=0;
    always @(posedge clk) snd_l<=snd_wt;
    wire [12:0] snd_rel=snd_wa-box;
    wire sound_wr=snd_wt!=snd_l && snd_rel<13'd16;
    wire [4:0] inj_offset;
    assign inj_addr=box+{9'd0,inj_offset[4:1]};

    wire prepare, commit, flush, primed, request, accept, done, failed, store;
    wire [2:0] target, bank;
    wire [13:0] page;
    wire [10:0] word_addr;
    wire [63:0] word_data;
    cps_engine20 #(.SLOTS(SLOTS),.BOOT_LIMIT(BOOT_LIMIT),.READ_LIMIT(READ_LIMIT),
        .FAMILIES(FAMILIES)) engine(
        .clk(clk), .powerup(powerup), .game_reset(game_reset), .native_ready(native_ready),
        .paused(paused), .frame(frame), .rom_wr(rom_wr), .rom_addr(rom_addr), .rom_data(rom_data),
        .catalog(catalog), .cat_wr(cat_wr), .cat_addr(cat_addr), .cat_data(cat_data),
        .mounted(mounted), .size(size), .ack(ack), .sd_wr(sd_wr), .sd_addr(sd_addr),
        .sd_data(sd_data), .rd(rd), .lba(lba), .blocks(blocks),
        .osd_select(|pressed), .osd_key(osd_key), .saved_key(saved_key), .hold(hold), .live(dynamic_mode),
        .present(present), .fill(fill), .effective(effective), .family(family), .mailbox_base(mailbox_base),
        .game_wr(game_wr), .game_addr(game_addr), .game_data(game_data),
        .gate(gate), .z80_latch(z80_latch),
        .sound_wr(sound_wr), .sound_offset({snd_rel[3:0],1'b1}), .sound_data(snd_wd),
        .inj_we(inj_we), .inj_offset(inj_offset), .inj_data(inj_data),
        .probe_cs(probe_cs), .port_cs(port_cs), .word_cycle(word_cycle), .rnw(rnw),
        .port_addr(port_addr), .bus_dout(bus_dout), .override_read(override_read), .reply(reply),
        .prepare(prepare), .commit(commit), .flush(flush), .target(target), .row(row),
        .primed(primed), .request(request), .bank(bank), .page(page), .accept(accept),
        .done(done), .failed(failed), .store(store), .word_addr(word_addr), .word_data(word_data),
        .start(start), .stop(stop), .held(held), .level(level), .finished(finished),
        .status_who(status_who), .status_rule(status_rule));

    // Crossfade tail bytes of the 7,200-sample stereo window. Admission
    // (P9) refuses a crossfade on a mono row, so there is no mono tail.
    wire [15:0] tail_bytes=16'd8100;
    cps_slot_cache #(.BANK_BITS(3)) cache(.clk(clk), .reset(game_reset || !dynamic_mode),
        .flush(flush), .prepare(prepare), .commit(commit), .target(target),
        .xfade_bytes(tail_bytes), .row({row[127:32],4'd0,row[27:0]}), .primed(primed),
        .mem_rd(mem_rd), .mem_addr(mem_addr), .mem_ack(mem_ack), .mem_data(mem_data),
        .request(request), .bank(bank), .page(page), .accept(accept), .done(done),
        .failed(failed), .store(store), .word_addr(word_addr), .word_data(word_data));
endmodule
