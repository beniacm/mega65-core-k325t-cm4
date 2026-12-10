// vera65_ext.v - VERA-compatible video + sound and a YM2151 as an extension of the MEGA65 core
// (QMTech K325T).  Off after every reset; XCTL2 bit 2 ($FFD71F1.2) turns it on.
//
// Registers (claimed only while enabled; the CPU reaches $DExx/$DFxx as slow-device addresses
// $7FFDExx/$7FFDFxx, visible while the SD sector buffer is not mapped, colour RAM is not at $DC00
// and the I/O mode is not the ethernet buffer):
//   $DF20-$DF3F  VERA's 32 registers, in the X16's order ($9F20-$9F3F there)
//   $DF40 / $DF41 YM2151 address / data (reads: status at either address)
//   $DF42 PICTURE  bits 1..0: 0 = VIC-IV (default), 1 = VERA, 2 / 3 reserved (read back, act as 0);
//                  takes effect at the next frame start; bits 7..2 read 0
//   $DF43 STATUS   (read) bit 0 = VERA picture available (NTSC raster and locked), bit 1 = NTSC raster
//                  (858 x 526), bit 2 = VERA picture shown now
//   $DF44 LEVEL    gain of the extension's sound in the MEGA65 mix, 16 = unity (default)
//   $DF45 ID       (read) $56 ("V")      $DF46 VERSION (read) $01      $DF47-$DF4F read 0
// With the extension enabled, slow_devices' SFX / OPL emulation registers $DF40/$DF50/$DF60 are hidden.
//
// Clocks: clk25 = 3600/143 MHz (exactly 400/429 of 27 MHz: one VERA line = one MEGA65 line).  VERA
// runs on clk25g = clk25 through a BUFGCE: in the MEGA65's NTSC raster (526 lines) its clock stops for
// one line per frame at the start of VERA's line 500, so VERA's 525-line frame stays aligned with the
// MEGA65's frame; the first stop after enabling / mode changes aligns it.  PAL: never stopped, no
// picture.  The YM, the mixer and the lock controller run on the ungated clk25.
`default_nettype none

module vera65_ext #(
    parameter integer VERA_GAP = 12,         // vera65_bus spacing: H1 minimum for VERA's fetch pipeline (GAP 12 converges, 10 does not)
    parameter [23:0]  HOLD_K   = 24'd7996,   // gated clocks from VERA's vsync rise to the stop point (sim: VERA y 500, x 0)
    parameter [23:0]  REL_R    = 24'd399200  // ungated clocks from the MEGA65 frame mark to the release (lead 2 lines)
) (
    input  wire        clk_px,
    input  wire        clk25_mmcm,           // for the BUFGCE
    input  wire        clk25,                // ungated (BUFG)
    input  wire        clk27,
    input  wire        clk_cpu,
    input  wire        enable_cpu,           // XCTL2 bit 2 (clk_cpu)
    input  wire        reset_n_cpu,          // machine reset (active low, clk_cpu)

    // slow-device bus: the CPU's request (CPU clock registers) and the board top's pixelclock copy
    input  wire        cpu_req_toggle,
    input  wire [27:0] cpu_req_addr,
    input  wire        px_req_toggle,
    input  wire        px_req_write,
    input  wire [27:0] px_req_addr,
    input  wire  [7:0] px_req_wdata,
    output wire        sd_req_toggle,        // to slow_devices
    input  wire        sd_rdy_toggle,        // from slow_devices
    input  wire  [7:0] sd_rdata,
    output wire        cpu_rdy_toggle,       // to the CPU
    output wire  [7:0] cpu_rdata,

    // video (clk27): the core's picture in, the picture to show out (combinational, same timing)
    input  wire        vin_de, vin_hs, vin_vs,
    input  wire  [7:0] vin_r, vin_g, vin_b,
    output wire        vout_de, vout_hs, vout_vs,
    output wire  [7:0] vout_r, vout_g, vout_b,

    // audio (clk_cpu): added to the core's mix; sample_toggle = the board top's 48 kHz sample toggle
    input  wire        sample_toggle,
    output reg signed [19:0] aud_l = 20'sd0,
    output reg signed [19:0] aud_r = 20'sd0,

    output wire        irq_n                 // clk_cpu, to the CPU's IRQ (AND)
);
    localparam [7:0] ID = 8'h56, VERSION = 8'h01;

    // =============================================================== enable / reset synchronisers
    reg en_px = 1'b0;
    always @(posedge clk_px) en_px <= enable_cpu;            // related clocks (one register)
    (* ASYNC_REG = "TRUE" *) reg [1:0] en25_s = 2'b00, en27_s = 2'b00, rst25_s = 2'b11, rstpx_s = 2'b11;
    always @(posedge clk25) begin en25_s <= {en25_s[0], enable_cpu}; rst25_s <= {rst25_s[0], !reset_n_cpu}; end
    always @(posedge clk27) en27_s <= {en27_s[0], enable_cpu};
    always @(posedge clk_px) rstpx_s <= {rstpx_s[0], !reset_n_cpu};
    wire rst25 = rst25_s[1], rstpx = rstpx_s[1];

    // =============================================================== slow-device claim (clk_px)
    // A request is new at the pixelclock edge where px_req_toggle takes the CPU's new toggle; its address
    // is the CPU's at that edge.  par: the number of claimed requests (mod 2), so slow_devices sees its
    // own requests only; busy: our claimed request is outstanding (the CPU's ready held back); sel: the
    // last request was ours (read data mux).  Never enabled since configuration: par = busy = sel = 0,
    // and slow_devices / the CPU see exactly the signals of the core without the extension.
    wire claim_now = en_px && (cpu_req_addr[27:8] == 20'h7FFDF) &&
                     (cpu_req_addr[7:0] >= 8'h20) && (cpu_req_addr[7:0] <= 8'h4F);
    wire new_req = cpu_req_toggle != px_req_toggle;
    reg par = 1'b0, busy = 1'b0, sel = 1'b0, go = 1'b0;
    reg [7:0] our_rdata = 8'h00;
    assign sd_req_toggle  = px_req_toggle ^ par;
    assign cpu_rdy_toggle = sd_rdy_toggle ^ par ^ busy;
    assign cpu_rdata      = sel ? our_rdata : sd_rdata;

    // dispatcher (the payload is in the px_req_* registers from the cycle after the claim)
    reg        v_tog = 1'b0, y_tog = 1'b0;
    reg        t_we = 1'b0;
    reg  [4:0] v_a = 5'd0;
    reg        y_a0 = 1'b0;
    reg  [7:0] t_d = 8'h00;
    reg  [1:0] wait_for = 2'd0;                 // 1 VERA, 2 YM
    wire       v_rdy, y_rdy;
    wire [7:0] v_rdata, y_rdata;
    reg  [1:0] pic_mode = 2'd0;
    reg  [7:0] level = 8'd16;
    wire [2:0] status_px;
    always @(posedge clk_px) begin
        go <= 1'b0;
        if (new_req) begin
            par <= par ^ claim_now;
            busy <= claim_now;
            sel <= claim_now;
            go <= claim_now;
        end
        if (go) begin
            t_we <= px_req_write; t_d <= px_req_wdata;
            if (px_req_addr[7:5] == 3'b001) begin              // $20-$3F VERA
                v_a <= px_req_addr[4:0]; v_tog <= !v_tog; wait_for <= 2'd1;
            end else if (px_req_addr[7:1] == 7'b0100000) begin // $40/$41 YM
                y_a0 <= px_req_addr[0]; y_tog <= !y_tog; wait_for <= 2'd2;
            end else begin                                    // $42-$4F control / status
                busy <= 1'b0;
                case (px_req_addr[7:0])
                    8'h42: begin if (px_req_write) pic_mode <= px_req_wdata[1:0]; our_rdata <= {6'd0, px_req_write ? px_req_wdata[1:0] : pic_mode}; end
                    8'h43: our_rdata <= {5'd0, status_px};
                    8'h44: begin if (px_req_write) level <= px_req_wdata; our_rdata <= px_req_write ? px_req_wdata : level; end
                    8'h45: our_rdata <= ID;
                    8'h46: our_rdata <= VERSION;
                    default: our_rdata <= 8'h00;
                endcase
            end
        end
        if (wait_for == 2'd1 && v_rdy == v_tog) begin busy <= 1'b0; wait_for <= 2'd0; our_rdata <= v_rdata; end
        if (wait_for == 2'd2 && y_rdy == y_tog) begin busy <= 1'b0; wait_for <= 2'd0; our_rdata <= y_rdata; end
        if (rstpx) begin pic_mode <= 2'd0; level <= 8'd16; end
    end

    // =============================================================== lock controller (clk25, ungated)
    reg        ce = 1'b1;
    wire       clk25g;
    vera65_gate gate(.clk_in(clk25_mmcm), .ce(ce), .clk_out(clk25g));

    // MEGA65 raster (clk27): line length, frame length, frame mark = first active line's DE rise
    reg        de27_d = 1'b0, mark27 = 1'b0, ntsc27 = 1'b0;
    reg [19:0] fcnt = 20'd0, flen = 20'd0;
    reg [10:0] lcnt = 11'd0, llen = 11'd0, gap = 11'd0;
    reg  [9:0] hcnt = 10'd0;                    // pixel within the line, 0 at DE rise
    reg  [9:0] vline = 10'd0;                   // active line index
    always @(posedge clk27) begin
        de27_d <= vin_de;
        fcnt <= (fcnt == 20'hFFFFF) ? fcnt : fcnt + 20'd1;
        lcnt <= (lcnt == 11'h7FF) ? lcnt : lcnt + 11'd1;
        if (!vin_de) gap <= (gap == 11'h7FF) ? gap : gap + 11'd1;
        hcnt <= (hcnt == 10'h3FF) ? hcnt : hcnt + 10'd1;   // saturates: no stale in-range value before a line
        if (vin_de && !de27_d) begin
            llen <= lcnt; lcnt <= 11'd1;
            hcnt <= 10'd1;
            vline <= vline + 10'd1;
            if (gap > 11'd1000) begin                        // first active line of a frame
                mark27 <= !mark27; flen <= fcnt; fcnt <= 20'd1; vline <= 10'd0;
                ntsc27 <= (fcnt == 20'd451308) && (llen == 11'd858);
            end
            gap <= 11'd0;
        end
    end

    (* ASYNC_REG = "TRUE" *) reg [2:0] mark_s = 3'b000;
    (* ASYNC_REG = "TRUE" *) reg [1:0] ntsc_s = 2'b00;
    reg  [23:0] mcnt = 24'hFFFFFF;               // ungated clocks since the mark
    reg  [23:0] gcnt_hold = 24'd0;
    reg  [23:0] hlen = 24'd0, hlen_last = 24'd0; // length of the current / last stop
    reg         gate_mode = 1'b0, locked = 1'b0, armed = 1'b1;
    wire [23:0] gcnt;                            // gated clocks since VERA's vsync rise (clk25g register)
    always @(posedge clk25) begin
        mark_s <= {mark_s[1:0], mark27};
        ntsc_s <= {ntsc_s[0], ntsc27};
        mcnt <= (mark_s[2] != mark_s[1]) ? 24'd0 : (mcnt == 24'hFFFFFF) ? mcnt : mcnt + 24'd1;
        gate_mode <= ntsc_s[1];
        if (ce) begin
            // this edge is a gated edge too: gcnt becomes gcnt + 1 now; stop right after reaching HOLD_K
            if (gate_mode && armed && gcnt == HOLD_K - 24'd1) begin ce <= 1'b0; hlen <= 24'd0; armed <= 1'b0; end
            if (gcnt != HOLD_K - 24'd1) armed <= 1'b1;
        end else begin
            hlen <= hlen + 24'd1;
            // release at the fixed point of the MEGA65 frame; give up after two frames (no raster)
            if ((gate_mode && mcnt == REL_R - 24'd1) || !gate_mode || hlen > 24'd900000) begin
                ce <= 1'b1; hlen_last <= hlen + 24'd1;
                locked <= gate_mode && (hlen + 24'd1 == 24'd800);
            end
        end
        if (!gate_mode) locked <= 1'b0;
    end

    // registered in clk25 before they cross: no combinational glitch reaches a synchroniser (VERA's
    // irq_n is a combinational reduction of its status and enable registers)
    reg avail25 = 1'b0, irq25_n = 1'b1;
    wire virq_n, yirq_n;
    always @(posedge clk25) begin
        avail25 <= gate_mode && locked;
        irq25_n <= virq_n & yirq_n;
    end

    // =============================================================== VERA (clk25g)
    wire       vb_read, vb_write;
    wire [4:0] vb_a, vb_rdaddr, vb_wraddr;
    wire [7:0] vb_wrdata, vb_rddata;
    vera65_bus #(.STROBE(1), .GAP(VERA_GAP)) vbus(
        .clk_req(clk_px), .req_toggle(v_tog), .req_we(t_we), .req_a(v_a), .req_d(t_d),
        .rdy_toggle(v_rdy), .rdata(v_rdata),
        .clk25(clk25g), .bus_read(vb_read), .bus_write(vb_write), .bus_a(vb_a), .bus_rdaddr(vb_rdaddr),
        .bus_wraddr(vb_wraddr), .bus_wrdata(vb_wrdata), .bus_rddata(vb_rddata), .busy25());

    wire [3:0]  vr, vg, vb;
    wire        vhs, vvs, vde, astb;
    wire [23:0] asl, asr;
    vera_top #(.RECONFIG_RESET(1)) vera(.clk25(clk25g), .ext_reset(!reset_n_cpu),
        .bus_read(vb_read), .bus_write(vb_write), .bus_a(vb_a), .bus_rdaddr(vb_rdaddr),
        .bus_wraddr(vb_wraddr), .bus_wrdata(vb_wrdata), .bus_rddata(vb_rddata), .extbus_irq_n(virq_n),
        .vga_r(), .vga_g(), .vga_b(), .vga_hsync(), .vga_vsync(),
        .spi_sck(), .spi_mosi(), .spi_miso(1'b1), .spi_ssel_n_sd(),
        .audio_lrck(), .audio_bck(), .audio_data(), .fpga_reconfigure(),
        .hdmi_r(vr), .hdmi_g(vg), .hdmi_b(vb), .hdmi_hsync(vhs), .hdmi_vsync(vvs), .hdmi_de(vde),
        .audio_sample_l(asl), .audio_sample_r(asr), .audio_sample_strobe(astb));

    // VERA's position: gated clocks since its vsync rose; its active line / pixel for the line buffer
    reg        vvs_d = 1'b0, vde_d = 1'b0;
    reg [23:0] gcnt_r = 24'd0;
    reg  [9:0] wx = 10'd0, wy = 10'd0;
    assign gcnt = gcnt_r;
    (* ram_style = "block" *) reg [11:0] lbuf [0:4095];
    always @(posedge clk25g) begin
        vvs_d <= vvs; vde_d <= vde;
        gcnt_r <= (vvs && !vvs_d) ? 24'd1 : (gcnt_r == 24'hFFFFFF) ? gcnt_r : gcnt_r + 24'd1;
        if (vvs && !vvs_d) wy <= 10'd0;
        else if (!vde && vde_d) wy <= wy + 10'd1;
        wx <= vde ? wx + 10'd1 : 10'd0;
        if (vde) lbuf[{wy[1:0], wx}] <= {vr, vg, vb};
    end

    // =============================================================== picture switch (clk27)
    (* ASYNC_REG = "TRUE" *) reg [1:0] avail_s = 2'b00;
    reg  [1:0] mode27_a = 2'd0, mode27 = 2'd0;
    reg        show = 1'b0;
    reg [11:0] rq = 12'd0;
    reg        rq_in = 1'b0;                     // the pixel read is inside VERA's 640 columns
    wire [9:0] next_x = hcnt + 10'd1;            // pixel index of the next clock's input pixel
    wire [9:0] vx = next_x - 10'd40;
    always @(posedge clk27) begin
        avail_s <= {avail_s[0], avail25};
        mode27_a <= pic_mode; mode27 <= mode27_a;   // quasi-static register, two stages
        // the switch takes effect in the vertical blanking (more than a line without DE), so every
        // active frame comes from one source
        if (!vin_de && gap > 11'd900)
            show <= en27_s[1] && mode27 == 2'd1 && avail_s[1];
        rq <= lbuf[{vline[1:0], vx}];
        rq_in <= next_x >= 10'd40 && next_x < 10'd680;
    end
    wire [7:0] pr = rq_in ? {rq[11:8], rq[11:8]} : 8'd0;
    wire [7:0] pg = rq_in ? {rq[7:4],  rq[7:4]}  : 8'd0;
    wire [7:0] pb = rq_in ? {rq[3:0],  rq[3:0]}  : 8'd0;
    assign vout_de = vin_de; assign vout_hs = vin_hs; assign vout_vs = vin_vs;
    assign vout_r = (show && vin_de) ? pr : vin_r;
    assign vout_g = (show && vin_de) ? pg : vin_g;
    assign vout_b = (show && vin_de) ? pb : vin_b;

    (* ASYNC_REG = "TRUE" *) reg [1:0] lock_px_s = 2'b00, ntsc_px_s = 2'b00, show_px_s = 2'b00;
    always @(posedge clk_px) begin
        lock_px_s <= {lock_px_s[0], avail25};
        ntsc_px_s <= {ntsc_px_s[0], ntsc27};
        show_px_s <= {show_px_s[0], show};
    end
    assign status_px = {show_px_s[1], ntsc_px_s[1], lock_px_s[1]};

    // =============================================================== YM (clk25, ungated)
    wire signed [15:0] yl, yr;
    wire ystb;
    vera65_ym ym(.clk25(clk25), .rst(rst25), .clk_req(clk_px), .req_toggle(y_tog), .req_we(t_we),
        .req_a0(y_a0), .req_d(t_d), .rdy_toggle(y_rdy), .rdata(y_rdata),
        .irq_n(yirq_n), .left(yl), .right(yr), .sample_strobe(ystb));

    // =============================================================== sound
    // VERA side (clk25g): psg + pcm (17 bits) x 2 = the X16 mix weight, resampled to 48 kHz instants
    // that are uniform in VERA's time: one per 75000/143 clocks ungated, per 19687500/37609 gated
    // clocks in the NTSC lock (= 48 kHz of real time on average, the stop included).
    wire signed [17:0] v2l = {asl[23:7], 1'b0}, v2r = {asr[23:7], 1'b0};
    reg  [25:0] gacc = 26'd0;
    wire [25:0] g_a = gate_mode ? 26'd19687500 : 26'd75000;
    wire [25:0] g_b = gate_mode ? 26'd37609    : 26'd143;
    reg         gtick = 1'b0;
    always @(posedge clk25g) begin
        gtick <= 1'b0;
        if (gacc + g_b >= g_a) begin gacc <= gacc + g_b - g_a; gtick <= 1'b1; end
        else gacc <= gacc + g_b;
    end
    wire               vrs_stb;
    wire signed [18:0] vrs_l, vrs_r;
    vera65_rs #(.W(18), .KQ(32'd1048576), .YM_ROM(0)) vrs(.clk(clk25g), .in_strobe(astb), .in_l(v2l), .in_r(v2r),
        .out_tick(gtick), .out_strobe(vrs_stb), .out_l(vrs_l), .out_r(vrs_r));
    // FIFO gated -> ungated (one clock, the writer stops with VERA): 16 entries
    reg signed [18:0] vf_l [0:15];
    reg signed [18:0] vf_r [0:15];
    reg  [4:0] vf_w = 5'd0;
    always @(posedge clk25g) if (vrs_stb) begin vf_l[vf_w[3:0]] <= vrs_l; vf_r[vf_w[3:0]] <= vrs_r; vf_w <= vf_w + 5'd1; end

    // ungated 48 kHz instants: one per 75000/143 clk25
    reg  [16:0] uacc = 17'd0;
    reg         utick = 1'b0;
    always @(posedge clk25) begin
        utick <= 1'b0;
        if (uacc + 17'd143 >= 17'd75000) begin uacc <= uacc + 17'd143 - 17'd75000; utick <= 1'b1; end
        else uacc <= uacc + 17'd143;
    end
    wire               yrs_stb;
    wire signed [16:0] yrs_l, yrs_r;
    vera65_rs #(.W(16), .KQ(32'd1192755), .YM_ROM(1)) yrs(.clk(clk25), .in_strobe(ystb), .in_l(yl), .in_r(yr),
        .out_tick(utick), .out_strobe(yrs_stb), .out_l(yrs_l), .out_r(yrs_r));

    // mix at each ungated instant: VERA's resampled sample (FIFO, kept 4..12 deep) + YM, as the X16 mixer
    reg  [4:0] vf_r_p = 5'd0;
    reg        vf_run = 1'b0;
    wire [4:0] vf_lvl = vf_w - vf_r_p;
    reg signed [18:0] vcur_l = 0, vcur_r = 0;
    reg signed [15:0] mix_l = 0, mix_r = 0;
    reg        mix_stb = 1'b0;
    function signed [15:0] sat16(input signed [20:0] v);
        sat16 = (v > 21'sd32767) ? 16'sd32767 : (v < -21'sd32768) ? -16'sd32768 : v[15:0];
    endfunction
    // (signed operands throughout: a concatenation is unsigned and would make >>> a logical shift)
    wire signed [20:0] vsum_l = $signed({{2{vcur_l[18]}}, vcur_l}) + $signed({{4{yrs_l[16]}}, yrs_l});
    wire signed [20:0] vsum_r = $signed({{2{vcur_r[18]}}, vcur_r}) + $signed({{4{yrs_r[16]}}, yrs_r});
    wire signed [20:0] ml = vsum_l >>> 3;
    wire signed [20:0] mr = vsum_r >>> 3;
    always @(posedge clk25) begin
        mix_stb <= 1'b0;
        if (utick) begin
            if (!vf_run) begin
                if (vf_lvl >= 5'd8) vf_run <= 1'b1;
            end else if (vf_lvl == 5'd0 || vf_lvl > 5'd15) begin
                vf_run <= 1'b0; vf_r_p <= vf_w;      // underflow / overflow: refill
            end else begin
                vcur_l <= vf_l[vf_r_p[3:0]]; vcur_r <= vf_r[vf_r_p[3:0]]; vf_r_p <= vf_r_p + 5'd1;
            end
        end
`ifdef VERA65_AUDIO_CONTROL
        // failing control of the sound test only: VERA's latest raw sample, taken at real-time instants
        // (no resampling in VERA's time, no FIFO) -- must show VERA's one-line stops as a comb
        if (utick) begin vcur_l <= {v2l[17], v2l}; vcur_r <= {v2r[17], v2r}; end
`endif
        if (yrs_stb) begin mix_l <= sat16(ml); mix_r <= sat16(mr); mix_stb <= 1'b1; end
    end

    // to clk_cpu: 8-entry FIFO with Gray pointers; the reader pops on each 48 kHz sample toggle
    reg signed [15:0] af_l [0:7];
    reg signed [15:0] af_r [0:7];
    reg  [3:0] aw_bin = 4'd0, aw_gray = 4'd0;
    always @(posedge clk25) if (mix_stb) begin
        af_l[aw_bin[2:0]] <= mix_l; af_r[aw_bin[2:0]] <= mix_r;
        aw_bin <= aw_bin + 4'd1; aw_gray <= (aw_bin + 4'd1) ^ ((aw_bin + 4'd1) >> 1);
    end
    (* ASYNC_REG = "TRUE" *) reg [3:0] awg_s0 = 4'd0, awg_s1 = 4'd0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] irq_s = 2'b11;
    reg  [3:0] ar_bin = 4'd0;
    reg        st_d = 1'b0, a_run = 1'b0;
    reg  [3:0] aw_c;
    integer k;
    always @(*) begin aw_c[3] = awg_s1[3]; for (k = 2; k >= 0; k = k - 1) aw_c[k] = aw_c[k + 1] ^ awg_s1[k]; end
    wire [3:0] a_lvl = aw_c - ar_bin;
    reg  [7:0] lvl_cpu = 8'd16;
    wire signed [24:0] gl = $signed(af_l[ar_bin[2:0]]) * $signed({1'b0, lvl_cpu});
    wire signed [24:0] gr = $signed(af_r[ar_bin[2:0]]) * $signed({1'b0, lvl_cpu});
    function signed [19:0] sat20(input signed [24:0] v);
        sat20 = (v > 25'sd524287) ? 20'sd524287 : (v < -25'sd524288) ? -20'sd524288 : v[19:0];
    endfunction
    always @(posedge clk_cpu) begin
        awg_s0 <= aw_gray; awg_s1 <= awg_s0;
        lvl_cpu <= level;                       // px register, quasi-static
        st_d <= sample_toggle;
        if (sample_toggle != st_d) begin
            if (!a_run) begin
                if (a_lvl >= 4'd4) a_run <= 1'b1;
            end else if (a_lvl == 4'd0 || a_lvl > 4'd8) begin
                a_run <= 1'b0;
            end else begin
                aud_l <= enable_cpu ? sat20(gl) : 20'sd0;
                aud_r <= enable_cpu ? sat20(gr) : 20'sd0;
                ar_bin <= ar_bin + 4'd1;
            end
            if (!a_run && a_lvl > 4'd8) ar_bin <= aw_c - 4'd4;
        end
        if (!enable_cpu) begin aud_l <= 20'sd0; aud_r <= 20'sd0; end
        irq_s <= {irq_s[0], irq25_n};
    end
    assign irq_n = !(enable_cpu && !irq_s[1]);
endmodule

`default_nettype wire
