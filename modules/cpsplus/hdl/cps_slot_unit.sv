// Stock Main image transport, 96 MHz game and HPS clocks on CPS-2.
// Host pins are packed only across the generic JTFRAME game boundary.
module cps_slot_unit #(
    parameter integer BOOT_LIMIT=192000000, READ_LIMIT=48000000
)(
    input wire clk, game_reset, native_ready, paused,
    input wire probe_cs, port_cs, word_cycle, input wire [4:1] port_addr,
    output wire override_read, output wire [15:0] reply,
    input wire [133:0] rx, output wire [49:0] tx,
    input wire rom_wr, input wire [26:0] rom_addr, input wire [7:0] rom_data,
    input wire ram_cs, vram_cs, ram_ok, rnw, input wire [1:0] dsn, input wire [17:1] ram_addr,
    input wire [15:0] dout, ram, output wire [15:0] result,
    input wire cs, input wire [23:1] addr, output wire hold, replacing, gate, output wire [7:0] sound_data,
    output wire [3:0] profile, output wire [2:0] capability,
    input wire mem_rd, input wire [28:0] mem_addr, input wire finished,
    output wire mem_ack, output wire [63:0] mem_data,
    output wire dynamic_mode, start, stop, held, fade,
    output wire [15:0] fade_arg, output wire [127:0] row
);
    wire catalog, cat_wr, wr, streaming;
    wire [26:0] cat_addr;
    wire [7:0] cat_data, data;
    wire [3:1] mounted, ack, rd, present;
    wire [63:0] size;
    wire [13:0] sd_addr;
    wire [3:0] osd;
    wire [31:0] lba;
    wire [5:0] blocks;
    wire [1:0] choice, active, target, bank, requested, port_choice, menu_choice;
    wire device_mode, mapped, port_select, menu_select;
    wire [15:0] menu_result;
    wire [11:0] cue;
    wire [15:0] cmd;
    wire issue, takeover, bridge_stop, entry_valid;
    reg [3:0] last_osd;
    wire [3:0] buttons=osd & ~last_osd;
    wire [255:0] ff_play, ff_loops;
    wire [127:0] entry;
    wire [13:0] page;
    wire [10:0] word_addr;
    wire [63:0] word_data;
    wire select_key, prepare, primed, flush, request, accept, done, failed, store;
    reg powerup=1;
    always @(posedge clk) begin powerup<=0; last_osd<=osd; end
    wire reset=game_reset || !dynamic_mode;
    assign {catalog,cat_wr,cat_addr,cat_data,mounted,size,ack,wr,sd_addr,data,osd}=rx;
    // Page and key visibility are separate from the binary key and label group.
    wire [1:0] labels=profile==1 ? 0 : profile==7 ? 2 : 1;
    wire [3:1] choices=profile>=9 ? 0 : present;
    assign tx={rd,lba,blocks,1'b1,labels,active,choices,|choices};
    assign capability=reset || !present[1] ? 0 :
        profile==7 ? 1 : profile==9 ? 5 : profile==10 ? 3 : 0;
    assign choice=device_mode ? port_choice : menu_choice;
    assign select_key=device_mode ? port_select : menu_select;
    assign result=device_mode ? ram : menu_result;
    cps_slot_audio audio(.enabled(device_mode),.select_key(port_select),.choice(port_choice),.*);
    cps_slot_disk #(.BOOT_LIMIT(BOOT_LIMIT),.READ_LIMIT(READ_LIMIT)) disk(
        .reset(powerup),.lookup(target),.applied_key(active),.query_data(dout),.addr(sd_addr),.*);
    cps_slot_menu menu(.addr(ram_addr),.reset(reset || device_mode),
        .choice(menu_choice),.select_key(menu_select),.result(menu_result),.*);
    cps_slot_control control(.data(dout[7:0]),.*);
    cps_slot_cache cache(.commit(start),.*);
endmodule
