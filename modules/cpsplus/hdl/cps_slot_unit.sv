// Stock Main image transport, 96 MHz game and HPS clocks on CPS-2.
// Host pins are packed only across the generic JTFRAME game boundary.
module cps_slot_unit #(
    parameter integer BOOT_LIMIT=192000000, READ_LIMIT=48000000
)(
    input wire clk, game_reset, native_ready, paused,
    input wire [133:0] rx, output wire [49:0] tx,
    input wire rom_wr, input wire [26:0] rom_addr, input wire [7:0] rom_data,
    input wire ram_cs, ram_ok, rnw, input wire [1:0] dsn, input wire [15:1] ram_addr,
    input wire [15:0] dout, ram, output wire [15:0] result,
    input wire cs, input wire [23:1] addr, output wire hold, replacing,
    input wire mem_rd, input wire [28:0] mem_addr, input wire finished,
    output wire mem_ack, output wire [63:0] mem_data,
    output wire dynamic_mode, start, stop, held, fade,
    output wire [15:0] fade_arg, output wire [127:0] row
);
    wire catalog, cat_wr, wr;
    wire [26:0] cat_addr;
    wire [7:0] cat_data, data;
    wire [3:1] mounted, ack, rd, present;
    wire [63:0] size;
    wire [13:0] sd_addr;
    wire [3:0] osd;
    wire [31:0] lba;
    wire [5:0] blocks;
    wire [1:0] choice, active, target, bank;
    wire [7:0] cue;
    wire [255:0] music;
    wire [127:0] entry;
    wire [13:0] page;
    wire [10:0] word_addr;
    wire [63:0] word_data;
    wire select_key, prepare, primed, flush, request, accept, done, failed, store;
    reg powerup=1;
    always @(posedge clk) powerup<=0;
    wire reset=game_reset || !dynamic_mode;
    assign {catalog,cat_wr,cat_addr,cat_data,mounted,size,ack,wr,sd_addr,data,osd}=rx;
    // H15 hides pickers. h7 shows the page. Bits 8..10 are presence, 11..14 active.
    assign tx={rd,lba,blocks,1'b1,(4'b0001 << active),present,|present};
    cps_slot_disk #(.BOOT_LIMIT(BOOT_LIMIT),.READ_LIMIT(READ_LIMIT)) disk(
        .reset(powerup),.lookup(target),.addr(sd_addr),.*);
    cps_slot_menu menu(.addr(ram_addr),.*);
    cps_slot_control control(.data(dout[7:0]),.*);
    cps_slot_cache cache(.commit(start),.*);
endmodule
