// Mounted-file path only. The board owns arm, slot identity, sample clock,
// native bus arbitration and mixing. Slot values 1..5 follow the launch order.
module cps_early_stream #(
    parameter integer BOOT_LIMIT=192000000, READ_LIMIT=48000000
)(
    input wire clk, powerup, reset, armed, qsound, input wire [3:0] profile,
    input wire [39:0] ids, input wire [4:0] mounted, ack,
    input wire [63:0] size, input wire wr, input wire [13:0] addr, input wire [7:0] data,
    output wire [4:0] rd, output wire [31:0] lba, output wire [5:0] blocks,
    output wire hold, output wire [4:0] present,
    input wire [2:0] choice, input wire [7:0] latch, fade_latch,
    input wire cs, rnw, input wire [1:0] dsn, input wire [23:1] bus_addr,
    input wire [7:0] bus_data, output wire gate, output wire [7:0] native_latch, idle,
    input wire pause, cen_sample, cen_frame, output wire [2:0] active,
    output wire [15:0] rate, output wire playing, sample_vld,
    output wire signed [15:0] audio_l, audio_r
);
    wire [7:0] prefetch;
    wire admitted, issue, play, stop, fade, suppress;
    wire [15:0] lookup, level, stops, tail;
    wire [127:0] entry;
    wire [2:0] action, replay_action;
    wire finished, request, accept, done, failed, store;
    wire [2:0] bank;
    wire [13:0] page;
    wire [10:0] word_addr;
    wire [63:0] word_data;
    reg [7:0] replay_cue;
    // A suppressed native command cannot be recovered by muting the PCM.
    // Keep the route through a request for Original. Only a new music post
    // or stop can hand ownership back to the native sound CPU.
    reg suppressed, latched_gate;
    reg [2:0] routed;
    wire [7:0] available={2'b0,present,1'b0};
    wire transport_reset=powerup || reset || !armed || hold;
    wire [2:0] selected=choice!=0 ? choice : routed;
    wire enabled=choice!=0 && admitted && !transport_reset;
    wire replay=enabled && routed!=choice && available[routed] && suppressed &&
        !finished && !play && !stop && !fade && replay_action[2] && replay_action[0];
    wire start=(enabled && play) || replay;
    wire [2:0] route=start ? choice : routed;
    wire [7:0] cue=lookup[7:0];
    cps_early_disk #(.BOOT_LIMIT(BOOT_LIMIT),.READ_LIMIT(READ_LIMIT)) disk(
        .reset(powerup),.choice(selected),.read_replay(!play),.*);
    cps_early_bus commands(.reset(transport_reset),.addr(bus_addr),.data(bus_data),
        .gate(suppress),.native_latch(),.*);
    // The latch may sit unchanged for many frames. Keep the decision made
    // at its accepted edge, even if the user changes the menu meanwhile.
    assign gate=qsound || issue ? enabled && suppress :
        !transport_reset && admitted && latched_gate && latch==cue;
    assign native_latch=gate && !qsound ? idle : latch;
    always @(posedge clk) begin
        if(transport_reset || !admitted) latched_gate<=0;
        else if(issue) latched_gate<=enabled && suppress;
        if(transport_reset || stop) begin
            routed<=0; suppressed<=0;
        end else if(start) begin
            routed<=choice;
            if(!replay) begin replay_cue<=cue; suppressed<=suppress; end
        end else if(play || finished || !available[routed]) begin
            routed<=0; suppressed<=0;
        end else if(fade) suppressed<=0;
    end
    // A posted play takes priority over a menu replay. Capture its slot,
    // tail and controls with the RAM address, before the next bus change.
    reg [2:0] next_route;
    reg next_start, next_halt, next_fade;
    reg [15:0] next_tail, next_level;
    always @(posedge clk) begin
        next_route<=route;
        next_start<=start && !transport_reset;
        next_halt<=transport_reset || stop || route==0 || (play && !enabled);
        next_tail<=tail;
        next_fade<=fade && !transport_reset;
        next_level<=level;
    end
    cps_early_playback playback(.reset(transport_reset),.choice(next_route),
        .play(next_start),.halt(next_halt),.tail(next_tail),
        .fade(next_fade),.level(next_level),.*);
endmodule
