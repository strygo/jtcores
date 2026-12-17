// Observe ownership even on Original. A voice stays with its last key-on
// through release. A new effect taking the channel clears its music tag.
module cps_early_voices(
    input wire clk, reset, replace_music, fm_wr, pcm_wr, fetch, ram_wr, ram_rd,
    input wire [2:0] driver,
    input wire [7:0] value, input wire [15:0] address, ix, iy,
    output wire [7:0] fm_mute, output wire [3:0] pcm_mute
);
    reg sync, muted, sample_writer;
    reg [7:0] fm_reg, fm;
    reg [3:0] pcm;
    // The 48-byte sequencer uses FM for music and a separate effects
    // bank. Its sample commands come directly from the game.
    wire wide=driver==2, dual_bank=driver==3, queued=driver==4;
    wire [15:0] channel={13'd0,value[2:0]};
    wire [15:0] music_ix=wide ? 16'hd100+(channel<<5)+(channel<<4) :
                           dual_bank ? 16'hd280+(channel<<5) : {8'hd3,value[2:0],5'd0};

    // One ownership bit per queued byte, following the sound CPU's own
    // producer and consumer addresses. A retry reads the same owner again.
    // The native ring is empty on reset. Each command overwrites its tag
    // before the consumer reads it, so the ring needs no bulk clear.
    (* ramstyle="MLAB" *) reg owners[0:255];
    reg [3:0] staged;
    reg copying, issuing;
    wire pair_byte=address[15:3]==13'h1a0c && address[0]; // D061/3/5/7
    wire ring=address[15:8]==8'hd5;
    always @(posedge clk) begin
        if(queued && ram_wr && ring) owners[address[7:0]]<=copying;
        if(reset || !queued) begin
            staged<=0; copying<=0; issuing<=0;
        end else begin
            if(ram_wr && pair_byte)
                staged[address[2:1]]<=ix=={10'h352,address[2:1],4'd0};
            if(ram_rd && pair_byte) copying<=staged[address[2:1]];
            if(ram_rd && ring) issuing<=owners[address[7:0]];
        end
    end
    integer i;
    assign fm_mute=muted ? fm : 0;
    assign pcm_mute=muted && !wide ? pcm : 0;
    always @(posedge clk) begin
        if(reset) begin
            sync<=0; muted<=0; fm_reg<=0; fm<=0; pcm<=0; sample_writer<=0;
        end else begin
            sync<=replace_music;
            muted<=sync;
            if(fm_wr && !address[0]) fm_reg<=value;
            if(fm_wr && address[0] && fm_reg==8 && |value[6:3])
                fm[value[2:0]]<=ix==music_ix;
            // Only second bytes select a channel. The direct driver's
            // 06F8 retry has lost IY, so retain the tag from 06DE.
            if(fetch) case(driver)
                1: sample_writer<=address==16'h06de;
                3: sample_writer<=address==16'h07b9 || address==16'h0808;
                4: sample_writer<=address==16'h053f;
                default: sample_writer<=0;
            endcase
            if(pcm_wr && sample_writer && address==16'hf002)
                for(i=0;i<4;i=i+1)
                    if(value[4+i]) pcm[i]<=queued ? issuing :
                        dual_bank ? ix=={9'h1a7,i[1:0],5'd0} :
                        iy=={10'h352,i[1:0],4'd0};
        end
    end
endmodule
