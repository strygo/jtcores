// The directory row is consumed on prepare. Changes to the menu or a
// later effect command cannot change the active player's loop geometry.
module cps_early_playback(
    input wire clk, reset, pause, cen_sample, cen_frame, qsound,
    input wire play, halt, fade, input wire [15:0] level,
    input wire [2:0] choice, input wire [4:0] present,
    input wire [127:0] entry, input wire [15:0] tail,
    output reg [2:0] active, output reg [15:0] rate,
    output wire playing, finished, output wire signed [15:0] audio_l, audio_r,
    output wire sample_vld, output wire request, output wire [2:0] bank,
    output wire [13:0] page, input wire accept, done, failed, store,
    input wire [10:0] word_addr, input wire [63:0] word_data
);
    wire [7:0] available={2'b0,present,1'b0};
    reg [2:0] incoming;
    reg pending;
    reg [127:0] row;
    reg [15:0] samples;
    wire primed, track_done;
    assign finished=track_done && !pending;
    wire flush=halt || !available[choice] ||
        (active!=0 && !available[active]) || (pending && !available[incoming]);
    wire prepare=play && !flush && |entry[31:0];
    wire commit=pending && primed && !flush && !play && choice==incoming;
    wire mem_rd, mem_ack;
    wire [28:0] mem_addr;
    wire [63:0] mem_data;
    // Crossfade tail bytes: half for a mono row (bit 125).
    wire [15:0] stereo_extra=tail==48000 ? 54000 : tail==44096 ? 49608 : 8100;
    wire [15:0] extra=entry[125] ? stereo_extra>>1 : stereo_extra;
    cps_slot_cache #(.BANK_BITS(3)) cache(.target(choice),.row(entry),.xfade_bytes(extra),.*);
    wire [31:0] ls, le;
    cps_slot_position left_end(clk,row[87:64],ls);
    cps_slot_position right_end(clk,row[119:96],le);
    wire [1:0] code=row[123:122];
    wire [15:0] c1=code==1 ? 7334 : code==2 ? 7034 : code==3 ? 7200 : 7400;
    wire [15:0] c2=code==1 ? -3283 : code==2 ? -3020 : code==3 ? -3164 : -3343;
    always @(posedge clk) begin
        if(reset || flush) begin
            pending<=0; active<=0; rate<=48000;
        end else begin
            if(prepare) begin
                row<=entry; samples<=tail; incoming<=choice; pending<=1;
            end else if(pending && choice!=incoming) pending<=0;
            if(track_done) active<=0;
            if(commit) begin
                pending<=0; active<=incoming;
                rate<=code==1 ? 44100 : code==2 ? 32000 : code==3 ? 37800 : 48000;
            end
        end
    end
    cps_early_player player(.clk(clk),.rst(reset),.cen_sample(cen_sample),.cen_frame(cen_frame),
        .start(commit),.stop(flush),.osd_pause(pause),
        .trk_addr(row[31:0]),.trk_len({8'b0,row[55:32]}),
        .trk_loop_start({8'b0,row[87:64]}),.trk_loop_end({8'b0,row[119:96]}),
        .trk_loop_cnt(row[127:126]),.trk_stereo(!row[125]),.trk_codec(1'b0),
        .trk_gain(row[62:56]),.trk_c1(c1),.trk_c2(c2),.trig_gain(row[94:88]),
        .trk_xfade_en(row[124]),.trk_window(samples),.trk_loop_start_smp(ls),.trk_loop_end_smp(le),
        .fade_law(qsound ? 2'd1 : 2'd0),.fade_const1(32'd65535),.fade_const2(32'd0),
        .fade_trig(fade),.fade_target(7'd0),.fade_arg(level),.fade_loop_off(1'b0),
        .fade_stop_at0(1'b1),.restore_trig(1'b0),
        .dbg_fst(),.dbg_end(),.dbg_fempty(),.*);
endmodule
