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

// CPS+ 2.0 soundtrack engine, shared by the CPS-1, CPS-1.5 and CPS-2 cores.
//
//   IOCTL 6 ─▶ cps_launch20 ──▶ cps_pack_disk ◀─▶ HPS disks 1..SLOTS
//                                  │  ▲ pages
//                                  ▼  │
//                             cps_pack_admit ─▶ cps_kind_table
//                                  │                 │
//   68000 writes ─▶ cps_contract ◀─┴─────────────────┘ ─▶ gate, injection
//   FF0000/680000 ─▶ cps_audio1x ◀─▶ cps_contract
//                         cps_contract start/stop ─▶ feed ─▶ cache + player
//
// The engine knows no game. Everything per game comes from the launcher
// and the packs (CONTRACT_2_0.md). The core supplies its family's bus taps.
module cps_engine20 #(
    parameter integer SLOTS=6, BOOT_LIMIT=192000000, READ_LIMIT=768000000,
    // Launcher families this core serves: bit 1 CPS-1, bit 2 CPS-1.5, bit 3 CPS-2.
    parameter [3:0] FAMILIES=4'b1000
)(
    input wire clk, powerup, game_reset, native_ready, paused, frame,
    // Downloads: the board (IOCTL 0) and the launcher (IOCTL 6).
    input wire rom_wr, input wire [26:0] rom_addr, input wire [7:0] rom_data,
    input wire catalog, cat_wr, input wire [26:0] cat_addr, input wire [7:0] cat_data,
    // HPS disks.
    input wire [SLOTS:1] mounted, input wire [63:0] size,
    input wire [SLOTS:1] ack, input wire sd_wr, input wire [13:0] sd_addr, input wire [7:0] sd_data,
    output wire [SLOTS:1] rd, output wire [31:0] lba, output wire [5:0] blocks,
    // OSD: a pressed soundtrack button (0 = Original).
    input wire osd_select, input wire [2:0] osd_key,
    input wire [3:0] saved_key,       // {saved, key} Main kept for this game (D12)
    output wire hold, live, output wire [SLOTS:1] present, output wire [2:0] fill, output wire [2:0] effective,
    output wire [1:0] family, output wire [23:0] mailbox_base,
    // 68000 byte writes to the sound area (a level for the whole access).
    input wire game_wr, input wire [23:0] game_addr, input wire [7:0] game_data,
    output wire gate, output wire [7:0] z80_latch,
    // Sound CPU writes into the mailbox record, and injection.
    input wire sound_wr, input wire [4:0] sound_offset, input wire [7:0] sound_data,
    output wire inj_we, output wire [4:0] inj_offset, output wire [7:0] inj_data,
    // Audio 1.x on the 68000 bus (one decoded access, held across waits).
    input wire probe_cs, port_cs, word_cycle, rnw, input wire [4:1] port_addr,
    input wire [15:0] bus_dout, output wire override_read, output wire [15:0] reply,
    // Cache.
    output reg prepare, commit, flush, output reg [2:0] target, output reg [127:0] row,
    input wire primed,
    input wire request, input wire [2:0] bank, input wire [13:0] page,
    output wire accept, done, failed, store, output wire [10:0] word_addr, output wire [63:0] word_data,
    // Player.
    output reg start, stop, output wire held, output wire [5:0] level, input wire finished,
    // The first reason a launcher or slot is out, for the OSD: who is 0
    // (nothing to report), 1-SLOTS (that slot) or 7 (the launcher), with its
    // rule. A launcher for another family reports rule 0.
    output reg [2:0] status_who, output reg [6:0] status_rule
);
    // ----------------------------------------------------------- launcher
    wire launched, auto_launch;
    wire [6:0] reject;
    wire [5:0] companions;
    wire [2:0] count;
    wire [95:0] ids;
    wire [15:0] space_id;
    wire [127:0] set_name;
    wire fresh=rom_wr && rom_addr==0;
    reg downloading;
    always @(posedge clk) downloading<=catalog;
    wire relaunch=fresh || (catalog && !downloading);
    cps_launch20 u_launch(.clk(clk), .reset(powerup), .rom_wr(rom_wr), .rom_addr(rom_addr),
        .rom_data(rom_data), .catalog(catalog), .cat_wr(cat_wr), .cat_addr(cat_addr),
        .cat_data(cat_data), .armed(launched), .reject(reject), .family(family), .count(count),
        .auto_launch(auto_launch), .ids(ids), .companions(companions), .space_id(space_id),
        .mailbox_base(mailbox_base), .set_name(set_name), .fill(fill));
    // A launcher for another board family is ignored: the core stays stock.
    wire armed=launched && FAMILIES[family];
    reg [SLOTS:1] wanted;
    integer s;
    always @* for(s=1;s<=SLOTS;s=s+1) wanted[s]=s<=count && ids[(s-1)*16+:16]!=0;

    // ------------------------------------------------- disk and admission
    wire adm_start, disk_large, want, page_begin, beat_admit, page_end, adm_done;
    wire [2:0] adm_slot, d_slot, d_page;
    wire [27:0] disk_size, d_size;
    wire [3:0] want_page, d_first, d_end;
    wire [6:0] adm_rule;
    wire [31:0] d_page_crc;
    wire booted;
    wire [SLOTS:1] admitted;
    wire [SLOTS*13-1:0] rows_all;
    wire [SLOTS*2-1:0] replay_all;
    wire [SLOTS*16-1:0] stop_all;
    wire [SLOTS*6-1:0] verbs_all;
    wire [SLOTS*7-1:0] why_all;
    wire row_fail, row_ready, fail_wr, stuck;
    wire [127:0] row_raw;
    wire [12:0] row_got;
    wire [2:0] row_got_slot;
    wire [2:0] fail_slot;
    reg row_req;
    reg [2:0] row_slot;
    reg [12:0] row_cmd;
    cps_pack_disk #(.SLOTS(SLOTS),.BOOT_LIMIT(BOOT_LIMIT),.READ_LIMIT(READ_LIMIT)) u_disk(
        .clk(clk), .powerup(powerup), .relaunch(relaunch), .soft_reset(game_reset),
        .host_busy(rom_wr || catalog), .armed(armed), .wanted(wanted),
        .native_ready(native_ready), .mounted(mounted), .size(size), .ack(ack), .wr(sd_wr),
        .addr(sd_addr), .data(sd_data), .rd(rd), .lba(lba), .blocks(blocks), .hold(hold),
        .booted(booted), .admitted(admitted), .adm_start(adm_start), .adm_slot(adm_slot),
        .disk_size(disk_size), .disk_large(disk_large), .want(want), .want_page(want_page),
        .page_begin(page_begin), .beat_admit(beat_admit), .page_end(page_end),
        .adm_done(adm_done), .adm_rule(adm_rule), .d_slot(d_slot), .d_page(d_page),
        .d_first(d_first), .d_end(d_end), .d_size(d_size), .d_page_crc(d_page_crc),
        .rows_all(rows_all), .row_req(row_req), .row_slot(row_slot), .row_cmd(row_cmd),
        .row_ready(row_ready), .row_fail(row_fail), .row(row_raw), .row_got(row_got), .row_got_slot(row_got_slot),
        .request(request),
        .bank(bank), .page(page), .accept(accept), .done(done), .failed(failed),
        .store(store), .word_addr(word_addr), .word_data(word_data),
        .fail_wr(fail_wr), .fail_slot(fail_slot), .why_all(why_all), .stuck_out(stuck));

    // OSD status. A launcher result counts once a launcher arrives after
    // the board it was checked against.
    reg judged;
    integer w;
    always @(posedge clk) begin
        if(powerup || fresh) judged<=0;
        else if(downloading && !catalog) judged<=1;
        status_who<=0; status_rule<=0;
        if(judged) begin
            if(reject!=0 || !FAMILIES[family]) begin
                status_who<=7; status_rule<=reject;
            end else for(w=SLOTS;w>=1;w=w-1) if(why_all[(w-1)*7+:7]!=0) begin
                status_who<=w[2:0]; status_rule<=why_all[(w-1)*7+:7];
            end
        end
    end

    wire kt_we;
    wire [2:0] kt_slot, kt_data;
    wire [12:0] kt_row;
    wire [2:0] c_slot;
    wire [4:0] c_idx;
    wire [23:0] c_entry;
    wire have_host, h_native, d_xfade;
    wire [4:0] h_cmd_hi, h_cmd_lo, h_arg_hi, h_arg_lo, h_arg_byte, h_hs;
    wire [7:0] h_pending, h_ready, h_idle, h_block, h_dialect;
    wire [2:0] h_law;
    wire [31:0] h_c1, h_c2;
    wire [15:0] h_control;
    wire [3:0] h_frames;
    wire [12:0] h_hold;
    wire [1:0] h_replay;
    cps_pack_admit #(.SLOTS(SLOTS)) u_admit(.clk(clk), .reset(powerup || relaunch),
        .family(family), .set_name(set_name), .space_id(space_id), .mailbox_base(mailbox_base),
        .start(adm_start), .slot(adm_slot), .slot_id(ids[(adm_slot-1)*16+:16]),
        .companion(companions[adm_slot-1]), .supplement(adm_slot==fill), .disk_size(disk_size), .disk_large(disk_large),
        .want(want), .want_page(want_page), .page_begin(page_begin), .beat(beat_admit),
        .addr(sd_addr), .data(sd_data), .page_end(page_end), .done(adm_done), .rule(adm_rule),
        .kt_we(kt_we), .kt_slot(kt_slot), .kt_row(kt_row), .kt_data(kt_data),
        .rows_all(rows_all), .replay_all(replay_all), .stop_all(stop_all), .verbs_all(verbs_all),
        .c_slot(c_slot), .c_idx(c_idx), .c_entry(c_entry), .d_slot(d_slot), .d_page(d_page),
        .d_first(d_first), .d_end(d_end), .d_size(d_size), .d_xfade(d_xfade),
        .d_page_crc(d_page_crc), .have_host(have_host), .h_cmd_hi(h_cmd_hi), .h_cmd_lo(h_cmd_lo),
        .h_arg_hi(h_arg_hi), .h_arg_lo(h_arg_lo), .h_arg_byte(h_arg_byte), .h_hs(h_hs),
        .h_pending(h_pending), .h_ready(h_ready), .h_law(h_law), .h_c1(h_c1), .h_c2(h_c2),
        .h_control(h_control), .h_idle(h_idle), .h_block(h_block), .h_frames(h_frames),
        .h_hold(h_hold), .h_native(h_native), .h_dialect(h_dialect), .h_replay(h_replay));

    wire [12:0] a_row, b_row;
    wire [SLOTS*3-1:0] a_kinds, b_kinds;
    cps_kind_table #(.SLOTS(SLOTS)) u_kinds(.clk(clk), .we(kt_we), .wslot(kt_slot), .wrow(kt_row),
        .wdata(kt_data), .a_row(a_row), .a_kinds(a_kinds), .b_row(b_row), .b_kinds(b_kinds));

    // ------------------------------------------------------- controller
    // One event per 68000 write; the gate covers the whole access.
    reg game_wr_l, gate_l;
    wire game_ev=game_wr && !game_wr_l;
    wire gate_ev;
    always @(posedge clk) begin
        game_wr_l<=game_wr;
        gate_l<=game_ev ? gate_ev : gate_l && game_wr;
    end
    assign gate=live && (game_ev ? gate_ev : gate_l && game_wr);
    assign live=armed && booted;

    wire sel_game, query_wr;
    wire [15:0] sel_game_key, query_cue, seq, pub_pending, q_cue;
    wire [3:0] pub_caps;
    wire [6:0] pub_avail;
    wire [2:0] pub_active, play_slot;
    wire [4:0] pub_status;
    wire [1:0] q_result, pending;
    wire [SLOTS:1] slot_failed;
    wire c_start, c_stop, playing, fading, busy, c_cont;
    wire [15:0] play_cmd, c_cmd;
    wire [2:0] c_slot_st;
    reg cont_done, cont_same;
    reg [2:0] want_slot;             // the row of the latest start (feed below)
    reg [12:0] want_cmd;
    reg ended;
    assign present=admitted & ~slot_failed;
    cps_contract #(.SLOTS(SLOTS)) u_contract(.clk(clk), .reset(game_reset || !live), .machine(game_reset && live),
        .ready(live), .family(family), .auto_launch(auto_launch), .count(count),
        .companions(companions), .fill(fill), .mailbox_base(mailbox_base), .admitted(admitted),
        .have_host(have_host), .h_cmd_hi(h_cmd_hi), .h_cmd_lo(h_cmd_lo), .h_arg_hi(h_arg_hi),
        .h_arg_lo(h_arg_lo), .h_arg_byte(h_arg_byte), .h_hs(h_hs), .h_pending(h_pending),
        .h_ready(h_ready), .h_law(h_law), .h_c1(h_c1), .h_c2(h_c2), .h_control(h_control),
        .h_idle(h_idle), .h_block(h_block), .h_frames(h_frames), .h_replay(h_replay),
        .h_hold(h_hold), .rows_all(rows_all), .replay_all(replay_all), .stop_all(stop_all),
        .verbs_all(verbs_all), .c_slot(c_slot), .c_idx(c_idx), .c_entry(c_entry),
        .a_row(a_row), .a_kinds(a_kinds), .b_row(b_row), .b_kinds(b_kinds),
        .game_wr(game_ev && live), .game_addr(game_addr), .game_data(game_data), .gate(gate_ev),
        .z80_latch(z80_latch), .sound_wr(sound_wr && live), .sound_offset(sound_offset),
        .sound_data(sound_data), .inj_we(inj_we), .inj_offset(inj_offset), .inj_data(inj_data),
        .frame(frame), .pause(paused), .fail_wr(fail_wr), .fail_slot(fail_slot), .ended(ended),
        // A page is known bad only once it has been read: that arrives as fail_wr (R1, X17).
        .sel_host(osd_select), .sel_host_key({13'd0,osd_key}), .boot_key(saved_key), .sel_game(sel_game),
        .sel_game_key(sel_game_key), .query_wr(query_wr), .query_cue(query_cue),
        .seq(seq), .pub_caps(pub_caps), .pub_avail(pub_avail), .pub_active(pub_active),
        .pub_pending(pub_pending), .pub_status(pub_status), .q_cue(q_cue), .q_result(q_result),
        .start(c_start), .stop(c_stop), .playing(playing), .play_slot(play_slot),
        .start_slot(c_slot_st), .start_cmd(c_cmd), .start_cont(c_cont),
        .cont_done(cont_done), .cont_same(cont_same), .cont_slot(want_slot), .cont_cmd(want_cmd),
        .play_cmd(play_cmd), .held(held), .fading(fading), .level(level), .failed(slot_failed),
        .effective(effective), .pending(pending), .busy(busy));

    // ----------------------------------------------------------- device
    reg taken, held_hit;
    reg [15:0] held_reply;
    wire access=probe_cs || port_cs;
    wire first=access && !taken;
    wire probe_hit;
    wire [15:0] probe_dout, port_dout;
    wire online;
    cps_audio1x u_device(.clk(clk), .reset(game_reset || !live), .ready(live && !game_reset),
        .space_id(space_id), .probe_cs(first && probe_cs), .probe_we(!rnw),
        .probe_word(word_cycle), .probe_din(bus_dout), .probe_hit(probe_hit),
        .probe_dout(probe_dout), .port_cs(first && port_cs), .port_we(!rnw),
        .port_word(word_cycle), .port_addr({port_addr,1'b0}), .port_din(bus_dout),
        .port_dout(port_dout), .online(online), .sel_game(sel_game), .sel_key(sel_game_key),
        .query_wr(query_wr), .query_cue(query_cue), .seq(seq), .pub_caps(pub_caps),
        .pub_avail(pub_avail), .pub_active(pub_active), .pub_pending(pub_pending),
        .pub_status(pub_status), .q_cue(q_cue), .q_result(q_result));
    wire hit_now=port_cs ? live : probe_hit;
    wire [15:0] reply_now=port_cs ? port_dout : probe_dout;
    always @(posedge clk) begin
        taken<=access;
        if(first) begin held_hit<=hit_now; held_reply<=reply_now; end
    end
    assign override_read=rnw && (first ? hit_now : access && held_hit);
    assign reply=first ? reply_now : held_reply;

    // ------------------------------------------------------------- feed
    // A start fetches its row, fills the incoming cache lane and commits
    // once primed. The previous recording keeps playing until then.
    //
    // X19: a start sent with c_cont continues when its row's audio offset
    // is the last started row's, in the same slot, and that recording is
    // still filling or playing and has not finished. Then the fill or the
    // playback goes on untouched. The answer goes back to the controller
    // (cont_done) either way. A start while an ordinary start's row is
    // still being fetched cannot be compared: it starts.
    localparam [1:0] F_IDLE=0, F_FETCH=1, F_FILL=2, F_PLAY=3;
    reg [1:0] fs, prev_fs;
    reg cont_q, old_done, last_ok;
    reg [2:0] last_slot;
    reg [31:0] last_off;
    wire same_row=last_ok && want_slot==last_slot && row_raw[31:0]==last_off &&
        (prev_fs==F_FILL || (prev_fs==F_PLAY && !old_done));
    // Only the row of the latest start counts; the disk can still be
    // fetching an older one.
    wire mine=row_got==want_cmd && row_got_slot==want_slot;
    // Compact row (CONTRACT_2_0.md §3) to the player's row layout.
    wire [7:0] rflags=row_raw[127:120];
    wire [127:0] player_row={rflags[7:6], rflags[5], rflags[4], rflags[3:2], 2'd0,
        row_raw[119:96], 1'b0, row_raw[94:88], row_raw[87:64], 1'b0, row_raw[62:56],
        row_raw[55:32], 3'd0, 1'b0, row_raw[27:0]};
    always @(posedge clk) begin
        prepare<=0; commit<=0; flush<=0; start<=0; stop<=0; row_req<=0; cont_done<=0;
        if(game_reset || !live) begin
            fs<=F_IDLE; ended<=0; target<=0; cont_q<=0; last_ok<=0;
            if(fs!=F_IDLE) begin stop<=1; flush<=1; end
        end else begin
            if(finished && fs==F_PLAY) ended<=1;
            // X19: the playing recording can still finish while a row is fetched.
            if(finished && fs==F_FETCH && cont_q && prev_fs==F_PLAY) old_done<=1;
            if(c_stop) begin
                stop<=1; flush<=1; fs<=F_IDLE; ended<=0; cont_q<=0; last_ok<=0;
            end
            if(c_start) begin
                row_req<=1; row_slot<=c_slot_st; row_cmd<=c_cmd[12:0];
                want_slot<=c_slot_st; want_cmd<=c_cmd[12:0]; ended<=0;
                cont_q<=c_cont;
                // What a continue resumes: the recording filling or playing,
                // kept across a chain of continuable starts.
                if(fs==F_FILL || fs==F_PLAY) begin prev_fs<=fs; old_done<=0; end
                else if(!(fs==F_FETCH && cont_q)) prev_fs<=F_IDLE;
                // A fill still running for an older start is dropped, unless
                // this start may continue it.
                if(fs==F_FILL && !c_cont) begin prepare<=1; target<=0; end
                fs<=F_FETCH;
            end else case(fs)
                F_FETCH: if(row_ready && mine) begin
                    if(cont_q) begin cont_done<=1; cont_same<=same_row; cont_q<=0; end
                    if(cont_q && same_row) fs<=prev_fs;
                    else begin
                        row<=player_row; target<=want_slot; prepare<=1; fs<=F_FILL;
                        last_ok<=1; last_slot<=want_slot; last_off<=row_raw[31:0];
                    end
                end else if(row_fail && mine) begin
                    // fail_wr reports the slot; the controller switches (X17).
                    if(cont_q) begin cont_done<=1; cont_same<=0; cont_q<=0; end
                    fs<=F_IDLE; last_ok<=0;
                end
                F_FILL: if(!prepare && primed) begin
                    commit<=1; start<=1; fs<=F_PLAY;
                end
                default: ;
            endcase
        end
    end
endmodule
