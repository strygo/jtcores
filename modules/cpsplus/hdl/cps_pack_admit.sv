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

// CPS+ 2.0 structural admission of one loose pack per job (contract.admit).
// The reader streams page 0 (the 4 KiB header) and then the index pages
// the CPS3 locator names. Rules are checked on the fly and the first
// failure is reported in the model's order. Rows are narrowed by the
// running set's target rules (X3) and written to the kind table:
//   play row  {1, suppress, one_shot}    other row {0, suppress, stop}
// The first admitted slot fixes the host's record layout (B4). The
// supplement's slot takes a pack of role 2 with that slot's fade law (C2).
module cps_pack_admit #(parameter integer SLOTS=6)(
    input wire clk, reset,
    input wire [1:0] family, input wire [127:0] set_name,
    input wire [15:0] space_id, input wire [23:0] mailbox_base,
    input wire start, input wire [2:0] slot, input wire [15:0] slot_id, input wire companion, supplement,
    input wire [27:0] disk_size, input wire disk_large,
    output reg want, output reg [3:0] want_page,
    input wire page_begin, beat, input wire [13:0] addr, input wire [7:0] data, input wire page_end,
    output reg done, output reg [6:0] rule,
    output reg kt_we, output reg [2:0] kt_slot, output reg [12:0] kt_row, output reg [2:0] kt_data,
    // Per-slot results, slot s at [s-1]. Control entries and page CRCs by port.
    output wire [SLOTS*13-1:0] rows_all, output wire [SLOTS*2-1:0] replay_all,
    output wire [SLOTS*16-1:0] stop_all, output wire [SLOTS*6-1:0] verbs_all,
    input wire [2:0] c_slot, input wire [4:0] c_idx, output wire [23:0] c_entry,
    input wire [2:0] d_slot, input wire [2:0] d_page,
    output wire [3:0] d_first, d_end, output wire [27:0] d_size, output wire d_xfade,
    output wire [31:0] d_page_crc,
    // Host record layout and directory (the first admitted slot).
    output reg have_host,
    output reg [4:0] h_cmd_hi, h_cmd_lo, h_arg_hi, h_arg_lo, h_arg_byte, h_hs,
    output reg [7:0] h_pending, h_ready, output reg [2:0] h_law,
    output reg [31:0] h_c1, h_c2, output reg [15:0] h_control,
    output reg [7:0] h_idle, h_block, output reg [3:0] h_frames,
    output reg [12:0] h_hold, output reg h_native, output reg [7:0] h_dialect,
    output reg [1:0] h_replay
);
`include "cps_rules.svh"
    function automatic [31:0] crc(input [31:0] prev, input [7:0] b);
        integer i;
        begin
            crc=prev ^ {24'b0,b};
            for(i=0;i<8;i=i+1) crc=(crc>>1) ^ (crc[0] ? 32'hedb88320 : 32'b0);
        end
    endfunction
    // x is a multiple of 9: 64 is 1 modulo 9, so fold four 6-bit digits.
    // The sum folds twice more the same way (64 = 1 mod 9) to at most 63.
    function automatic nine(input [23:0] x);
        reg [7:0] s;
        reg [6:0] t;
        reg [5:0] u;
        begin
            s={2'b0,x[5:0]}+{2'b0,x[11:6]}+{2'b0,x[17:12]}+{2'b0,x[23:18]};
            t={5'd0,s[7:6]}+{1'b0,s[5:0]};
            u=t[6] ? t[5:0]+6'd1 : t[5:0];
            nine=u==0 || u==9 || u==18 || u==27 || u==36 || u==45 || u==54 || u==63;
        end
    endfunction
    localparam CPS1=1;
    localparam IDLE=0, HEADER=1, COMPACT=2, INDEX=3, FINISH=4, FINISH2=5;
    reg [2:0] state;
    reg [2:0] job;
    reg [15:0] job_id;
    reg job_companion, job_supplement, fade_differs;
    reg [27:0] job_size;
    reg job_large;
    reg [6:0] rule_q;
    reg [3:0] page_no;
    // ------------------------------------------------------- header fields
    reg [31:0] magic, s1_sum, m1_sum, loc_magic, cpmd_tag, m1_crc, s1_crc, n32, lsize;
    reg [15:0] version, hsize, nverbs_lo, nverbs_hi, xfade, cpmd_ver, json_len, cstart, stop16, hold16;
    reg [31:0] trows;
    reg [63:0] data_offset, file_size;
    reg [31:0] latch, c1, c2;
    reg [7:0] o_hi, o_lo, o_ahi, o_alo, o_abyte, o_hs, pend, ready, law, dverb, dialect;
    reg [7:0] key, role, first, last_page, dver, nt, ns, nr, rep, idle, block, dflags;
    reg [31:0] idx_crc[0:7];
    reg [7:0] bytes[0:19];
    reg p5_entry, loc_tail, s2_reserved, json_tail, dir_reserved, m2_zero;
    reg [15:0] prev_cmd;
    reg [5:0] entries;
    // Directory.
    reg mt_hit; reg [5:0] mt_rule;           // first target failure (M2 or M6)
    reg m3_bad, m4_bad;
    reg [15:0] has_set;
    reg [127:0] prev_name;
    reg [3:0] run_target; reg run_found;
    reg [6:0] item;                          // set index
    reg [4:0] set_pos;                       // byte within a set record
    // At a set record's last byte, bytes[18-k] is name byte k.
    reg [127:0] name_le, name_be;
    reg record_nonzero;
    integer m;
    always @* begin
        record_nonzero=data!=0;
        for(m=0;m<16;m=m+1) begin
            name_le[m*8+:8]=bytes[18-m];
            name_be[(15-m)*8+:8]=bytes[18-m];
        end
        for(m=0;m<19;m=m+1) if(bytes[m]!=0) record_nonzero=1;
    end
    function automatic name_ok(input [127:0] n);
        integer q; reg ended;
        begin
            name_ok=n[7:0]!=0; ended=0;
            for(q=0;q<16;q=q+1)
                if(n[q*8+:8]==0) ended=1;
                else if(ended || !((n[q*8+:8]>="a" && n[q*8+:8]<="z") ||
                         (n[q*8+:8]>="0" && n[q*8+:8]<="9") || n[q*8+:8]=="_")) name_ok=0;
        end
    endfunction
    reg [2:0] tkey[0:15];
    reg [15:0] tspace[0:15];
    reg [12:0] tlast[0:15];
    reg tlast_ok[0:15];
    reg [12:0] r_first[0:31], r_last[0:31];
    reg [1:0] r_role[0:31];
    reg [3:0] r_target[0:31];
    // The running target's own rules, compacted after the header page.
    reg [12:0] t_first[0:31], t_last[0:31];
    reg [1:0] t_role[0:31];
    reg [5:0] t_count, t_at, scan;
    // ------------------------------------------------------------ rows
    reg [127:0] rw;
    reg [16:0] g;                            // offset within the index
    reg [12:0] c;
    reg row_ready;
    reg [127:0] row;
    reg [5:0] rowa, rowb;
    reg s2_tail, p4_bad;
    reg [31:0] digest;
    // ------------------------------------------------------- per-slot store
    reg [12:0] s_rows[1:SLOTS];
    reg [1:0] s_replay[1:SLOTS];
    reg [15:0] s_stop[1:SLOTS];
    reg [5:0] s_verbs[1:SLOTS];
    reg [3:0] s_first[1:SLOTS], s_end[1:SLOTS];
    reg [27:0] s_size[1:SLOTS];
    reg s_xfade[1:SLOTS];
    // Control maps and page CRCs of every slot, in block RAM: one write
    // port (fed from registers) and one registered read port each. Both
    // are written during admission only and read once the slots are live.
    (* ramstyle = "M10K, no_rw_check" *) reg [23:0] ctrl[0:255];
    (* ramstyle = "M10K, no_rw_check" *) reg [31:0] pcrc[0:63];
    reg ctrl_we=0, pcrc_we=0;
    reg [7:0] ctrl_wa;
    reg [5:0] pcrc_wa;
    reg [23:0] ctrl_wd, ctrl_q;
    reg [31:0] pcrc_wd, pcrc_q;
    always @(posedge clk) begin
        if(ctrl_we) ctrl[ctrl_wa]<=ctrl_wd;
        ctrl_q<=ctrl[{c_slot,c_idx}];
    end
    always @(posedge clk) begin
        if(pcrc_we) pcrc[pcrc_wa]<=pcrc_wd;
        pcrc_q<=pcrc[{d_slot,d_page}];
    end
    genvar gs;
    generate for(gs=1;gs<=SLOTS;gs=gs+1) begin: flat
        assign rows_all[(gs-1)*13+:13]=s_rows[gs];
        assign replay_all[(gs-1)*2+:2]=s_replay[gs];
        assign stop_all[(gs-1)*16+:16]=s_stop[gs];
        assign verbs_all[(gs-1)*6+:6]=s_verbs[gs];
    end endgenerate
    assign c_entry=ctrl_q;      // a clock after c_slot/c_idx
    assign d_first=s_first[d_slot];
    assign d_end=s_end[d_slot];
    assign d_size=s_size[d_slot];
    assign d_xfade=s_xfade[d_slot];
    assign d_page_crc=pcrc_q;   // a clock after d_slot/d_page

    // ----------------------------------------------------- derived values
    wire cps1=family==CPS1;
    wire [3:0] pages=last_page[3:0]-first[3:0];
    wire [31:0] audio_start={last_page[3:0],14'd0};
    wire [27:0] audio_bytes=lsize[27:0]-{last_page[3:0],14'd0};
    wire [14:0] audio_pages={1'b0,audio_bytes[27:14]}+{14'd0,|audio_bytes[13:0]};
    wire [17:0] used={1'b0,n32[12:0],4'd0}+{1'b0,audio_pages,2'd0};
    wire [15:0] limit=cps1 || o_hi==0 ? 16'h00ff : 16'hffff;
    wire [23:0] record=latch[23:0]-(cps1 ? 24'h800180 : family==2 ? 24'hf18000 : 24'h618000);
    wire [31:0] mailbox32={8'd0,mailbox_base};
    reg p6_ok;
    reg [7:0] fl[0:5];
    reg [5:0] fv;
    integer i, j;
    always @* begin
        // P6, QSound: cmd_lo and handshake always, the rest when present.
        fl[0]=o_lo; fl[1]=o_hs; fl[2]=o_hi; fl[3]=o_ahi; fl[4]=o_alo; fl[5]=o_abyte;
        fv={o_abyte!=0,o_alo!=0,o_ahi!=0,o_hi!=0,2'b11};
        p6_ok=dialect==0 && pend!=ready && (law<=4) && (law!=4 || c1!=0);
        for(i=0;i<6;i=i+1) if(fv[i]) begin
            if(fl[i]==0 || fl[i]>=8'h20 || !fl[i][0]) p6_ok=0;
            for(j=0;j<i;j=j+1) if(fv[j] && fl[i]==fl[j]) p6_ok=0;
        end
        if(cps1) p6_ok=(version==1 || dialect==1) && o_hi==0 && o_lo==1 && o_ahi==0 &&
                       o_alo==0 && o_abyte==0 && o_hs==0 && law==0;
    end
    // Header rules up to the locator geometry. Later ones need the index.
    wire p1=job_large || job_size<4096 || magic!=32'h41325043 || hsize!=16'h1000 ||
            (version!=1 && version!=2);
    wire p5=nverbs_hi!=0 || nverbs_lo>32 || cstart>limit || dverb!=0 || !p5_entry;
    wire p9w=xfade!=0 && xfade!=7200;
    wire s1=loc_magic!=32'h33535043 || ~s1_sum!=s1_crc;
    wire s2a=first!=(data_offset+64'd16383)>>14 || first==0 || last_page<=first ||
             {1'b0,last_page}>{1'b0,first}+9'd8 || n32==0 || n32>4608 || n32>trows || job_large ||
             lsize[31:28]!=0 || {4'd0,job_size}!=lsize || file_size!={32'd0,lsize} ||
             {last_page,14'd0}>=lsize || !loc_tail || !s2_reserved || role>2 ||
             (cps1 && n32>256);
    wire s2b=used>{1'b0,pages,14'd0} || !s2_tail;
    wire s4=job_id[15:8]!=0 || key!=job_id[7:0] || role[0]!=job_companion;
    wire role_differs=(role==2)!=job_supplement;
    wire m1=cpmd_tag!=32'h444d5043 || cpmd_ver!=3 || json_len==0 || json_len>1524 ||
            ~m1_sum!=m1_crc || !json_tail;
    wire m2a=dver!=1 || nt==0 || nt>16 || ns==0 || ns>48 || nr>32 || !dir_reserved || dflags[7:1]!=0;
    wire m5_dir=cps1 ?
        !((rep[3:0]==0 || rep[3:0]==2) && block>=cstart && idle>=cstart && cstart<=255 &&
          stop16!={8'd0,idle} && ((rep[3:0]==0)==(rep[7:4]==0)) && stop16<=255) :
        !((rep[3:0]==0 || rep[3:0]==1) && rep[7:4]==0 && idle==0 && block==0);
    wire m5_native=dflags[0] && (rep[3:0]!=0 || stop16!=0);
    wire m7=hold16!=0 && (cps1 || !hold16[0] || hold16>=16'h2000 ||
            ({8'd0,hold16}>=record && {8'd0,hold16}<record+24'h20));
    wire m6b=(has_set & ((17'd1<<nt)-1'b1))!=((17'd1<<nt)-1'b1);
    wire [2:0] run_key=tkey[run_target];
    wire b5=run_key!=job || tspace[run_target]!=space_id;
    wire b2=latch!=mailbox32;
    // B4: the host layout, idle code, hold byte and suppression owner.
    wire b4=have_host && (o_hi[4:0]!=h_cmd_hi || o_lo[4:0]!=h_cmd_lo || o_ahi[4:0]!=h_arg_hi ||
            o_alo[4:0]!=h_arg_lo || o_abyte[4:0]!=h_arg_byte || o_hs[4:0]!=h_hs ||
            pend!=h_pending || ready!=h_ready || dialect!=h_dialect || idle!=h_idle ||
            hold16!={3'd0,h_hold} || dflags[0]!=h_native);
    // C2: hosts fade every recording by the first admitted slot's law. Both
    // sides settle in the header page, long before the rule is taken.
    always @(posedge clk)
        fade_differs<=job_supplement && have_host && (law[2:0]!=h_law || c1!=h_c1 || c2!=h_c2);
    wire [5:0] header_rule=
        `CPS_ON(R_P1) && p1 ? R_P1 : `CPS_ON(R_P5) && p5 ? R_P5 : `CPS_ON(R_P6) && !p6_ok ? R_P6 :
        `CPS_ON(R_P9) && p9w ? R_P9 : `CPS_ON(R_S1) && s1 ? R_S1 : `CPS_ON(R_S2) && s2a ? R_S2 : R_NONE;
    wire [6:0] final_rule=
        `CPS_ON(R_P4) && p4_bad ? R_P4 : `CPS_ON(R_S2) && s2b ? R_S2 :
        `CPS_ON(R_C2) && role_differs ? R_C2 : `CPS_ON(R_S4) && s4 ? R_S4 :
        `CPS_ON(R_M1) && m1 ? R_M1 : `CPS_ON(R_M2) && m2a ? R_M2 : `CPS_ON(R_M2) && !m2_zero ? R_M2 :
        mt_hit && `CPS_ON(mt_rule) ? mt_rule : `CPS_ON(R_M3) && m3_bad ? R_M3 :
        `CPS_ON(R_M6) && m6b ? R_M6 : `CPS_ON(R_M4) && m4_bad ? R_M4 :
        `CPS_ON(R_M5) && m5_dir ? R_M5 : `CPS_ON(R_M5) && m5_native ? R_M5 : `CPS_ON(R_M7) && m7 ? R_M7 :
        rowa!=R_NONE && `CPS_ON(rowa) ? rowa : rowb!=R_NONE && `CPS_ON(rowb) ? rowb :
        `CPS_ON(R_B1) && !run_found ? R_B1 : `CPS_ON(R_B2) && b2 ? R_B2 :
        `CPS_ON(R_B5) && b5 ? R_B5 : `CPS_ON(R_B4) && b4 ? R_B4 :
        `CPS_ON(R_C2) && fade_differs ? R_C2 : R_NONE;

    // --------------------------------------------------- one row's checks
    wire [31:0] w0=row[31:0], w1=row[63:32], w2=row[95:64], w3=row[127:96];
    wire [7:0] rf=w3[31:24];
    wire [23:0] hi=w3[23:0], sz=w1[23:0], lo=w2[23:0];
    wire empty=w0==0 && w1==0 && w2==0 && hi==0;
    wire mono=rf[5], xf=rf[4];
    wire [1:0] loops=rf[7:6];
    wire [24:0] tail=xfade==7200 ? 25'd8100 : 25'd0;
    wire units=nine(sz) && nine(lo) && nine(hi) &&
        (mono ? !sz[0] && !lo[0] && !hi[0] : sz[1:0]==0 && lo[1:0]==0 && hi[1:0]==0);
    wire p7=empty ? rf[7:2]!=0 : rf[1] || w0==0 || w0[31:28]!=0 || w1[31] || w2[31];
    wire p9=!empty && !(w0[5:0]==0 && w0>=audio_start && {4'd0,w0}+{12'd0,sz}<={4'd0,lsize} &&
            sz!=0 && units && ((lo==0 && hi==0) || (lo<hi && hi<=sz)) && (loops==0 || hi!=0) &&
            (!xf || (!mono && xfade!=0 && {1'b0,hi}>{1'b0,lo}+tail && {1'b0,hi}+tail<={1'b0,sz})));
    wire one_shot=hi==0 || loops!=0;
    wire blocks=rf[0];
    wire leave=empty && rf[1:0]==0;
    // X3: the running target's rule for this row, if any.
    wire in_rule=t_at<t_count && c>=t_first[t_at] && c<=t_last[t_at];
    wire [2:0] raw_kind=empty ? {1'b0,rf[0],rf[1]} : {1'b1,rf[0],one_shot};
    wire [2:0] kind=in_rule && `CPS_ON(R_X3) ? (t_role[t_at]==2 ? 3'b001 : 3'b000) : raw_kind;

    wire [13:0] t_rel=addr-14'h810, r_rel=addr-14'h890;
    wire [3:0] t_idx=t_rel[6:3];
    wire [4:0] r_idx=r_rel[7:3];
    integer k;
    always @(posedge clk) begin
        kt_we<=0; done<=0; want<=0; ctrl_we<=0; pcrc_we<=0;
        if(reset) begin
            state<=IDLE; have_host<=0;
            for(k=1;k<=SLOTS;k=k+1) begin s_rows[k]<=0; s_replay[k]<=0; s_stop[k]<=0; s_verbs[k]<=0; end
        end else case(state)
            IDLE: if(start) begin
                job<=slot; job_id<=slot_id; job_companion<=companion; job_supplement<=supplement;
                job_size<=disk_size; job_large<=disk_large;
                state<=HEADER; page_no<=0; want<=1; want_page<=0;
                p5_entry<=1; loc_tail<=1; s2_reserved<=1; json_tail<=1; dir_reserved<=1; m2_zero<=1;
                mt_hit<=0; m3_bad<=0; m4_bad<=0; has_set<=0; prev_name<=0; run_found<=0;
                s1_sum<='1; m1_sum<='1; entries<=0; prev_cmd<=0; rowa<=R_NONE; rowb<=R_NONE;
                s2_tail<=1; p4_bad<=0; t_count<=0; t_at<=0; item<=0; set_pos<=0;
                for(k=0;k<16;k=k+1) tlast_ok[k]<=0;
                version<=0; magic<=0; hsize<=0;
            end
            HEADER: if(beat && addr<4096) begin
                // Assemble little-endian fields; keep the last 20 bytes.
                for(k=19;k>0;k=k-1) bytes[k]<=bytes[k-1];
                bytes[0]<=data;
                if(addr<16'h188) s1_sum<=crc(s1_sum,data);
                if(addr>=16'h20c) m1_sum<=crc(m1_sum,data);
                case(addr)
                    0,1,2,3: magic<={data,magic[31:8]};
                    4,5: version<={data,version[15:8]};
                    6,7: hsize<={data,hsize[15:8]};
                    16'h60,16'h61,16'h62,16'h63: trows<={data,trows[31:8]};
                    16'h6c,16'h6d,16'h6e,16'h6f,16'h70,16'h71,16'h72,16'h73: data_offset<={data,data_offset[63:8]};
                    16'h7c,16'h7d,16'h7e,16'h7f,16'h80,16'h81,16'h82,16'h83: file_size<={data,file_size[63:8]};
                    16'h8c,16'h8d,16'h8e,16'h8f: latch<={data,latch[31:8]};
                    16'h90: o_hi<=data; 16'h91: o_lo<=data; 16'h92: o_ahi<=data; 16'h93: o_alo<=data;
                    16'h94: o_abyte<=data; 16'h95: o_hs<=data; 16'h96: pend<=data; 16'h97: ready<=data;
                    16'h98: law<=data; 16'h99: dverb<=data;
                    16'h9a,16'h9b: cstart<={data,cstart[15:8]};
                    16'h9c,16'h9d,16'h9e,16'h9f: c1<={data,c1[31:8]};
                    16'ha0,16'ha1,16'ha2,16'ha3: c2<={data,c2[31:8]};
                    16'ha4,16'ha5: nverbs_lo<={data,nverbs_lo[15:8]};
                    16'ha6,16'ha7: nverbs_hi<={data,nverbs_hi[15:8]};
                    16'h128,16'h129: xfade<={data,xfade[15:8]};
                    16'h12a: dialect<=version>=2 ? data : 8'd0;
                    16'h150,16'h151,16'h152,16'h153: loc_magic<={data,loc_magic[31:8]};
                    16'h154: key<=data; 16'h155: role<=data; 16'h156: first<=data; 16'h157: last_page<=data;
                    16'h158,16'h159,16'h15a,16'h15b: n32<={data,n32[31:8]};
                    16'h15c,16'h15d,16'h15e,16'h15f: lsize<={data,lsize[31:8]};
                    16'h188,16'h189,16'h18a,16'h18b: s1_crc<={data,s1_crc[31:8]};
                    16'h200,16'h201,16'h202,16'h203: cpmd_tag<={data,cpmd_tag[31:8]};
                    16'h204,16'h205: cpmd_ver<={data,cpmd_ver[15:8]};
                    16'h206,16'h207: json_len<={data,json_len[15:8]};
                    16'h208,16'h209,16'h20a,16'h20b: m1_crc<={data,m1_crc[31:8]};
                    16'h800: dver<=data; 16'h801: nt<=data; 16'h802: ns<=data; 16'h803: nr<=data;
                    16'h804: rep<=data; 16'h805: idle<=data; 16'h806: block<=data; 16'h807: dflags<=data;
                    16'h808,16'h809: stop16<={data,stop16[15:8]};
                    16'h80a,16'h80b: hold16<={data,hold16[15:8]};
                    default: ;
                endcase
                // P5: control verb entries, strictly ascending, zero after.
                if(addr>=16'ha8 && addr<16'h128 && addr[1:0]==3) begin
                    if(entries<nverbs_lo && nverbs_hi==0 && nverbs_lo<=32) begin
                        if({bytes[1],bytes[2]}<cstart || {bytes[1],bytes[2]}>limit ||
                           (entries!=0 && {bytes[1],bytes[2]}<=prev_cmd) || data!=0 ||
                           !(bytes[0]==0 || (bytes[0]>=2 && bytes[0]<=7) || bytes[0]==15))
                            p5_entry<=0;
                        prev_cmd<={bytes[1],bytes[2]};
                        ctrl_we<=1; ctrl_wa<={job,entries[4:0]}; ctrl_wd<={bytes[1],bytes[2],bytes[0]};
                    end else if(data!=0 || bytes[0]!=0 || bytes[1]!=0 || bytes[2]!=0) p5_entry<=0;
                    entries<=entries+1'b1;
                end
                // Locator: index page CRCs, then zero up to the stream type.
                if(addr>=16'h160 && addr<16'h180 && addr[1:0]==3) begin
                    idx_crc[addr[4:2]]<={data,bytes[0],bytes[1],bytes[2]};
                    // The slot's page CRCs are only read once it is admitted.
                    pcrc_we<=1; pcrc_wa<={job,addr[4:2]}; pcrc_wd<={data,bytes[0],bytes[1],bytes[2]};
                    if({4'd0,addr[4:2]}>=last_page-first && {data,bytes[0],bytes[1],bytes[2]}!=0)
                        loc_tail<=0;
                end
                if(addr>=16'h180 && addr<16'h188 && data!=0) s2_reserved<=0;
                if(addr>=16'h20c && addr<16'h800 && addr>=16'h20c+json_len && data!=0) json_tail<=0;
                if(addr>=16'h80c && addr<16'h810 && data!=0) dir_reserved<=0;
                // Targets: 8 bytes each. M2 before M6 within one target.
                // At the last byte: bytes[6]=key, bytes[5]=0, ns={bytes[3],bytes[4]}.
                if(addr>=16'h810 && addr<16'h890 && addr[2:0]==7) begin
                    if({4'd0,t_idx}<nt) begin
                        tkey[t_idx]<=bytes[6][2:0];
                        tspace[t_idx]<={bytes[3],bytes[4]};
                        if(!mt_hit && (bytes[5]!=0 || bytes[2]!=0 || bytes[1]!=0 || bytes[0]!=0 || data!=0)) begin
                            mt_hit<=1; mt_rule<=R_M2;
                        end else if(!mt_hit && (bytes[6]==0 || bytes[6]>6)) begin
                            mt_hit<=1; mt_rule<=R_M6;
                        end
                    end else if(bytes[6]!=0 || bytes[5]!=0 || bytes[4]!=0 || bytes[3]!=0 ||
                                bytes[2]!=0 || bytes[1]!=0 || bytes[0]!=0 || data!=0) m2_zero<=0;
                end
                // Rules: u16 first, u16 last, role, target, u16 zero.
                if(addr>=16'h890 && addr<16'h990 && addr[2:0]==7) begin
                    if({3'd0,r_idx}<nr) begin
                        r_first[r_idx]<={bytes[5][4:0],bytes[6]};
                        r_last[r_idx]<={bytes[3][4:0],bytes[4]};
                        r_role[r_idx]<=bytes[2][1:0];
                        r_target[r_idx]<=bytes[1][3:0];
                        if({bytes[5],bytes[6]}>{bytes[3],bytes[4]} || {16'd0,bytes[3],bytes[4]}>=n32 ||
                           (bytes[2]!=1 && bytes[2]!=2) || bytes[1]>=nt || bytes[0]!=0 || data!=0 ||
                           (bytes[1]<16 && tlast_ok[bytes[1][3:0]] &&
                            {bytes[5],bytes[6]}<={3'd0,tlast[bytes[1][3:0]]}))
                            m4_bad<=1;
                        if(bytes[1]<16) begin
                            tlast[bytes[1][3:0]]<={bytes[3][4:0],bytes[4]};
                            tlast_ok[bytes[1][3:0]]<=1;
                        end
                    end else if(bytes[6]!=0 || bytes[5]!=0 || bytes[4]!=0 || bytes[3]!=0 ||
                                bytes[2]!=0 || bytes[1]!=0 || bytes[0]!=0 || data!=0) m2_zero<=0;
                end
                // Sets: 16-byte name, target, three zero bytes (20 bytes).
                if(addr>=16'h990 && addr<16'hd50) begin
                    set_pos<=addr==16'h990 || set_pos==19 ? (addr==16'h990 ? 5'd1 : 5'd0) : set_pos+1'b1;
                    if(addr!=16'h990 && set_pos==19) begin
                        item<=item+1'b1;
                        if({1'b0,item}<ns) begin
                            if(!name_ok(name_le) || name_be<=prev_name ||
                               bytes[2]>=nt || bytes[1]!=0 || bytes[0]!=0 || data!=0)
                                m3_bad<=1;
                            prev_name<=name_be;
                            if(bytes[2]<16) has_set[bytes[2][3:0]]<=1;
                            if(name_le==set_name && !run_found && bytes[2]<nt) begin
                                run_found<=1; run_target<=bytes[2][3:0];
                            end
                        end else if(record_nonzero) m2_zero<=0;
                    end
                end
                if(addr>=16'hd50 && data!=0) m2_zero<=0;
            end else if(page_end && state==HEADER) begin
                if(header_rule!=R_NONE) begin
                    rule<=header_rule; done<=1; state<=IDLE;
                end else begin
                    state<=COMPACT; scan<=0; t_count<=0;
                end
            end
            COMPACT: begin
                // Copy the running target's rules in file order.
                if(scan<{1'b0,nr[4:0]} && scan<32 && nr<=32) begin
                    if(run_found && r_target[scan[4:0]]==run_target) begin
                        t_first[t_count[4:0]]<=r_first[scan[4:0]];
                        t_last[t_count[4:0]]<=r_last[scan[4:0]];
                        t_role[t_count[4:0]]<=r_role[scan[4:0]];
                        t_count<=t_count+1'b1;
                    end
                    scan<=scan+1'b1;
                end else begin
                    state<=INDEX; page_no<=first[3:0]; want<=1; want_page<=first[3:0];
                    g<=0; c<=0; t_at<=0; digest<='1;
                end
            end
            INDEX: begin
                row_ready<=0;
                if(page_begin) digest<='1;
                if(beat) begin
                    digest<=crc(digest,data);
                    rw<={data,rw[127:8]};
                    if(g<{n32[12:0],4'd0}) begin
                        if(g[3:0]==15) begin row<={data,rw[127:8]}; row_ready<=1; end
                    end else if({1'b0,g}>=used && data!=0) s2_tail<=0;
                    g<=g+1'b1;
                end
                if(row_ready) begin
                    if(rowa==R_NONE && (p7 || p9)) rowa<=p7 ? R_P7 : R_P9;
                    if(rowb==R_NONE && ((!leave && {3'd0,c}>=cstart) || (dflags[0] && blocks)))
                        rowb<=!leave && {3'd0,c}>=cstart ? R_P8 : R_M5;
                    kt_we<=1;
                    kt_slot<=job; kt_row<=c;
                    kt_data<=kind;
                    if(in_rule && c==t_last[t_at]) t_at<=t_at+1'b1;
                    else if(t_at<t_count && c>t_last[t_at]) t_at<=t_at+1'b1;
                    c<=c+1'b1;
                end
                if(page_end) begin
                    if(~digest!=idx_crc[page_no-first[3:0]]) begin
                        p4_bad<=1; state<=FINISH;
                    end else if(page_no+1'b1==last_page[3:0]) state<=FINISH;
                    else begin
                        page_no<=page_no+1'b1; want<=1; want_page<=page_no+1'b1;
                    end
                end
            end
            // The rule is settled a clock before it is reported and applied.
            FINISH: if(!row_ready) begin rule_q<=final_rule; state<=FINISH2; end
            FINISH2: begin
                rule<=rule_q; done<=1; state<=IDLE;
                if(rule_q==R_NONE) begin
                    s_rows[job]<=n32[12:0];
                    s_replay[job]<=rep[1:0];
                    s_stop[job]<=stop16;
                    s_verbs[job]<=nverbs_lo[5:0];
                    s_first[job]<=first[3:0];
                    s_end[job]<=last_page[3:0];
                    s_size[job]<=lsize[27:0];
                    s_xfade[job]<=xfade!=0;
                    if(!have_host) begin
                        have_host<=1;
                        h_cmd_hi<=o_hi[4:0]; h_cmd_lo<=o_lo[4:0]; h_arg_hi<=o_ahi[4:0];
                        h_arg_lo<=o_alo[4:0]; h_arg_byte<=o_abyte[4:0]; h_hs<=o_hs[4:0];
                        h_pending<=pend; h_ready<=ready; h_law<=law[2:0]; h_c1<=c1; h_c2<=c2;
                        h_control<=cstart; h_idle<=idle; h_block<=block; h_frames<=rep[7:4];
                        h_hold<=hold16[12:0]; h_native<=dflags[0]; h_dialect<=dialect; h_replay<=rep[1:0];
                    end
                end
            end
            default: state<=IDLE;
        endcase
    end
endmodule
