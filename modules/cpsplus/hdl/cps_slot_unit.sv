// Stock Main image transport, 96 MHz game and HPS clocks on CPS-2.
// Host pins are packed only across the generic JTFRAME game boundary.
module cps_slot_unit #(
    parameter integer BOOT_LIMIT=192000000, READ_LIMIT=48000000
)(
    output wire [47:0] catalog_bus, input wire [31:0] catalog_q,
    input wire clk, game_reset, native_ready, paused,
    input wire probe_cs, port_cs, word_cycle, input wire [4:1] port_addr,
    output wire override_read, output wire [15:0] reply,
    input wire [142:0] rx, output wire [54:0] tx,
    input wire rom_wr, input wire [26:0] rom_addr, input wire [7:0] rom_data,
    input wire ram_cs, vram_cs, ram_ok, rnw, input wire [1:0] dsn, input wire [17:1] ram_addr,
    input wire [15:0] dout, ram, output wire [15:0] result,
    input wire cs, input wire [23:1] addr, output wire hold, replacing, gate, output wire [7:0] sound_data,
    output wire [16:0] stock_gain, output wire [3:0] profile, output wire [2:0] capability,
    input wire mem_rd, input wire [28:0] mem_addr, input wire finished,
    output wire mem_ack, output wire [63:0] mem_data,
    output wire dynamic_mode, start, stop, held, fade,
    output wire [15:0] fade_arg, output wire [127:0] row
);
    wire catalog, cat_wr, wr, streaming;
    wire [26:0] cat_addr;
    wire [7:0] cat_data, data;
    wire [6:1] mounted, ack, rd, present;
    wire [63:0] size;
    wire [13:0] sd_addr;
    wire [6:0] osd;
    wire [31:0] lba;
    wire [5:0] blocks;
    wire [1:0] choice, port_choice, menu_choice;
    wire [2:0] active, target, bank, requested;
    wire expanded, device_mode, mapped, port_select, menu_select;
    wire [15:0] menu_result;
    wire [11:0] cue;
    wire [15:0] cmd;
    wire route, issue, takeover, bridge_stop, entry_valid;
    reg [6:0] last_osd;
    wire [6:0] buttons=osd & ~last_osd;
    wire [255:0] ff_play, ff_loops;
    wire [127:0] controls;
    wire [2:0] cue_action;
    wire [12:0] music_policy;
    wire [127:0] entry;
    wire [13:0] page;
    wire [10:0] word_addr;
    wire [63:0] word_data;
    wire select_key, prepare, primed, flush, request, accept, done, failed, store;
    reg powerup=1;
    always @(posedge clk) begin powerup<=0; last_osd<=osd; end
    wire reset=game_reset || !dynamic_mode;
    assign {catalog,cat_wr,cat_addr,cat_data,mounted,size,ack,wr,sd_addr,data,osd}=rx;
    wire raw, locked, play, control_write;
    wire [15:0] domain, transport, last_cue, ticket;
    // Page and key visibility are separate from the binary key and label group.
    wire [3:0] stock_driver;
    wire [1:0] labels=raw ? 3 : profile==1 ? 0 : profile==7 ? 2 : 1;
    wire [6:1] choices=locked ? 0 : profile>=9 && profile<=12 ? 0 : present;
    wire [1:0] page_group;
    wire grouped=|choices && |page_group;
    wire [8:0] page_mask=grouped ? {active,choices} :
        {1'b1,labels,active[1:0],choices[3:1],|choices};
    assign tx={grouped ? page_group : 2'd0,rd,lba,blocks,page_mask};
    assign capability=reset || !present[1] ? 0 :
        profile==7 ? 1 : profile==9 ? 5 : profile==10 ? 3 : 0;
    // Discovery and queries never claim the existing selector. Arbitrate
    // only a valid SELECT strobe, leaving the mailbox active on CPSM4.
    // Game-owned cue handoffs finish with the existing replay ticket.
    wire replay=profile==8 || profile==13;
    wire use_port=raw || (port_select && !replay);
    wire [3:0] menu_buttons=replay && port_select ? (4'b1<<port_choice) : buttons[3:0];
    assign choice=use_port ? port_choice : menu_choice;
    assign select_key=use_port ? port_select : menu_select;
    assign result=raw ? ram : menu_result;
    cps_slot_audio audio(
        .active(active[1:0]),.requested(requested[1:0]),.buttons(buttons[3:0]),.present(present[3:1]),
        .enabled(raw || (device_mode && profile!=2 && (profile<9 || profile==13))),
        .query_enabled(raw || !replay),.select_key(port_select),.choice(port_choice),.*);
    cps_slot_disk #(.BOOT_LIMIT(BOOT_LIMIT),.READ_LIMIT(READ_LIMIT)) disk(
        .reset(powerup),.lookup(target),.applied_key(active),.query_data(dout),.addr(sd_addr),.*);
    cps_slot_menu menu(.present(present[3:1]),.active(active[1:0]),.addr(ram_addr),.buttons(menu_buttons),.reset(reset || raw),
        .choice(menu_choice),.select_key(menu_select),.result(menu_result),.*);
    // Disconnect legacy mailbox, QSound and Z80 overrides even before
    // discovery. A direct client may never suppress a native bus cycle.
    wire [1:0] d_active;
    wire [2:0] old_active, old_requested, old_target;
    wire [11:0] d_cue, old_cue;
    wire [127:0] d_row, old_row;
    wire [7:0] old_data;
    wire d_prepare, d_flush, d_start, d_stop, d_held;
    wire old_prepare, old_flush, old_start, old_stop, old_held, old_gate, old_replace, old_fade;
    assign active=raw ? {1'b0,d_active} : old_active;
    assign requested=raw ? {1'b0,d_active} : old_requested;
    assign target=raw ? {1'b0,d_active} : old_target;
    assign cue=raw ? d_cue : old_cue;
    assign row=raw ? d_row : old_row;
    assign {prepare,flush,start,stop,held}=raw ?
        {d_prepare,d_flush,d_start,d_stop,d_held} :
        {old_prepare,old_flush,old_start,old_stop,old_held};
    assign sound_data=raw ? dout[7:0] : old_data;
    assign gate=!raw && old_gate;
    assign replacing=!raw && old_replace;
    assign fade=!raw && old_fade;
    cps_slot_direct device(.present(present[3:1]),.buttons(buttons[3:0]),
        .reset(reset || !raw),.active(d_active),.cue(d_cue),.row(d_row),
        .prepare(d_prepare),.flush(d_flush),.start(d_start),.stop(d_stop),.held(d_held),.*);
    cps_slot_control control(.reset(reset || raw),.data(dout[7:0]),.sound_data(old_data),
        .gate(old_gate),.replacing(old_replace),.fade(old_fade),.active(old_active),
        .requested(old_requested),.target(old_target),.cue(old_cue),.row(old_row),
        .prepare(old_prepare),.flush(old_flush),.start(old_start),.stop(old_stop),.held(old_held),.*);
    // Crossfade tail bytes: half for a mono row (bit 125).
    wire [15:0] stereo_tail=row[31:29]==1 ? 16'd49608 : row[31:29]==2 ? 16'd54000 :
        row[31:29]==3 ? 16'd55908 : 16'd8100;
    wire [15:0] tail_bytes=row[125] ? stereo_tail>>1 : stereo_tail;
    cps_slot_cache #(.BANK_BITS(3)) cache(.commit(start),.xfade_bytes(tail_bytes),.row({row[127:32],4'd0,row[27:0]}),.*);
endmodule
