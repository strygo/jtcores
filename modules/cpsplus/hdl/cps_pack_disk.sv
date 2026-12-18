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
    Date: 18-12-2026 */

// CPS+ 2.0 loose-file transport over the HPS disks 1..SLOTS.
//
// Boot: once every wanted disk is mounted (or the mount wait runs out),
// admit the launcher's slots in slot order through cps_pack_admit: page 0,
// then the index pages it asks for. The game is held until this finishes.
//
// Play: one transaction at a time.
//   * A row fetch reads the row's index page (verified against the index
//     page CRC that admission checked) and returns the 16-byte row.
//   * An audio page for the cache is checked against its CRC32 from the
//     index pages. A failure removes the slot until relaunch or a game
//     reset (R1) and is reported to the controller (X17).
// Only one index page is kept on chip, tagged by slot and page.
//
// Slow and stuck reads. The read request is a level that the HPS polls,
// and its reply carries no tag, so a read is never abandoned while its
// reply can still arrive: a late reply is used as it is. A read that has
// no reply after READ_LIMIT clocks (8 s at 96 MHz) means the disk is
// stuck. That covers SD write stalls and a USB drive spinning up (a few
// seconds) with margin; waiting only delays the switch to the original
// music, while giving up early would silence a working session.
//   * Stuck during play: every slot fails (X17), so the controller returns
//     to Original, and every later request fails at once.
//   * Stuck during boot: the slots admitted so far are dropped too, so the
//     session starts with no slot (STATUS "no media").
//   * A relaunch while a reply is pending waits for it (DRAIN, the game is
//     held) before the next boot reads anything. If the disk was already
//     stuck, the boot ends at once with no slot.
//   * The request stays posted until the HPS takes it; once the late reply
//     drains, the disk is usable again from the next relaunch or reset.
// The read clock stops while the HPS sends a download (host_busy): it
// serves no disk then.
module cps_pack_disk #(
    parameter integer SLOTS=6, BOOT_LIMIT=192000000, READ_LIMIT=768000000
)(
    input wire clk, powerup,
    input wire relaunch,                   // new ROM or new launcher
    input wire soft_reset,                 // game reset: failed slots come back
    input wire host_busy,                  // the HPS is sending a download
    input wire armed, input wire [SLOTS:1] wanted, input wire native_ready,
    input wire [SLOTS:1] mounted, input wire [63:0] size,
    input wire [SLOTS:1] ack, input wire wr, input wire [13:0] addr, input wire [7:0] data,
    output reg [SLOTS:1] rd, output wire [31:0] lba, output wire [5:0] blocks,
    output wire hold, output reg booted, output reg [SLOTS:1] admitted,
    // Admission (addr and data pass through).
    output reg adm_start, output reg [2:0] adm_slot, output wire [27:0] disk_size,
    output wire disk_large,
    input wire want, input wire [3:0] want_page,
    output wire page_begin, beat_admit, output reg page_end,
    input wire adm_done, input wire [5:0] adm_rule,
    output wire [2:0] d_slot, output wire [2:0] d_page,
    input wire [3:0] d_first, d_end, input wire [27:0] d_size, input wire [31:0] d_page_crc,
    input wire [SLOTS*13-1:0] rows_all,
    // Row fetch.
    input wire row_req, input wire [2:0] row_slot, input wire [12:0] row_cmd,
    output reg row_ready, row_fail, output reg [127:0] row, output wire [12:0] row_got, output wire [2:0] row_got_slot,
    // Audio pages for the cache.
    input wire request, input wire [2:0] bank, input wire [13:0] page,
    output wire accept, output reg done, failed,
    output wire store, output wire [10:0] word_addr, output wire [63:0] word_data,
    // A slot whose read failed.
    output reg fail_wr, output reg [2:0] fail_slot,
    // Why each slot is out: its admission rule, or R_R1, R_P4 or R_READ
    // for a failure in play. Cleared by a relaunch (a reset clears play).
    output wire [SLOTS*6-1:0] why_all,
    output wire stuck_out
);
    function automatic [31:0] crc(input [31:0] prev, input [7:0] b);
        integer i;
        begin
            crc=prev ^ {24'b0,b};
            for(i=0;i<8;i=i+1)
                crc=(crc>>1) ^ (crc[0] ? 32'hedb88320 : 32'b0);
        end
    endfunction

`include "cps_rules.svh"
    // Not a contract rule: a transfer that failed or never answered.
    localparam [5:0] R_READ=6'd63;
    localparam [1:0] K_ADMIT=0, K_REFILL=1, K_AUDIO=2;
    localparam [3:0] IDLE=0, WAIT_ACK=1, RECEIVE=2, TAIL=3, VERIFY=4, CHECK=5, STUCK=6,
                     ISSUE=7, AWAIT=8, ROW=9, ROW_Q=10, ADDRESS=11, EXPECT=12, EXPECT_Q=13,
                     BOOT=14, DRAIN=15;
    reg [3:0] state;
    reg [1:0] kind;
    reg [2:0] owner;
    reg [SLOTS:1] mounted_d, seen, tried, dead;
    reg [63:0] sizes[1:SLOTS];
    reg [5:0] adm_why[1:SLOTS], run_why[1:SLOTS];
    wire [SLOTS:1] arrivals=mounted & ~mounted_d;
    reg [27:0] boot_ticks;
    reg [29:0] read_ticks;
    reg [13:0] transfer, number;
    reg [14:0] useful, received;
    reg [31:0] digest, expected;
    reg [55:0] collect;
    reg [2:0] tail_ticks;
    reg bad, job_bad;
    // The one cached index page.
    reg cached;
    reg [2:0] tag_slot, tag_page, k;
    reg [14:0] crc_offset;
    // Pending row fetch.
    reg row_pend, rowjob;
    reg [2:0] rslot;
    reg [12:0] rcmd, wcmd;
    // The HPS bus: a posted read and its reply.
    reg pend, pend_acked, stuck;
    reg [2:0] pend_slot;
    integer s;

    function automatic [12:0] rows_of(input [2:0] q); rows_of=rows_all[(q-1)*13+:13]; endfunction
    genvar g;
    generate for(g=1;g<=SLOTS;g=g+1) begin : g_why
        assign why_all[(g-1)*6+:6]=adm_why[g]!=0 ? adm_why[g] : run_why[g];
    end endgenerate
    assign stuck_out=stuck;
    assign d_slot=owner;
    assign row_got=wcmd;
    assign row_got_slot=owner;
    assign d_page=k;
    assign disk_size=sizes[adm_slot][27:0];
    assign disk_large=|sizes[adm_slot][63:28];
    assign hold=armed && !booted;
    assign lba={12'b0,transfer,6'b0};
    wire [14:0] rounded=(useful+15'd255) & 15'h7f00;
    assign blocks=rounded[13:8]-1'b1;
    wire beat=wr && (state==RECEIVE || state==TAIL || (state==WAIT_ACK && ack[owner]));
    assign beat_admit=beat && kind==K_ADMIT;
    assign page_begin=state==ISSUE && kind==K_ADMIT;
    assign store=beat && kind==K_AUDIO && &addr[2:0];
    assign word_addr=addr[13:3];
    assign word_data={data,collect};
    wire live=booted && armed;
    assign accept=(state==IDLE || state==STUCK) && live && !row_pend && request && bank!=0;
    // Next slot to admit: the lowest wanted, mounted slot not yet tried.
    wire [SLOTS:1] todo=wanted & seen & ~tried;
    reg [2:0] next_slot;
    always @* begin
        next_slot=0;
        for(s=SLOTS;s>=1;s=s-1) if(todo[s]) next_slot=s[2:0];
    end
    wire mounts_done=(seen & wanted)==wanted || {4'd0,boot_ticks}>=BOOT_LIMIT-1;
    // Failed slots wait here to be reported, one a clock.
    reg [SLOTS:1] report;
    reg [2:0] next_report;
    always @* begin
        next_report=0;
        for(s=SLOTS;s>=1;s=s-1) if(report[s]) next_report=s[2:0];
    end
    wire timeout=pend && {6'd0,read_ticks}>=READ_LIMIT-1;

    // Index page memory: rows of 16 bytes, written as a refill arrives.
    reg [127:0] pool[0:1023];
    reg [119:0] shift;
    reg [9:0] p_raddr;
    reg [127:0] p_q;
    reg p_we;
    reg [9:0] p_waddr;
    reg [127:0] p_wdata;
    always @(posedge clk) begin
        if(beat && kind==K_REFILL) shift<={data,shift[119:8]};
        p_we<=beat && kind==K_REFILL && &addr[3:0];
        p_waddr<=addr[13:4];
        p_wdata<={data,shift};
        if(p_we) pool[p_waddr]<=p_wdata;
        p_q<=pool[p_raddr];
    end

    // A page's last byte must arrive before VERIFY samples the digest.
    reg invalid;
    always @(posedge clk)
        if(state==VERIFY)
            invalid<=bad || received!=rounded ||
                (kind==K_REFILL && ~digest!=d_page_crc) ||
                (kind==K_AUDIO && ~digest!=expected && `CPS_ON(R_R1));

    // A failed slot: out until relaunch or reset, reported once.
    task automatic lose(input [2:0] q, input [5:0] why);
        begin
            if(!dead[q]) begin
                dead[q]<=1; report[q]<=1;
                if(run_why[q]==0) run_why[q]<=why;
            end
        end
    endtask

    always @(posedge clk) begin
        mounted_d<=mounted;
        adm_start<=0; page_end<=0; done<=0; failed<=0; fail_wr<=0;
        row_ready<=0; row_fail<=0;
        if(row_req) begin row_pend<=1; rslot<=row_slot; rcmd<=row_cmd; end
        for(s=1;s<=SLOTS;s=s+1) if(arrivals[s]) begin
            seen[s]<=1;
            sizes[s]<=size;
            // A disk that changes after boot is gone until relaunch.
            if(booted && admitted[s] && !dead[s]) begin dead[s]<=1; report[s]<=1; end
        end
        if(next_report!=0) begin
            fail_wr<=1; fail_slot<=next_report; report[next_report]<=0;
        end
        if(beat) begin
            if(received!={1'b0,addr} || received>=rounded) bad<=1;
            received<=received+1'b1;
            if(received<useful) digest<=crc(digest,data);
            collect<={data,collect[55:8]};
        end
        // The bus: the request stays posted until the HPS takes it, and the
        // reply ends when its ACK falls, whatever the state machine does.
        if(host_busy) read_ticks<=0;
        else if(pend && !timeout) read_ticks<=read_ticks+1'b1;
        if(pend) begin
            if(ack[pend_slot]) begin pend_acked<=1; rd<=0; end
            else if(pend_acked) pend<=0;
        end
        if(!pend && stuck && state!=STUCK) stuck<=0;
        if(powerup) begin
            state<=BOOT; rd<=0; pend<=0; pend_acked<=0; stuck<=0; read_ticks<=0;
        end
        if(powerup || relaunch) begin
            booted<=0; boot_ticks<=0; seen<=0; tried<=0; dead<=0; admitted<=0; report<=0;
            cached<=0; row_pend<=0; owner<=1; kind<=K_ADMIT; mounted_d<=0;
            for(s=1;s<=SLOTS;s=s+1) begin adm_why[s]<=0; run_why[s]<=0; end
            // A reply still on its way is drained before the next boot.
            if(!powerup) begin
                state<=!pend ? BOOT : stuck ? STUCK : DRAIN;
                if(pend && stuck) adm_why[pend_slot]<=R_READ;
            end
        end else begin
            if(soft_reset && booted && !(stuck && pend) && `CPS_ON(R_X18)) begin
                // A machine reset brings back every admitted slot (X18).
                dead<=0; stuck<=0; report<=0;
                for(s=1;s<=SLOTS;s=s+1) run_why[s]<=0;
                if(state==STUCK) state<=IDLE;
            end
            case(state)
            BOOT: if(armed && native_ready) begin
                boot_ticks<=boot_ticks+1'b1;
                if(mounts_done) begin
                    if(next_slot!=0) begin
                        owner<=next_slot; adm_slot<=next_slot; tried[next_slot]<=1;
                        job_bad<=0; adm_start<=1; state<=AWAIT;
                    end else begin
                        booted<=1; state<=IDLE;
                    end
                end
            end
            DRAIN: if(!pend) state<=BOOT;
            AWAIT: if(adm_done) begin
                admitted[owner]<=adm_rule==0 && !job_bad;
                adm_why[owner]<=adm_rule!=0 ? adm_rule : job_bad ? R_READ : 6'd0;
`ifdef SIMULATION
                $display("ADMIT %0d %0d", owner, job_bad ? 6'd63 : adm_rule);
`endif
                state<=BOOT;
            end else if(want) begin
                transfer<={10'd0,want_page};
                useful<=want_page==0 ? 15'd4096 : 15'd16384;
                kind<=K_ADMIT; state<=ISSUE;
            end
            IDLE: if(row_pend) begin
                row_pend<=0; rowjob<=1; owner<=rslot; wcmd<=rcmd; k<=rcmd[12:10]; state<=ROW;
            end else if(accept) begin
                rowjob<=0; owner<=bank; number<=page; state<=ADDRESS;
            end
            // ------------------------------------------------ row fetch
            ROW: if(dead[owner] || !admitted[owner]) begin
                row_fail<=1; state<=IDLE;
            end else if(cached && tag_slot==owner && tag_page==k) begin
                p_raddr<=wcmd[9:0]; state<=ROW_Q;
            end else begin
                transfer<={10'd0,d_first}+{11'd0,k}; useful<=15'd16384;
                kind<=K_REFILL; cached<=0; state<=ISSUE;
            end
            ROW_Q: state<=EXPECT_Q;   // the pool read lands next cycle
            // ---------------------------------------------- audio pages
            ADDRESS: begin
                crc_offset<={rows_of(owner),2'b0}+{1'b0,number}-{11'd0,d_end};
                if(dead[owner] || !admitted[owner] || number<{10'd0,d_end} ||
                   {number,14'd0}>={14'd0,d_size}) begin
                    failed<=1; state<=IDLE;
                    if(admitted[owner]) lose(owner, R_READ);
                end else state<=EXPECT;
            end
            EXPECT: begin
                k<=crc_offset[14:12];
                if(cached && tag_slot==owner && tag_page==crc_offset[14:12]) begin
                    p_raddr<=crc_offset[11:2]; state<=ROW_Q;
                end else begin
                    transfer<={10'd0,d_first}+{11'd0,crc_offset[14:12]}; useful<=15'd16384;
                    kind<=K_REFILL; cached<=0; state<=ISSUE;
                end
            end
            EXPECT_Q: begin
                if(rowjob) begin
                    row<=p_q; row_ready<=1; state<=IDLE;
                end else begin
                    expected<=p_q[crc_offset[1:0]*32+:32];
                    transfer<=number; kind<=K_AUDIO;
                    useful<=number==d_size[27:14] ? {1'b0,d_size[13:0]} : 15'd16384;
                    state<=ISSUE;
                end
            end
            // ---------------------------------------------- transfers
            ISSUE: begin
                read_ticks<=0; received<=0; bad<=0; digest<='1;
                rd<={{SLOTS-1{1'b0}},1'b1} << (owner-1'b1);
                pend<=1; pend_acked<=0; pend_slot<=owner;
                state<=WAIT_ACK;
            end
            WAIT_ACK: if(ack[owner]) state<=RECEIVE;
            RECEIVE: if(!ack[owner]) begin tail_ticks<=4; state<=TAIL; end
            TAIL: if(tail_ticks==0) state<=VERIFY; else tail_ticks<=tail_ticks-1'b1;
            VERIFY: state<=CHECK;
            CHECK: case(kind)
                K_ADMIT: begin
                    if(bad || received!=rounded) job_bad<=1;
                    page_end<=1; state<=AWAIT;
                end
                K_REFILL: if(invalid) begin
                    // An index page that no longer matches its admitted CRC.
                    lose(owner, R_P4);
                    if(rowjob) row_fail<=1; else failed<=1;
                    state<=IDLE;
                end else begin
                    cached<=1; tag_slot<=owner; tag_page<=k;
                    state<=rowjob ? ROW : EXPECT;
                end
                default: begin
                    if(invalid) begin
                        failed<=1;
                        lose(owner, bad || received!=rounded ? R_READ : R_R1);
                    end else done<=1;
                    state<=IDLE;
                end
            endcase
            STUCK: begin
                booted<=1;
                if(row_pend) begin row_pend<=0; row_fail<=1; wcmd<=rcmd; owner<=rslot; end
                if(accept) failed<=1;
                for(s=1;s<=SLOTS;s=s+1) if(admitted[s]) lose(s[2:0], R_READ);
            end
            default: state<=STUCK;
            endcase
            // No reply within READ_LIMIT: the disk is stuck.
            // (The cores hold the game in reset while the slots boot.)
            if(timeout && !stuck) begin
                stuck<=1; state<=STUCK;
                if(state==DRAIN) begin
                    // The boot after a relaunch starts with no slot.
                    booted<=1; adm_why[pend_slot]<=R_READ;
                end else if(kind==K_ADMIT && !booted) begin
                    // Boot ends with no slot: the disk cannot serve the
                    // ones admitted so far either.
                    admitted<=0; booted<=1;
                    adm_why[owner]<=R_READ;
                end else if(state==WAIT_ACK || state==RECEIVE) begin
                    if(rowjob) row_fail<=1; else failed<=1;
                end
            end
        end
    end
endmodule
