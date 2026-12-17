// Read-only image ports 1..5. Port 0 stays reserved for JTFRAME.
// The resident player remains the sole owner until a valid CPSM4 launch.
module cps_early_unit #(parameter bit QSOUND=0)(
    input wire clk, reset, pause, cen_sample, cen_frame,
    input wire [139:0] rx, output wire [51:0] tx,
    input wire rom_wr, input wire [26:0] rom_addr, input wire [7:0] rom_data,
    input wire [7:0] latch, fade_latch,
    input wire cs, rnw, input wire [1:0] dsn, input wire [23:1] bus_addr,
    input wire [7:0] bus_data,
    input wire legacy_gate, legacy_playing, input wire [7:0] legacy_idle,
    input wire [15:0] legacy_rate,
    input wire signed [15:0] legacy_l, legacy_r,
    output wire [2:0] driver, output wire replace_music, armed, hold, gate, playing, output wire [7:0] idle,
    output wire [15:0] rate, output wire signed [15:0] audio_l, audio_r
);
    reg powerup=1;
    always @(posedge clk) powerup<=0;
    wire qsound=QSOUND;
    wire catalog, cat_wr, wr;
    wire [26:0] cat_addr;
    wire [7:0] cat_data, data;
    wire [4:0] mounted, ack, rd, present;
    wire [63:0] size;
    wire [13:0] addr;
    wire [5:0] buttons, blocks;
    wire [8:0] mask;
    wire [31:0] lba;
    wire [3:0] profile;
    wire [39:0] ids;
    wire [2:0] active, choice;
    wire live=|driver;
    wire stream_playing, sample_vld, stream_gate;
    wire [15:0] stream_rate;
    wire signed [15:0] left, right;
    wire [7:0] stream_idle;
    assign {catalog,cat_wr,cat_addr,cat_data,mounted,size,ack,wr,addr,data,buttons}=rx;
    assign tx={rd,lba,blocks,mask};
    cps_early_launch launch(.*);
    cps_early_menu menu(.enabled(armed && !hold),.first_id(ids[7:0]),.*);
    cps_early_stream stream(.audio_l(left),.audio_r(right),.rate(stream_rate),
        .gate(stream_gate),.playing(stream_playing),.native_latch(),.idle(stream_idle),.*);
    assign replace_music=armed && live && !hold && !reset && stream_playing;
    assign gate=armed ? stream_gate : legacy_gate;
    assign idle=armed ? stream_idle : legacy_idle;
    assign playing=armed ? stream_playing : legacy_playing;
    assign rate=armed ? stream_rate : legacy_rate;
    assign audio_l=armed ? left : legacy_l;
    assign audio_r=armed ? right : legacy_r;
endmodule
