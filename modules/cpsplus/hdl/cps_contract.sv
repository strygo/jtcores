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

// CPS+ 2.0 playback, switching and the Audio 1.x state
// (cpsplus/pack/contract_play.py: Host, and the Device's frame and queries).
//
// Bus side, every clock: the QSound mailbox shadow, the game's record, the
// commit snapshot and the handshake gate. The gate is the only
// combinational decision: the applied slot's row kind for the staged
// command, read ahead of the handshake write.
//
// Everything else runs one event at a time in the sequencer below, whose
// states follow the model's procedures (command, control, fades, switch,
// injection, frames). A recording ends when the player reports it (ended)
// and is stopped at the next frame, as the model counts it.
//
// R1: a host knows a page is bad only once it has read it. Every failed
// read, the first one at a track's start included, arrives as fail_wr and
// acts as a switch to Original (X17).
//
// X19, same track: only the player's row fetch knows a row's audio offset.
// A command's start that could continue the playing recording (same slot,
// not fading, not at a held fade level, not ended) is sent with start_cont and changes nothing here
// until the feed answers: the same audio continues and nothing changes
// (the cue to replay stays), or a different one starts and the start and
// its cue are applied then.
//
// Supplement (cpsplus/SUPPLEMENT_CONTRACT.md): fill is the slot of a hidden
// pack that plays the commands the applied slot leaves or releases, also on
// Original. S_LOOK3 resolves the two slots' kinds into r_slot and r_kind; the
// gate and the byte latch do the same on port B. With fill 0 nothing changes.
module cps_contract #(parameter integer SLOTS=6)(
    input wire clk, reset,
    input wire machine,                // with reset: a machine reset (X18), not a relaunch
    // MiSTer start choice (D12): {saved, key} as Main kept them for this
    // game (status[74:71]). A key is saved when the flag or the key is set;
    // a saved Original needs the flag.
    input wire [3:0] boot_key,
    input wire ready,                  // launcher checked and every slot admitted
    // Launcher.
    input wire [1:0] family, input wire auto_launch, input wire [2:0] count,
    input wire [5:0] companions, input wire [2:0] fill, input wire [23:0] mailbox_base,
    // Admission.
    input wire [SLOTS:1] admitted, input wire have_host,
    input wire [4:0] h_cmd_hi, h_cmd_lo, h_arg_hi, h_arg_lo, h_arg_byte, h_hs,
    input wire [7:0] h_pending, h_ready, input wire [2:0] h_law,
    input wire [31:0] h_c1, h_c2, input wire [15:0] h_control,
    input wire [7:0] h_idle, h_block, input wire [3:0] h_frames, input wire [1:0] h_replay,
    input wire [12:0] h_hold,
    input wire [SLOTS*13-1:0] rows_all, input wire [SLOTS*2-1:0] replay_all,
    input wire [SLOTS*16-1:0] stop_all, input wire [SLOTS*6-1:0] verbs_all,
    output wire [2:0] c_slot, output wire [4:0] c_idx, input wire [23:0] c_entry,
    output wire [12:0] a_row, input wire [SLOTS*3-1:0] a_kinds,
    output wire [12:0] b_row, input wire [SLOTS*3-1:0] b_kinds,
    // 68000 byte writes: QSound mailbox and hold byte, or the CPS-1 latch.
    input wire game_wr, input wire [23:0] game_addr, input wire [7:0] game_data,
    output wire gate,                  // keep this write from the sound CPU
    output wire [7:0] z80_latch,       // CPS-1: the byte the sound CPU reads
    // Sound CPU writes into the mailbox window (QSound).
    input wire sound_wr, input wire [4:0] sound_offset, input wire [7:0] sound_data,
    output reg inj_we, output reg [4:0] inj_offset, output reg [7:0] inj_data,
    // Host events.
    input wire frame, input wire pause, input wire fail_wr, input wire [2:0] fail_slot,
    input wire ended,                  // the playing recording has run out
    // Audio 1.x: selections, queries and the published snapshot.
    input wire sel_host, input wire [15:0] sel_host_key,
    input wire sel_game, input wire [15:0] sel_game_key,
    input wire query_wr, input wire [15:0] query_cue,
    output reg [15:0] seq, output reg [3:0] pub_caps, output reg [6:0] pub_avail,
    output reg [2:0] pub_active, output reg [15:0] pub_pending, output reg [4:0] pub_status,
    output reg [15:0] q_cue, output reg [1:0] q_result,
    // Player.
    output reg start, stop, output reg playing, output reg [2:0] play_slot,
    // The row a start asks for, and X19: continue if its audio is playing.
    output reg [2:0] start_slot, output reg [15:0] start_cmd, output reg start_cont,
    input wire cont_done, cont_same, input wire [2:0] cont_slot, input wire [12:0] cont_cmd,
    output reg [15:0] play_cmd, output reg held, fading, output reg [5:0] level,
    output reg [SLOTS:1] failed, output wire [2:0] effective, output reg [1:0] pending,
    output wire busy
);
`include "cps_rules.svh"
    localparam CPS1=1;
    localparam [1:0] PEND_NONE=0, PEND_REPLAY=1, PEND_STOP=2;
    localparam [7:0] V_STOP=2, V_FADE_OUT=3, V_FADE_KEEP=4, V_RESTORE=5, V_MASTER=6,
                     V_RESUME=7, V_HOLD=15;
    localparam [2:0] K_LEAVE=3'b000, K_RELEASE=3'b001, K_BLOCK=3'b010, K_STOP=3'b011;
    localparam [2:0] W_RELEASE=0, W_STOP=1, W_CONTROL=2, W_FADED=3, W_SWITCH=4, W_END=5, W_FAILED=6;
    localparam [5:0] UNITY=32;
    wire byte_latch=family==CPS1;
    wire [23:0] home=family==2 ? 24'hf18000 : 24'h618000;
    reg started;
    wire live=started && have_host;

    // --------------------------------------------------------- slots
    function automatic [12:0] rows_of(input [2:0] s); rows_of=s==0 ? 13'd0 : rows_all[(s-1)*13+:13]; endfunction
    function automatic [15:0] stop_of(input [2:0] s); stop_of=stop_all[(s-1)*16+:16]; endfunction
    function automatic [1:0] replay_of(input [2:0] s); replay_of=replay_all[(s-1)*2+:2]; endfunction
    function automatic [5:0] verbs_of(input [2:0] s); verbs_of=verbs_all[(s-1)*6+:6]; endfunction
    reg [4:0] selected, applied;
    // X12: a recording that a fade-deferred switch left playing in a slot
    // that is no longer the effective one.
    // The supplement's recording is always such a one.
    wire left=playing && play_slot!=effective && (`CPS_ON(R_X12) || play_slot==fill);
    assign effective=applied!=0 && applied<=SLOTS && admitted[applied[2:0]] && !failed[applied[2:0]] ?
        applied[2:0] : 3'd0;
    wire [SLOTS:1] healthy=admitted & ~failed;
    // The healthy supplement's slot, 0 = none. Settles a clock after a failure.
    reg [2:0] fslot=0;
    always @(posedge clk) fslot<=fill!=0 && fill<=SLOTS && healthy[fill] ? fill : 3'd0;

    // Kinds of the looked-up command in every slot (rows beyond the count leave).
    reg [15:0] look_cmd;
    assign a_row=look_cmd[12:0];
    reg [2:0] lk[0:SLOTS], lk_q[0:SLOTS];
    reg is_song, is_song_q;
    integer i;
    always @* begin
        lk[0]=K_LEAVE; is_song=0;
        for(i=1;i<=SLOTS;i=i+1) begin
            lk[i]=look_cmd<{3'd0,rows_of(i[2:0])} ? a_kinds[(i-1)*3+:3] : K_LEAVE;
            if(healthy[i] && (lk[i][2] || lk[i]==K_RELEASE)) is_song=1;
        end
    end

    // ------------------------------------------- mailbox shadow and record
    reg [7:0] shadow[0:31];
    reg [4:0] rec_ord[0:30], cmt_ord[0:30], cue_ord[0:30];
    reg [7:0] rec_val[0:31], cmt_val[0:31], cue_val[0:31];
    reg [31:0] rec_has, cmt_has;
    reg [4:0] rec_n, cmt_n, cue_n;
    // Bus side, timed for the 68000 bus: the addresses are fixed once the
    // launcher is read, so they are registered; only the address match and
    // the handshake compare stay in the write's own clock.
    reg [23:0] mbase, lat_addr, hold_addr;
    always @(posedge clk) begin
        mbase<=mailbox_base;
        lat_addr<=mailbox_base+24'd1;
        hold_addr<=home+{11'd0,h_hold};
    end
    wire [23:0] g_off=game_addr-mbase;
    wire g_hold=live && !byte_latch && game_wr && h_hold!=0 && game_addr==hold_addr;
    wire g_box=live && !byte_latch && game_wr && g_off<24'd32 && !g_hold;
    wire g_commit=g_box && g_off[4:0]==h_hs && game_data==h_pending;
    wire g_latch=live && byte_latch && game_wr && game_addr==lat_addr;
    wire [15:0] staged={h_cmd_hi!=0 ? shadow[h_cmd_hi] : 8'd0,shadow[h_cmd_lo]};
    wire [2:0] gk=effective==0 ? K_LEAVE : b_kinds[(effective-1)*3+:3];
    wire [2:0] gf=fslot==0 ? K_LEAVE : b_kinds[(fslot-1)*3+:3];
    // C3: whether the resolved row blocks. The applied slot decides unless it
    // leaves or releases; then the supplement does when it plays.
    function automatic row_blocks(input in, input [2:0] kd, input fin, input [2:0] fkd);
        row_blocks=in && kd[2:1]!=0 ? kd[1] : fin && fkd[2] && fkd[1] && `CPS_ON(R_C3);
    endfunction
    // The gate's table half: the staged command's kind in the applied slot.
    // Everything it reads settles clocks before the handshake write (the
    // command bytes are written at least one 68000 bus cycle earlier), so it
    // is registered and the write's own clock only adds the address match.
    // Its inputs are registered in the clock the kind table reads the
    // staged command, so both arrive together a clock later.
    reg gate_arm=0;
    reg [2:0] eff_q=0;
    reg [15:0] staged_q=0;
    reg [12:0] rows_q=0, frows_q=0;
    reg [2:0] fslot_q=0;
    wire [2:0] gk_q=eff_q==0 ? K_LEAVE : b_kinds[(eff_q-1)*3+:3];
    wire [2:0] gf_q=fslot_q==0 ? K_LEAVE : b_kinds[(fslot_q-1)*3+:3];
    always @(posedge clk) begin
        eff_q<=effective; staged_q<=staged; rows_q<=rows_of(effective);
        fslot_q<=fslot; frows_q<=rows_of(fslot);
        gate_arm<=staged_q<h_control && `CPS_ON(R_X1) &&
            row_blocks(eff_q!=0 && staged_q<{3'd0,rows_q}, gk_q, staged_q<{3'd0,frows_q}, gf_q);
    end
    wire gate_table=g_commit && gate_arm;
    // A mailbox byte write lands a clock later (shadow, record), from
    // registers. The record keeps each offset once, in write order: the
    // offset's earlier entry is removed and the offset appended (X7).
    reg r_box=0, r_hs=0;
    reg [4:0] r_off;
    reg [7:0] r_data;
    reg [4:0] app_ord[0:30];
    reg [4:0] app_n;
    reg [30:0] r_match, r_before;
    reg found;
    always @* begin
        for(i=0;i<31;i=i+1) r_match[i]=i<rec_n && rec_ord[i]==r_off;
        // Entry i is at or after the removed one: each a single wide OR.
        for(i=0;i<31;i=i+1) r_before[i]=|(r_match & ((31'd2<<i)-31'd1));
        found=|r_match;
        app_n=rec_n-{4'd0,found};
        for(i=0;i<31;i=i+1)
            if(found ? i+1<rec_n : i<rec_n)
                app_ord[i]=r_before[i] && i<30 ? rec_ord[(i+1)%31] : rec_ord[i];
            else if(found ? i+1==rec_n : i==rec_n) app_ord[i]=r_off;
            else app_ord[i]=5'd0;
    end

    // Game events wait in order; the rest are flags.
    localparam [1:0] G_COMMIT=0, G_HOLD=1, G_LATCH=2;
    reg [1:0] gq_kind[0:7];
    reg [15:0] gq_data[0:7];
    reg gq_fwd[0:7];
    reg [2:0] gq_wr, gq_rd;
    reg [3:0] gq_n;
    // Port B: the QSound gate reads the staged command ahead of the
    // handshake write; a byte latch reads the head of the event queue, so
    // the latch decision below settles in S_LATCH0, before S_LATCH shows the byte.
    assign b_row=byte_latch ? {5'd0,gq_data[gq_rd][7:0]} : staged[12:0];
`ifdef SIMULATION
    // Mutations: gate a handshake only once the queue is empty (gate_wait),
    // or decide a latch byte only after its command has run (latch_late).
    reg gate_wait, latch_late;
    initial begin gate_wait=$test$plusargs("gate_wait"); latch_late=$test$plusargs("latch_late"); end
    assign gate=gate_table && !(gate_wait && gq_n!=0);
    // Queue observation for the benches: events dropped while full, depth.
    integer gq_drops=0;
    reg [3:0] gq_max=0;
    always @(posedge clk) begin
        if(g_push && gq_n>=8) gq_drops<=gq_drops+1;
        if(gq_n>gq_max) gq_max<=gq_n;
    end
`else
    assign gate=gate_table;
`endif
    reg f_sound, f_frame, f_pause, f_query, pause_seen;
    reg [SLOTS:1] f_fail;
    reg [15:0] f_cue;
    wire g_push=g_commit || g_hold || g_latch;

    // ------------------------------------------------------- host state
    reg paused, resume_due;
    reg cue_valid, cue_live, cue_blocked;
    reg [15:0] cue_cmd;
    reg [2:0] play_kind;
    reg [7:0] f_verb;
    reg [5:0] f_target, f_start;
    reg [31:0] f_left, f_total;
    reg [15:0] pend_stop;
    reg [2:0] pend_new;
    // X19: a start waiting for the feed's answer, and its cue.
    reg t_pend, t_cue_ok, t_cue_b, f_cont, f_same, st_cont;
    reg [2:0] t_slot, t_kind;
    reg [15:0] t_cmd;
    reg [4:0] t_cue_n, t_cue_ord[0:30];
    reg [7:0] t_cue_val[0:31];
    reg [7:0] latch, present_val, blocked_val;
    reg [3:0] present_n;
    reg present_on, blocked_on;
    assign z80_latch=present_on ? present_val :
        blocked_on && blocked_val==latch && `CPS_ON(R_X13) ? h_block : latch;
    wire idle=byte_latch ? latch==h_idle && !present_on : shadow[h_hs]==h_ready && rec_n==0;
    // Device.
    reg sreq_valid, sreq_host, failed_select, lost, pub_valid;
    // X18: a machine reset keeps the key a host menu shows as selected (the
    // host selection not yet applied, otherwise the selection) and selects
    // it again at the first frame. Failed slots and media lost clear.
    reg reset_l=1, keep_valid=0;
    reg [15:0] keep_key;
    reg [15:0] sreq_key;
    // D12. MiSTer start choice for a launcher that is not automatic: the
    // saved key when it is Original or an admitted slot, otherwise the
    // lowest admitted slot, otherwise Original.
    // C4: the supplement is never a choice.
    reg  [SLOTS:1] choice;
    integer    ck;
    always @* for(ck=1;ck<=SLOTS;ck=ck+1) choice[ck]=admitted[ck] && (ck!=fill || !`CPS_ON(R_C4));
    wire       saved_set=boot_key[3] || boot_key[2:0]!=0;
    wire       saved_ok=saved_set && (boot_key[2:0]==0 || (boot_key[2:0]<=SLOTS && choice[boot_key[2:0]]));
    reg  [2:0] first_key;
    integer    fk;
    always @* begin
        first_key=0;
        for(fk=SLOTS;fk>=1;fk=fk-1) if(choice[fk]) first_key=fk[2:0];
    end
    wire [2:0] start_key=saved_ok ? boot_key[2:0] : first_key;
    wire       keep_ok=!`CPS_ON(R_D12) || keep_key==0 || (keep_key<=SLOTS && admitted[keep_key[2:0]]);

    // ------------------------------------------------------- sequencer
    localparam [6:0]
        S_IDLE=0, S_INIT=1, S_COMMIT=2, S_COMMIT_END=3, S_LATCH=4, S_LATCH_END=5, S_HOLD=6,
        S_CMD=7, S_CMD_CTRL=8, S_CMD_ANY=9, S_CMD_ANY2=10, S_CMD_ROW=11, S_CMD_PLAYED=12,
        S_CMD_STOPPED=13, S_CFIND=14, S_CONTROL=15, S_SFADE=16, S_SFADE2=17, S_FINISH=18,
        S_STOP=19, S_START=20, S_SELECT=21, S_APPLY=22, S_APPLY2=23, S_SWITCH=24, S_SWITCH2=25,
        S_SWITCH_INJ=26, S_SWITCH_BLK=27, S_SWITCH3=28, S_TRY=29, S_INJ_REC=30, S_INJ_HS=31,
        S_INJ_STOP=32, S_TRY_START=33, S_TRY_START2=34, S_TRY_END=35, S_RESUMED=36,
        S_RESUMED2=37, S_RESUMED3=38, S_SETTLE=39, S_FAIL=40, S_QUERY=41, S_QUERY2=42,
        S_FRAME=43, S_FRAME2=44, S_FRAME3=45, S_FRAME4=46, S_FRAME5=47, S_LEVEL=48,
        S_LEVEL2=49, S_PUBLISH=50, S_DIV=51, S_LOOK=52, S_LOOK2=53, S_PAUSE=54,
        S_SFADE3=55, S_SFADE4=56, S_SFADE5=57, S_SFADE6=58, S_LEVEL3=59, S_LEVEL4=60,
        S_CONT=61, S_LOOK3=62, S_LATCH0=63, S_FAIL2=64;
    reg [6:0] st;
    reg [6:0] stk[0:7];
    reg [2:0] sp;
`define CALL(s, r) begin stk[sp]<=r; sp<=sp+1'b1; st<=s; end
`define RET begin sp<=sp-1'b1; st<=stk[sp-1'b1]; end
`ifdef SIMULATION
`define EV(x) $display x
`else
`define EV(x)
`endif
    reg [15:0] c, ev_data;
    reg ev_fwd, fwd, cmd_byte;
    wire [15:0] lbyte={8'd0,ev_data[7:0]};
    wire latch_gate=lbyte<h_control && `CPS_ON(R_X1) &&
        row_blocks(effective!=0 && lbyte<{3'd0,rows_of(effective)}, gk, lbyte<{3'd0,rows_of(fslot)}, gf);
    reg latch_dec;                       // latch_gate, settled in S_LATCH0
`ifdef SIMULATION
    // Check: from the clock S_LATCH shows a command's byte until S_LATCH_END,
    // the sound CPU must not read it raw if the command ends up blocked.
    reg ldec, lwatch=0, z80_raw=0;
    wire raw_shown=!present_on && !(blocked_on && blocked_val==latch && `CPS_ON(R_X13)) &&
        latch==c[7:0];
    always @(posedge clk) begin
        if(st==S_LATCH) begin lwatch<=1; z80_raw<=0; end
        else if(lwatch && raw_shown) z80_raw<=1;
        if(st==S_LATCH_END) lwatch<=0;
    end
`endif
    // The slot a lookup asks for, and the slot and kind that decide (S_LOOK3).
    reg [2:0] lslot, r_slot, r_kind;
    // C9: the supplement is on one side of this command's change of slots.
    wire layered=fill!=0 && (play_slot==fill || r_slot==fill);
    // C6: the failed slot owns the recording, though another one is applied.
    wire owns=fill!=0 && playing && play_slot==sw_old && `CPS_ON(R_C6);
    // A repeated song still waiting for the feed's answer (X19) may become
    // the current cue. With a supplement, switches and failures wait for it.
    wire unanswered=fill!=0 && (t_pend || f_cont);
    reg [2:0] rkind, k2, st_slot, st_kind, sw_old, sw_new, sw_kind, ctrl_slot, any_slot;
    reg [15:0] st_cmd, end_cmd, sel_key;
    reg [2:0] stop_why;
    reg [7:0] verb, cf_verb;
    reg [5:0] cf_idx;
    reg cf_ph, cf_over;                  // the control map answers a clock after c_idx
    reg [5:0] inj_i;
    reg [4:0] inj_po;
    reg inj_pv=0;
    assign c_slot=ctrl_slot;
    assign c_idx=cf_idx[4:0];
    // Divider: dv_q = dv_num / dv_den, dv_rem the remainder.
    reg [39:0] dv_num, dv_q;
    reg [32:0] dv_rem;
    reg [31:0] dv_den;
    reg [5:0] dv_i;
    // Combinational helpers of the current state.
    wire [6:0] diff={1'b0,f_target}-{1'b0,f_start};
    wire [6:0] mag=diff[6] ? -diff : diff;
    wire [31:0] done_frames=f_total-f_left;
    wire [15:0] word_raw=h_arg_lo!=0 ? {cmt_has[h_arg_hi] ? cmt_val[h_arg_hi] : 8'd0,
                                        cmt_has[h_arg_lo] ? cmt_val[h_arg_lo] : 8'd0} : 16'd0;
    wire [32:0] dv_try={dv_rem[31:0],dv_num[dv_i-1'b1]};
    // The fade length is timed over three clocks after the divide (S_SFADE3,
    // S_SFADE5, S_SFADE4): the law-2 multiplier's inputs and product are
    // registered (DSP input and output registers), then the frames and target.
    reg [6:0] lv_mag;
    reg [31:0] lv_done;
    reg [39:0] lv_prod;
    reg [15:0] sf_word;
    always @(posedge clk) lv_prod<={33'd0,lv_mag}*{8'd0,lv_done};
    reg [39:0] mul_a;
    reg [31:0] mul_b;
    reg [63:0] law2;
    always @(posedge clk) begin
        mul_a<=dv_q==0 ? 40'd1 : dv_q;
        mul_b<=h_c2;
        law2<={24'd0,mul_a}*{32'd0,mul_b};
    end
    reg [31:0] fr_q;
    reg [5:0] tg_q;
    wire [63:0] law3={24'd0,dv_q}+{32'd0,h_c2};
    reg [31:0] fr;
    reg [5:0] tg;
    always @* begin
        case(h_law)
            1: fr=dv_q[39:32]!=0 ? 32'hffffffff : dv_q[31:0];
            2: fr=law2[63:32]!=0 ? 32'hffffffff : law2[31:0];
            3: fr=law3[63:32]!=0 ? 32'hffffffff : law3[31:0];
            4: fr=h_c1;
            default: fr=0;
        endcase
        tg=0;
        if(f_verb==V_FADE_KEEP && h_law==1 && h_arg_byte!=0 && cmt_has[h_arg_byte])
            tg=cmt_val[h_arg_byte]>{2'd0,UNITY} ? UNITY : cmt_val[h_arg_byte][5:0];
        if(!`CPS_ON(R_F1)) begin fr=0; tg=0; end
    end
    wire [31:0] restore_frames=`CPS_ON(R_F1) ? 32'd8 : 32'd0;
    // Publication snapshot.
    reg [3:0] caps;
    reg [6:0] avail;
    reg [15:0] pend_v;
    reg [4:0] status;
    always @* begin
        avail=7'd1;
        caps=count!=0 ? 4'd7 : 4'd0;
        for(i=1;i<=SLOTS;i=i+1) begin
            if((`CPS_ON(R_D5) ? healthy[i] : admitted[i]) && (i!=fill || !`CPS_ON(R_C4))) avail[i]=1'b1;
            if(healthy[i] && companions[i-1] && `CPS_ON(R_D9)) caps[3]=1'b1;
        end
        if(fslot!=0 && `CPS_ON(R_C4)) caps[3]=1'b1;
        if(!`CPS_ON(R_D3)) caps=4'd7;
        pend_v=sreq_valid ? sreq_key : 16'hffff;
        if(selected!=applied) pend_v={11'd0,selected};
        status={avail==1,lost,failed_select,pend_v!=16'hffff,1'b1};
        if(!`CPS_ON(R_D6)) status=status&5'd3;
    end
    reg [2:0] fail_pick;
    always @* begin
        fail_pick=0;
        for(i=SLOTS;i>=1;i=i-1) if(f_fail[i]) fail_pick=i[2:0];
    end
    wire g_pop=st==S_IDLE && started && gq_n!=0;
    // A bus write takes four clocks to settle (record, shadow, kinds read,
    // gate_arm); busy (bench only) covers them.
    reg [2:0] bus_wait=0;
    always @(posedge clk) bus_wait<=g_box || g_hold || g_latch ? 3'd4 : bus_wait-{2'd0,bus_wait!=0};
    assign busy=st!=S_IDLE || gq_n!=0 || f_sound || f_frame || f_pause || f_query || f_fail!=0 ||
                t_pend || f_cont ||
                (ready && !started) || bus_wait!=0;
    wire sel_ok=sreq_key<=31 && (sreq_key==0 || (sreq_key<=SLOTS && pub_avail[sreq_key[2:0]]));

    always @(posedge clk) begin
        start<=0; stop<=0; inj_we<=0;
        reset_l<=reset;
        if(reset && !reset_l) begin
            keep_valid<=machine;
            keep_key<=sreq_valid && sreq_host ? sreq_key : {11'd0,selected};
        end
        if(reset) begin
            started<=0; st<=S_IDLE; sp<=0; gq_wr<=0; gq_rd<=0; gq_n<=0; r_box<=0; r_hs<=0;
            f_sound<=0; f_frame<=0; f_pause<=0; f_query<=0; f_fail<=0; pause_seen<=0;
            paused<=0; resume_due<=0; held<=0; cue_valid<=0; cue_live<=0; cue_blocked<=0;
            playing<=0; fading<=0; level<=UNITY; pending<=PEND_NONE;
            if(!machine || `CPS_ON(R_X18)) begin failed<=0; lost<=0; end
            if(!machine) keep_valid<=0;    // a relaunch keeps nothing
            selected<=0; applied<=0; latch<=8'hff; present_on<=0; blocked_on<=0;
            rec_n<=0; rec_has<=0; cmt_n<=0; cmt_has<=0; cue_n<=0; dv_i<=0; cf_idx<=0; cf_ph<=0;
            sreq_valid<=0; failed_select<=0; pub_valid<=0; seq<=0;
            q_cue<=0; q_result<=0; pub_caps<=0; pub_avail<=0; pub_active<=0; pub_pending<=16'hffff;
            pub_status<=0; look_cmd<=0; play_slot<=0; play_cmd<=0; lslot<=0; r_slot<=0; r_kind<=0; st_slot<=0; st_cmd<=0;
            t_pend<=0; t_cue_ok<=0; f_cont<=0; st_cont<=0; start_cont<=0;
            for(i=0;i<32;i=i+1) shadow[i]<=0;
        end else begin
            // ---------------------------------------------- bus side
            r_box<=g_box && g_off[4:0]!=h_hs;
            r_hs<=g_box && g_off[4:0]==h_hs && (game_data!=h_pending || !gate);
            r_off<=g_off[4:0];
            r_data<=game_data;
            if(r_box) begin
                shadow[r_off]<=r_data;
                rec_val[r_off]<=r_data;
                rec_has[r_off]<=1;
                for(i=0;i<31;i=i+1) rec_ord[i]<=app_ord[i];
                rec_n<=app_n+1'b1;
            end
            if(r_hs) shadow[h_hs]<=r_data;
            if(g_commit) begin
                for(i=0;i<31;i=i+1) cmt_ord[i]<=rec_ord[i];
                for(i=0;i<32;i=i+1) cmt_val[i]<=rec_val[i];
                cmt_has<=rec_has; cmt_n<=rec_n; rec_n<=0; rec_has<=0;
            end
            if(live && !byte_latch && sound_wr) begin
                shadow[sound_offset]<=sound_data;
                f_sound<=1;
            end
            if(g_push && gq_n<8) begin
                gq_kind[gq_wr]<=g_commit ? G_COMMIT : g_hold ? G_HOLD : G_LATCH;
                gq_data[gq_wr]<=g_commit ? staged : {8'd0,game_data};
                gq_fwd[gq_wr]<=!gate;
                gq_wr<=gq_wr+1'b1;
            end
            gq_n<=gq_n+{3'd0,g_push && gq_n<8}-{3'd0,g_pop};
            if(frame && started) f_frame<=1;
            if(pause!=pause_seen && started) begin pause_seen<=pause; f_pause<=1; end
            if(fail_wr && started && fail_slot>=1 && fail_slot<=SLOTS) f_fail[fail_slot]<=1;
            if(query_wr && started) begin f_query<=1; f_cue<=query_cue; end
            // X19: the feed's answer for the waiting start (a stale one is ignored).
            if(cont_done && t_pend && cont_slot==t_slot && cont_cmd==t_cmd[12:0]) begin
                f_cont<=1; f_same<=cont_same;
            end
            // Audio 1.x selections: the host's wins over a game's in one frame (D8).
            if(sel_host && started) begin sreq_valid<=1; sreq_key<=sel_host_key; sreq_host<=1; end
            else if(sel_game && started && !(sreq_valid && sreq_host && `CPS_ON(R_D8))) begin
                sreq_valid<=1; sreq_key<=sel_game_key; sreq_host<=0;
            end

            // ---------------------------------------------- sequencer
            case(st)
            S_IDLE: begin
                sp<=0;
                if(ready && !started) begin
                    started<=1; st<=S_INIT;
                end else if(f_cont) begin
                    f_cont<=0; st<=S_CONT;
                end else if(gq_n!=0 && started) begin
                    ev_data<=gq_data[gq_rd]; ev_fwd<=gq_fwd[gq_rd]; gq_rd<=gq_rd+1'b1;
                    st<=gq_kind[gq_rd]==G_COMMIT ? S_COMMIT : gq_kind[gq_rd]==G_HOLD ? S_HOLD : S_LATCH0;
                end else if(f_sound) begin
                    f_sound<=0; `CALL(S_TRY, S_IDLE)
                end else if(f_pause) begin
                    f_pause<=0; st<=S_PAUSE;
                end else if(f_fail!=0 && !unanswered) begin
                    f_fail[fail_pick]<=0; sw_old<=fail_pick; st<=S_FAIL;
                end else if(f_query) begin
                    f_query<=0; q_cue<=f_cue; st<=S_QUERY;
                end else if(f_frame) begin
                    f_frame<=0; st<=S_FRAME;
                end
            end
            S_INIT: begin
                selected<=auto_launch && admitted[1] && `CPS_ON(R_D10) ? 5'd1 : 5'd0;
                applied<=auto_launch && admitted[1] && `CPS_ON(R_D10) ? 5'd1 : 5'd0;
                // After a machine reset the kept key is a host selection
                // again, applied at the first frame (X18).
                // D12: a kept key that is no longer admitted gives way to
                // the start choice.
                if(keep_valid && keep_ok && keep_key!=(auto_launch && admitted[1] && `CPS_ON(R_D10) ? 16'd1 : 16'd0)) begin
                    sreq_valid<=1; sreq_key<=keep_key; sreq_host<=1;
                end else if((!keep_valid || !keep_ok) && !auto_launch && `CPS_ON(R_D12) && start_key!=0) begin
                    sreq_valid<=1; sreq_key<={13'd0,start_key}; sreq_host<=1;
                end
                keep_valid<=0;
                if(have_host && !byte_latch) shadow[h_hs]<=h_ready;
                latch<=have_host && byte_latch ? h_idle : 8'hff;
                st<=S_PUBLISH;
            end
            // ---------------------------------------- game_write (QSound)
            S_COMMIT: begin
                c<=ev_data; cmd_byte<=0; `CALL(S_CMD, S_COMMIT_END)
            end
            S_COMMIT_END: begin
                `EV(("EV commit %0d %0d", c, fwd));
`ifdef SIMULATION
                if(fwd!=ev_fwd) $display("EV gate_mismatch %0d %0d", fwd, ev_fwd);
`endif
                `CALL(S_SETTLE, S_IDLE)
            end
            S_HOLD: begin
                if(`CPS_ON(R_X16)) begin
                    `EV(("EV hold %0d", ev_data[7:0]));
                    held<=ev_data[7:0]!=0;
                    resume_due<=held && ev_data[7:0]==0;
                    `CALL(S_SETTLE, S_IDLE)
                end else st<=S_IDLE;
            end
            // ---------------------------------------- _latch (byte latch)
            // The byte and its block decision change together: the sound CPU
            // never sees a command that is blocked (the QSound gate's rule,
            // on the kinds port B read for this byte).
            S_LATCH0: begin latch_dec<=latch_gate; st<=S_LATCH; end
            S_LATCH: begin
                latch<=ev_data[7:0];
                // X13: only a changed byte from the game ends a presentation;
                // many games rewrite the same byte every frame.
                if(ev_data[7:0]!=latch || !`CPS_ON(R_X13)) present_on<=0;
                if(!(ev_data[7:0]!=latch || !`CPS_ON(R_X13)) || ev_data[7:0]==h_idle) begin
                    `CALL(S_SETTLE, S_IDLE)
                end else begin
                    blocked_on<=latch_dec; blocked_val<=ev_data[7:0];
`ifdef SIMULATION
                    if(latch_late) blocked_on<=0;
                    ldec<=latch_dec;
`endif
                    c<=ev_data; cmd_byte<=1;
                    `CALL(S_CMD, S_LATCH_END)
                end
            end
            S_LATCH_END: begin
                if(!fwd) begin blocked_on<=1; blocked_val<=c[7:0]; end
`ifdef SIMULATION
                if(!latch_late && !fwd!=ldec) $display("EV latch_gate_mismatch %0d %0d", fwd, ldec);
                if(!fwd && (z80_raw || raw_shown)) $display("EV z80_saw_blocked %0d", c[7:0]);
`endif
                `EV(("EV commit %0d %0d", c, fwd));
                `CALL(S_SETTLE, S_IDLE)
            end
            // ---------------------------------------------- command(c)
            S_CMD: begin
                if(pending!=PEND_NONE && `CPS_ON(R_X15)) begin
                    `EV(("EV cancel %0d", pending));
                    pending<=PEND_NONE;
                end
                lslot<=effective; fwd<=1;
                if(c>=h_control) begin
                    // X4: controls reach the recording a deferred switch left (X12).
                    if(left) begin
                        ctrl_slot<=play_slot; `CALL(S_CFIND, S_CMD_CTRL)
                    end else if(effective!=0) begin
                        ctrl_slot<=effective; `CALL(S_CFIND, S_CMD_CTRL)
                    end else if(cue_valid && `CPS_ON(R_X4)) begin
                        any_slot<=1; st<=S_CMD_ANY;
                    end else `RET
                end else begin
                    look_cmd<=c; `CALL(S_LOOK, S_CMD_ROW)
                end
            end
            S_CMD_CTRL: begin verb<=cf_verb; st<=S_CONTROL; end
            S_CMD_ANY: begin
                if({1'b0,any_slot}>SLOTS) `RET
                else if(healthy[any_slot]) begin
                    ctrl_slot<=any_slot; `CALL(S_CFIND, S_CMD_ANY2)
                end else any_slot<=any_slot+1'b1;
            end
            S_CMD_ANY2: begin
                if(cf_verb==V_STOP || cf_verb==V_FADE_OUT || cf_verb==V_MASTER) begin
                    cue_live<=0; `RET
                end else begin
                    any_slot<=any_slot+1'b1; st<=S_CMD_ANY;
                end
            end
            // X12: the next song command first stops the recording a
            // deferred switch left, then applies as its row says. C9: so does
            // a song on the other side of the supplement, unless its own
            // recording replaces that one.
            S_CMD_ROW: if(playing && play_slot!=r_slot && is_song_q &&
                    (layered ? !r_kind[2] && `CPS_ON(R_C9) : `CPS_ON(R_X12))) begin
                stop_why<=W_SWITCH; `CALL(S_STOP, S_CMD_ROW)
            end else begin
                rkind<=r_kind;
                k2<=!`CPS_ON(R_X2) && r_kind==K_RELEASE ? K_LEAVE : r_kind;
                if(r_slot==0) begin
                    if(is_song_q) set_cue(0);
                    `RET
                end else if(r_kind[2]) begin
                    st_slot<=r_slot; st_cmd<=c; st_kind<=r_kind; st_cont<=1;
                    `CALL(S_START, S_CMD_PLAYED)
                end else if((r_kind==K_RELEASE && `CPS_ON(R_X2)) || r_kind==K_STOP) begin
                    stop_why<=r_kind==K_RELEASE ? W_RELEASE : W_STOP;
                    `CALL(S_STOP, S_CMD_STOPPED)
                end else begin
                    // Leave and block rows: a song command still becomes the
                    // current cue (blocked or not), as on Original (X2).
                    if(is_song_q && `CPS_ON(R_X2)) set_cue(r_kind[1] && `CPS_ON(R_X1));
                    fwd<=!(r_kind[1] && `CPS_ON(R_X1));
                    `RET
                end
            end
            S_CMD_PLAYED: begin
                if(t_pend) begin
                    // X19: the cue waits with its start for the feed's answer.
                    t_cue_ok<=1; t_cue_b<=rkind[1] && `CPS_ON(R_X1);
                    t_cue_n<=cmd_byte ? 5'd0 : cmt_n;
                    for(int q=0;q<31;q=q+1) t_cue_ord[q]<=cmt_ord[q];
                    for(int q=0;q<32;q=q+1) t_cue_val[q]<=cmt_val[q];
                end else set_cue(rkind[1] && `CPS_ON(R_X1));
                fwd<=!(rkind[1] && `CPS_ON(R_X1));
                `RET
            end
            S_CMD_STOPPED: begin
                if(k2==K_RELEASE) set_cue(0); else cue_valid<=0;
                fwd<=!(rkind[1] && `CPS_ON(R_X1));
                `RET
            end
            // Control map of one slot: the verb of c, 0 by default.
            S_CFIND: if(!cf_ph) begin
                cf_ph<=1; cf_over<=cf_idx>={1'b0,verbs_of(ctrl_slot)} || cf_idx>=32;
            end else begin
                cf_ph<=0;
                if(cf_over) begin
                    cf_verb<=0; cf_idx<=0; `RET
                end else if(c_entry[23:8]==c) begin
                    cf_verb<=c_entry[7:0]; cf_idx<=0; `RET
                end else cf_idx<=cf_idx+1'b1;
            end
            // ------------------------------------------- control(verb)
            S_CONTROL: begin
                if(!`CPS_ON(R_X4)) `RET
                else if(verb==V_STOP) begin
                    cue_valid<=0; stop_why<=W_CONTROL; st<=S_STOP;
                end else if(verb==V_HOLD) begin
                    held<=1; `RET
                end else if(verb==V_RESUME) begin
                    held<=0; resume_due<=1; `RET
                end else if((verb==V_FADE_OUT || verb==V_FADE_KEEP || verb==V_MASTER) && playing) begin
                    f_verb<=verb; st<=S_SFADE;
                end else if(verb==V_RESTORE && playing) begin
                    f_verb<=verb; f_target<=UNITY; f_left<=restore_frames; f_total<=restore_frames;
                    f_start<=level; fading<=1;
                    `EV(("EV fade %0d %0d %0d", verb, UNITY, restore_frames));
                    if(restore_frames==0) st<=S_FINISH; else `RET
                end else `RET
            end
            S_SFADE: begin sf_word<=word_raw; st<=S_SFADE6; end
            S_SFADE6: begin
                dv_num<={8'd0,h_c1}; dv_den<={16'd0,sf_word==0 ? 16'd1 : sf_word};
                `CALL(S_DIV, S_SFADE3)
            end
            S_SFADE3: st<=S_SFADE5;                    // multiplier inputs
            S_SFADE5: st<=S_SFADE4;                    // product
            S_SFADE4: begin fr_q<=fr; tg_q<=tg; st<=S_SFADE2; end
            S_SFADE2: begin
                f_target<=tg_q; f_left<=fr_q; f_total<=fr_q; f_start<=level; fading<=1;
                `EV(("EV fade %0d %0d %0d", f_verb, tg_q, fr_q));
                if(fr_q==0) st<=S_FINISH; else `RET
            end
            S_FINISH: begin
                fading<=0; level<=f_target;
                if(f_target==0 && (f_verb!=V_FADE_KEEP || !`CPS_ON(R_F1))) begin
                    if(cue_valid) cue_live<=0;
                    stop_why<=W_FADED; st<=S_STOP;
                end else `RET
            end
            // ------------------------------------------- start / stop
            S_STOP: begin
                t_pend<=0; f_cont<=0;           // the feed drops a waiting fetch
                if(playing) begin
                    `EV(("EV stop %0d %0d %0d", play_slot, play_cmd, stop_why));
                    stop<=1;
                end
                playing<=0; fading<=0; level<=UNITY;
                `RET
            end
            S_START: begin
                start<=1; start_slot<=st_slot; start_cmd<=st_cmd; st_cont<=0; f_cont<=0;
                // The bench reads "continued" after this line as a continue.
                `EV(("EV start %0d %0d", st_slot, st_cmd));
                if(st_cont && `CPS_ON(R_X19) && playing && play_slot==st_slot && !fading && level==UNITY &&
                   !ended) begin
                    start_cont<=1; t_pend<=1; t_cue_ok<=0;
                    t_slot<=st_slot; t_cmd<=st_cmd; t_kind<=st_kind;
                end else begin
                    start_cont<=0; t_pend<=0;
                    playing<=1; play_slot<=st_slot; play_cmd<=st_cmd; play_kind<=st_kind;
                    level<=UNITY; fading<=0; held<=0;
                end
                `RET
            end
            // X19: the feed's answer. The same audio continues untouched;
            // otherwise the start and its cue apply now.
            S_CONT: begin
                t_pend<=0;
                if(!t_pend) ;                   // answered after a stop or a newer start
                else if(f_same) begin
                    `EV(("EV continued %0d %0d", t_slot, t_cmd));
                end else begin
                    playing<=1; play_slot<=t_slot; play_cmd<=t_cmd; play_kind<=t_kind;
                    level<=UNITY; fading<=0; held<=0;
                    if(t_cue_ok) begin
                        cue_valid<=1; cue_live<=1; cue_cmd<=t_cmd; cue_blocked<=t_cue_b;
                        cue_n<=t_cue_n;
                        for(int q=0;q<31;q=q+1) cue_ord[q]<=t_cue_ord[q];
                        for(int q=0;q<32;q=q+1) cue_val[q]<=t_cue_val[q];
                    end
                end
                if(resume_due) `CALL(S_SETTLE, S_IDLE) else st<=S_IDLE;
            end
            // ------------------------------------- select / apply / switch
            S_SELECT: begin
                selected<=sel_key[4:0];
                if(!(paused || held) || !`CPS_ON(R_X9)) st<=S_APPLY; else `RET
            end
            S_APPLY: begin
                if(selected==applied) `RET
                else if(unanswered) begin
                    resume_due<=1; `RET         // S_CONT applies it
                end else begin
                    sw_old<=effective; applied<=selected; st<=S_APPLY2;
                end
            end
            S_APPLY2: begin sw_new<=effective; st<=S_SWITCH; end
            S_SWITCH: begin
                `EV(("EV switch %0d %0d", sw_old, sw_new));
                if(sw_old==sw_new && fill==0) `RET
                // X12: only a fade or a held fade level defers a switch.
                // C6: not when the recording's own slot has failed.
                else if(playing && (fading || level!=UNITY) && `CPS_ON(R_X12) &&
                        !(fill!=0 && failed[play_slot])) `RET
                else if(!cue_valid || !cue_live) begin
                    stop_why<=W_SWITCH; st<=S_STOP;
                end else begin
                    lslot<=sw_new; look_cmd<=cue_cmd; `CALL(S_LOOK, S_SWITCH2)
                end
            end
            // C5: the cue's row is the one playing, so it goes on. A slot's row
            // for one command never changes, so the command identifies it.
            S_SWITCH2: if(fill!=0 && playing && r_kind[2] && r_slot==play_slot && cue_cmd==play_cmd &&
                          `CPS_ON(R_C5)) begin
                `EV(("EV keep %0d %0d", r_slot, cue_cmd));
                `RET
            end else begin
                sw_new<=r_slot;
                if(fill!=0 && playing) sw_old<=play_slot;
                sw_kind<=r_kind;
                stop_why<=W_SWITCH;
                // Any play row, one-shot or loop, starts from the top (X11).
                if(r_kind[2]) begin
                    if(!cue_blocked && r_kind[1]) begin
                        if(stop_of(r_slot)==0 || !`CPS_ON(R_X14)) st<=S_STOP;
                        else `CALL(S_STOP, S_SWITCH_INJ)
                    end else if(`CPS_ON(R_X11)) begin
                        st_slot<=r_slot; st_cmd<=cue_cmd; st_kind<=r_kind;
                        `CALL(S_START, S_SWITCH_BLK)
                    end else st<=S_SWITCH_BLK;
                end else `CALL(S_STOP, S_SWITCH3)
            end
            S_SWITCH_INJ: begin
                pending<=PEND_STOP; pend_stop<=stop_of(sw_new); pend_new<=sw_new; st<=S_TRY;
            end
            S_SWITCH_BLK: begin cue_blocked<=sw_kind[1]; `RET end
            S_SWITCH3: begin
                if(sw_kind[2]) `RET
                else if(cue_blocked && `CPS_ON(R_X6) &&
                        (sw_old!=0 ? replay_of(sw_old) : h_replay)!=0) begin
                    pending<=PEND_REPLAY; st<=S_TRY;
                end else `RET
            end
            // ---------------------------------------------- try_pending
            S_TRY: begin
                if(pending==PEND_NONE) `RET
                else if(`CPS_ON(R_X9) && (paused || held)) `RET
                else if(`CPS_ON(R_X8) && !idle) `RET
                else begin
                    pending<=PEND_NONE; inj_i<=0; inj_pv<=0;
                    if(pending==PEND_REPLAY) begin
                        if(byte_latch) begin
                            show(cue_cmd[7:0]);
                            cue_blocked<=0;
                            `EV(("EV replay %0d", cue_cmd));
                            `RET
                        end else st<=S_INJ_REC;
                    end else begin
                        if(byte_latch) begin
                            show(pend_stop[7:0]);
                            `EV(("EV native_stop %0d", pend_stop));
                            st<=S_TRY_START;
                        end else st<=S_INJ_STOP;
                    end
                end
            end
            S_INJ_REC: begin
                // X7: the game's own writes, in order; otherwise the whole record.
                // One offset is picked a clock before it is injected.
                if(inj_pv) inject(inj_po, `CPS_ON(R_X7) ? cue_val[inj_po] : shadow[inj_po]);
                inj_pv<=0;
                if(`CPS_ON(R_X7) ? inj_i<{1'b0,cue_n} : inj_i<32) begin
                    inj_po<=`CPS_ON(R_X7) ? cue_ord[inj_i[4:0]] : inj_i[4:0];
                    inj_pv<=`CPS_ON(R_X7) || inj_i[4:0]!=h_hs;
                    inj_i<=inj_i+1'b1;
                end else if(!inj_pv) st<=S_INJ_HS;
            end
            S_INJ_HS: begin
                inject(h_hs, h_pending);
                `EV(("EV injected"));
                cue_blocked<=0;
                `EV(("EV replay %0d", cue_cmd));
                `RET
            end
            S_INJ_STOP: begin
                case(inj_i)
                    0: begin if(h_cmd_hi!=0) inject(h_cmd_hi, pend_stop[15:8]); inj_i<=1; end
                    1: begin inject(h_cmd_lo, pend_stop[7:0]); inj_i<=2; end
                    default: begin
                        inject(h_hs, h_pending);
                        `EV(("EV injected"));
                        `EV(("EV native_stop %0d", pend_stop));
                        st<=S_TRY_START;
                    end
                endcase
            end
            S_TRY_START: begin look_cmd<=cue_cmd; `CALL(S_LOOK, S_TRY_START2) end
            S_TRY_START2: begin
                st_slot<=pend_new; st_cmd<=cue_cmd; st_kind<=lk_q[pend_new];
                `CALL(S_START, S_TRY_END)
            end
            S_TRY_END: begin cue_blocked<=1; `RET end
            // ------------------------------------- settle / resumed / pause
            S_SETTLE: begin
                if(resume_due) begin resume_due<=0; st<=S_RESUMED; end
                else st<=S_TRY;
            end
            S_RESUMED: begin
                if(playing && !`CPS_ON(R_X10)) begin
                    st_slot<=play_slot; st_cmd<=play_cmd; st_kind<=play_kind;
                    `CALL(S_START, S_RESUMED2)
                end else st<=S_RESUMED2;
            end
            S_RESUMED2: `CALL(S_APPLY, S_RESUMED3)
            S_RESUMED3: st<=S_TRY;
            S_PAUSE: begin
                paused<=pause_seen;
                if(!pause_seen) `CALL(S_RESUMED, S_IDLE) else st<=S_IDLE;
            end
            // ---------------------------------------------- page_fail
            S_FAIL: begin
                if(failed[sw_old]) st<=S_IDLE;
                else begin
                    failed[sw_old]<=1;
                    `EV(("EV failed %0d", sw_old));
                    if((effective==sw_old || owns) && `CPS_ON(R_X17)) st<=S_FAIL2;
                    else if(effective==sw_old || owns) begin
                        stop_why<=W_FAILED; `CALL(S_STOP, S_IDLE)
                    end else st<=S_IDLE;
                end
            end
            // Without the failed slot: Original, or the choice above the supplement.
            S_FAIL2: begin sw_new<=effective; `CALL(S_SWITCH, S_IDLE) end
            // ------------------------------------------ device query (D7)
            S_QUERY: begin
                if(sreq_valid || selected!=applied) begin q_result<=0; st<=S_IDLE; end
                else if(effective==0 && fslot==0) begin q_result<=2; st<=S_IDLE; end
                else begin
                    lslot<=effective; look_cmd<=q_cue; `CALL(S_LOOK, S_QUERY2)
                end
            end
            S_QUERY2: begin
                q_result<=(`CPS_ON(R_C7) ? r_kind[2] : lk_q[lslot][2]) ? 2'd3 : 2'd2; st<=S_IDLE;
            end
            // -------------------------------------------------- frames
            S_FRAME: begin
                if(sreq_valid) begin
                    sreq_valid<=0;
                    if(sel_ok) begin
                        failed_select<=0;
                        if(sreq_key[4:0]!=selected) begin
                            sel_key<=sreq_key; `CALL(S_SELECT, S_FRAME2)
                        end else st<=S_FRAME2;
                    end else begin
                        if(!sreq_host) failed_select<=1;
                        st<=S_FRAME2;
                    end
                end else st<=S_FRAME2;
            end
            S_FRAME2: begin
                if(failed!=0) lost<=1;
                if(present_on) begin
                    if(present_n<=1) present_on<=0;
                    else present_n<=present_n-1'b1;
                end
                if(paused) st<=S_PUBLISH;
                else if(fading) begin
                    f_left<=f_left-1'b1;
                    if(f_left<=1) `CALL(S_FINISH, S_FRAME3)
                    else `CALL(S_LEVEL, S_FRAME3)
                end else st<=S_FRAME3;
            end
            // The level's product is registered (S_LEVEL3) before the divide.
            S_LEVEL: begin lv_mag<=mag; lv_done<=done_frames; st<=S_LEVEL3; end
            S_LEVEL3: st<=S_LEVEL4;
            S_LEVEL4: begin
                dv_num<=lv_prod; dv_den<=f_total;
                `CALL(S_DIV, S_LEVEL2)
            end
            S_LEVEL2: begin
                level<=!diff[6] ? f_start+dv_q[5:0] : f_start-dv_q[5:0]-{5'd0,dv_rem!=0};
                `RET
            end
            S_FRAME3: begin
                if(playing && !held && ended) begin
                    end_cmd<=play_cmd; stop_why<=W_END; `CALL(S_STOP, S_FRAME4)
                end else st<=S_FRAME5;
            end
            S_FRAME4: begin
                if(cue_valid && cue_cmd==end_cmd && `CPS_ON(R_X5)) cue_live<=0;
                st<=S_FRAME5;
            end
            S_FRAME5: `CALL(S_TRY, S_PUBLISH)
            // -------------------------------------------- publication
            S_PUBLISH: begin
                if(!pub_valid || caps!=pub_caps || avail!=pub_avail || effective!=pub_active ||
                   pend_v!=pub_pending || status!=pub_status) begin
                    pub_valid<=1; pub_caps<=caps; pub_avail<=avail; pub_active<=effective;
                    pub_pending<=pend_v; pub_status<=status;
                    seq<=(seq+16'd2==0 ? 16'd2 : seq+16'd2) | {15'd0,!`CPS_ON(R_D4)};
                    if(`CPS_ON(R_D7)) q_result<=0;
                end
                st<=S_IDLE;
            end
            // ------------------------------------------- subroutines
            S_LOOK: st<=S_LOOK2;
            S_LOOK2: begin
                for(int q=0;q<=SLOTS;q=q+1) lk_q[q]<=lk[q];
                is_song_q<=is_song;
                st<=S_LOOK3;
            end
            // C3: the asked slot's row decides, unless it leaves or releases
            // and the supplement's plays.
            S_LOOK3: begin
                if(fslot!=0 && lk_q[lslot][2:1]==0 && lk_q[fslot][2] && `CPS_ON(R_C3)) begin
                    r_slot<=fslot; r_kind<=lk_q[fslot];
                end else begin
                    r_slot<=lslot; r_kind<=lk_q[lslot];
                end
                `RET
            end
            S_DIV: begin
                if(dv_i==0) begin
                    dv_i<=40; dv_rem<=0; dv_q<=0;
                end else begin
                    if(dv_try>={1'b0,dv_den}) begin
                        dv_rem<=dv_try-{1'b0,dv_den}; dv_q[dv_i-1'b1]<=1'b1;
                    end else dv_rem<=dv_try;
                    dv_i<=dv_i-1'b1;
                    if(dv_i==1) `RET
                end
            end
            default: st<=S_IDLE;
            endcase
        end
    end

    // The cue of the command being applied (QSound: its record).
    task automatic set_cue(input b);
        integer t;
        begin
            cue_valid<=1; cue_live<=1; cue_cmd<=c; cue_blocked<=b;
            t_cue_ok<=0;                    // a later cue wins over a waiting one
            cue_n<=cmd_byte ? 5'd0 : cmt_n;
            for(t=0;t<31;t=t+1) cue_ord[t]<=cmt_ord[t];
            for(t=0;t<32;t=t+1) cue_val[t]<=cmt_val[t];
        end
    endtask
    task automatic inject(input [4:0] o, input [7:0] v);
        begin
            inj_we<=1; inj_offset<=o; inj_data<=v; shadow[o]<=v;
            `EV(("EV inj %0d %0d", o, v));
        end
    endtask
    task automatic show(input [7:0] v);
        begin
            present_on<=1; present_val<=v; present_n<=h_frames!=0 ? h_frames : 4'd1;
            `EV(("EV present %0d %0d", v, h_frames!=0 ? h_frames : 4'd1));
        end
    endtask
endmodule
