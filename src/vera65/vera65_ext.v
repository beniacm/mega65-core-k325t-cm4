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
//   $DF44 LEVEL    gain of the extension's sound in the MEGA65 mix: LEVEL / 16 x the X16 core's HDMI level
//                  (16 = the same level, default; 8 = -6 dB, 4 = -12 dB, 0 = mute; up to 255 = +23.5 dB, saturating)
//   $DF45 ID       (read) $56 ("V")      $DF46 VERSION (read) $03 (= has TURBO)
//   $DF47-$DF4A    (read) the current mix value, L / R 16-bit signed (reading $DF47 takes it)
//   $DF4B TURBO    bit 0 = turbo access mode (read / write; 0 after every reset and while the
//                  extension is off); bits 7..1 read 0, reserved
//   $DF4C GEOMETRY bit 0: 0 = pixel-exact, 640 pixels centred with 40 black pixels each side (default),
//                  1 = VERA's 640 pixels stretched to the 720-pixel line (4:3); bit 1 (stretched
//                  only): 0 = blended (linear between the two neighbouring source pixels), 1 = sharp
//                  (nearest source pixel); takes effect at the next frame start; bits 7..2 read 0;
//                  0 after every reset.  $DF4D-$DF4F read 0
// With the extension enabled, the $DF40 part of slow_devices' SFX / OPL emulation (active only after
// $7FEFFFF.0 = 1) is hidden; $DF50 / $DF60 still reach slow_devices.
//
// Turbo access mode (vera65_turbo.v): with TURBO = 1, accesses to $DF20-$DF3F go through a 16-entry
// queue into VERA's internal bus at VERA's own minimum spacing; a write completes for the CPU as soon
// as it is queued, a read when VERA has acted on it after every queued write (correct, settled data).
// STATUS bit 3 = queued writes not yet executed.  With TURBO = 0 the queue is idle and VERA sees
// exactly the X16-timed accesses of vera65_bus; an X16-timed access waits until the queue is idle.
// A machine reset discards queued writes (a queued read answers $00); switching the extension off
// clears TURBO and lets the queue drain.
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
    parameter [23:0]  REL_R    = 24'd399200, // ungated clocks from the MEGA65 frame mark to the release (lead 2 lines)
    // turbo spacing in clk25 (vera65_turbo.v); other values only for the benches' failing controls
    parameter integer T_N_W = 2, T_N_R = 4, T_N_FX = 9, T_N_CTRL = 2, T_N_SPI = 2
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
    localparam [7:0] ID = 8'h56, VERSION = 8'h03;

    // =============================================================== enable / reset synchronisers
    reg en_px = 1'b0;
    always @(posedge clk_px) en_px <= enable_cpu;            // related clocks (one register)
    (* ASYNC_REG = "TRUE" *) reg [1:0] en25_s = 2'b00, en27_s = 2'b00, rst25_s = 2'b11, rstpx_s = 2'b11;
    always @(posedge clk25) begin en25_s <= {en25_s[0], enable_cpu}; rst25_s <= {rst25_s[0], !reset_n_cpu}; end
    always @(posedge clk27) en27_s <= {en27_s[0], enable_cpu};
    always @(posedge clk_px) rstpx_s <= {rstpx_s[0], !reset_n_cpu};
    wire rst25 = rst25_s[1], rstpx = rstpx_s[1];

    reg signed [15:0] hold_l = 16'sd0, hold_r = 16'sd0;   // the extension's current mix value (clk_cpu)
    reg        [31:0] mix_snap = 32'd0;                    // $DF47..$DF4A snapshot (clk_px)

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
    // wait_for: 1 VERA (X16-timed), 2 YM, 3 turbo read answer, 4 turbo entry waiting for queue space,
    // 5 X16-timed VERA access waiting until the turbo queue is idle
    reg  [2:0] wait_for = 3'd0;
    wire       v_rdy, y_rdy;
    wire [7:0] v_rdata, y_rdata;
    reg  [1:0] pic_mode = 2'd0;
    reg  [7:0] level = 8'd16;
    reg        turbo = 1'b0;                    // $DF4B bit 0
    reg  [1:0] geometry = 2'd0;                 // $DF4C bits 1..0
    wire [2:0] status_px;
    wire       tq_full_q, tq_idle, tq_rd_done;
`ifdef VERA65_CTL_NO_BACKPRESSURE
    wire       tq_full = 1'b0;          // failing control of the queue test only: no back-pressure
`else
    wire       tq_full = tq_full_q;
`endif
`ifdef VERA65_CTL_NO_IDLE_WAIT
    wire       tq_slow_ok = 1'b1;       // failing control of the turbo-off read-back test only
`else
    wire       tq_slow_ok = tq_idle;    // an X16-timed access starts only when the turbo queue is idle
`endif
    wire [7:0] tq_rd_data;
    wire       go_vera = go && (px_req_addr[7:5] == 3'b001);
    // push into the turbo queue: at go (payload still in px_req_*), or later from the held copy
    wire       tq_push = !rstpx && !tq_full && ((go_vera && turbo) || wait_for == 3'd4);
    wire       tq_we   = go ? px_req_write : t_we;
    wire [4:0] tq_a    = go ? px_req_addr[4:0] : v_a;
    wire [7:0] tq_d    = go ? px_req_wdata : t_d;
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
                v_a <= px_req_addr[4:0];
                if (turbo) begin
                    if (!tq_push) wait_for <= 3'd4;
                    else if (px_req_write) begin busy <= 1'b0; wait_for <= 3'd0; end   // posted
                    else wait_for <= 3'd3;
                end else if (tq_slow_ok) begin
                    v_tog <= !v_tog; wait_for <= 3'd1;
                end else
                    wait_for <= 3'd5;
            end else if (px_req_addr[7:1] == 7'b0100000) begin // $40/$41 YM
                y_a0 <= px_req_addr[0]; y_tog <= !y_tog; wait_for <= 3'd2;
            end else begin                                    // $42-$4F control / status
                busy <= 1'b0;
                case (px_req_addr[7:0])
                    8'h42: begin if (px_req_write) pic_mode <= px_req_wdata[1:0]; our_rdata <= {6'd0, px_req_write ? px_req_wdata[1:0] : pic_mode}; end
                    8'h43: our_rdata <= {4'd0, !tq_idle, status_px};
                    8'h44: begin if (px_req_write) level <= px_req_wdata; our_rdata <= px_req_write ? px_req_wdata : level; end
                    8'h45: our_rdata <= ID;
                    8'h46: our_rdata <= VERSION;
                    // $DF47-$DF4A (read): the extension's mix value (L low, L high, R low, R high, 16-bit signed,
                    // before LEVEL); reading $DF47 takes the snapshot (clk_cpu registers, related clocks)
                    8'h47: begin mix_snap <= {hold_r, hold_l}; our_rdata <= hold_l[7:0]; end
                    8'h48: our_rdata <= mix_snap[15:8];
                    8'h49: our_rdata <= mix_snap[23:16];
                    8'h4A: our_rdata <= mix_snap[31:24];
                    8'h4B: begin if (px_req_write) turbo <= px_req_wdata[0]; our_rdata <= {7'd0, px_req_write ? px_req_wdata[0] : turbo}; end
                    8'h4C: begin if (px_req_write) geometry <= px_req_wdata[1:0]; our_rdata <= {6'd0, px_req_write ? px_req_wdata[1:0] : geometry}; end
                    default: our_rdata <= 8'h00;
                endcase
            end
        end
        if (wait_for == 3'd1 && v_rdy == v_tog) begin busy <= 1'b0; wait_for <= 3'd0; our_rdata <= v_rdata; end
        if (wait_for == 3'd2 && y_rdy == y_tog) begin busy <= 1'b0; wait_for <= 3'd0; our_rdata <= y_rdata; end
        if (wait_for == 3'd3 && tq_rd_done) begin busy <= 1'b0; wait_for <= 3'd0; our_rdata <= tq_rd_data; end
        if (wait_for == 3'd4 && tq_push) begin
            if (t_we) begin busy <= 1'b0; wait_for <= 3'd0; end else wait_for <= 3'd3;
        end
        if (wait_for == 3'd5 && tq_slow_ok) begin v_tog <= !v_tog; wait_for <= 3'd1; end
        if (!en_px) turbo <= 1'b0;
        if (rstpx) begin
            pic_mode <= 2'd0; level <= 8'd16; turbo <= 1'b0; geometry <= 2'd0;
            if (wait_for == 3'd4) begin busy <= 1'b0; wait_for <= 3'd0; end   // the write is dropped
        end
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
    wire       vb_read, vb_write, vb_busy;
    wire [4:0] vb_a, vb_rdaddr, vb_wraddr;
    wire [7:0] vb_wrdata, vb_rddata;
    vera65_bus #(.STROBE(1), .GAP(VERA_GAP)) vbus(
        .clk_req(clk_px), .req_toggle(v_tog), .req_we(t_we), .req_a(v_a), .req_d(t_d),
        .rdy_toggle(v_rdy), .rdata(v_rdata),
        .clk25(clk25g), .bus_read(vb_read), .bus_write(vb_write), .bus_a(vb_a), .bus_rdaddr(vb_rdaddr),
        .bus_wraddr(vb_wraddr), .bus_wrdata(vb_wrdata), .bus_rddata(vb_rddata), .busy25(vb_busy));

    // turbo access mode: VERA's bus_a / rdaddr / wraddr / wrdata come from the queue engine while it
    // owns the bus (otherwise from vbus); the strobes bus_read / bus_write always come from vbus
    wire       vt_read, vt_write, vt_port_b, vt_spi_busy;
    wire [1:0] vt_fx_mode;
    wire [5:0] vt_dc_select;
    wire [4:0] vm_a, vm_rdaddr, vm_wraddr;
    wire [7:0] vm_wrdata;
    vera65_turbo #(.N_W(T_N_W), .N_R(T_N_R), .N_FX(T_N_FX), .N_CTRL(T_N_CTRL), .N_SPI(T_N_SPI)) vturbo(
        .clk_px(clk_px), .push(tq_push), .push_we(tq_we), .push_a(tq_a), .push_d(tq_d),
        .full(tq_full_q), .idle(tq_idle), .rd_done(tq_rd_done), .rd_data(tq_rd_data),
        .clk25(clk25g), .rst_in(!reset_n_cpu), .slow_busy(vb_busy),
        .slow_a(vb_a), .slow_rdaddr(vb_rdaddr), .slow_wraddr(vb_wraddr), .slow_wrdata(vb_wrdata),
        .bus_a(vm_a), .bus_rdaddr(vm_rdaddr), .bus_wraddr(vm_wraddr), .bus_wrdata(vm_wrdata),
        .bus_rddata(vb_rddata), .t_read(vt_read), .t_write(vt_write), .port_b(vt_port_b),
        .spi_busy(vt_spi_busy), .fx_mode(vt_fx_mode), .dc_select(vt_dc_select));

    wire [3:0]  vr, vg, vb;
    wire        vhs, vvs, vde, astb;
    wire [23:0] asl, asr;
    vera_top_t #(.RECONFIG_RESET(1)) vera(.clk25(clk25g), .ext_reset(!reset_n_cpu),
        .bus_read(vb_read), .bus_write(vb_write), .bus_a(vm_a), .bus_rdaddr(vm_rdaddr),
        .bus_wraddr(vm_wraddr), .bus_wrdata(vm_wrdata), .bus_rddata(vb_rddata), .extbus_irq_n(virq_n),
        .t_read(vt_read), .t_write(vt_write), .t_port_b(vt_port_b), .t_spi_busy(vt_spi_busy),
        .t_fx_mode(vt_fx_mode), .t_dc_select(vt_dc_select),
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
    reg  [1:0] geo27_a = 2'd0, geo27 = 2'd0, geof = 2'd0;   // GEOMETRY: two stages, then per frame
    wire       exact = !geof[0];             // GEOMETRY bit 0 = 0: pixel-exact (the published picture)
    // 4:3 (GEOMETRY bit 0 = 1): output pixel n = 0..719 shows source position 8 n / 9 = s0 + k / 9 (s0 = floor(8 n / 9),
    // k = 8 n mod 9 = 0, 8, 7, ..., 1, 0, ...): blended = round(17 ((9 - k) src[s0] + k src[s0 + 1]) / 9) per 4-bit
    // component (exact nearest, no tie possible), sharp = 17 src[s0]; src[640] = src[639].  The line buffer is read
    // two pixels ahead (x2): src[s0 + 1] for pixel n, src[s0] is kept from the read before (h).  xpos = the
    // pixel index in the NTSC line (858 clocks; set to 1 after each DE rise, wrapping through the vertical
    // blanking, where lcnt saturates); reads for x2 = 857, 0, 1, 2 fall before this line's DE rise and take
    // the next line (vline + 1).  VERA's picture is shown only in the NTSC raster.
    reg  [9:0] xpos = 10'd0;
    wire [9:0] x2   = (xpos >= 10'd856) ? xpos - 10'd856 : xpos + 10'd2;
    reg  [9:0] s0 = 10'd0;
    reg  [3:0] kk = 4'd0;
    wire       start = (x2 == 10'd0);
    wire       adv   = start || (kk != 4'd0);
    wire [9:0] s0n   = start ? 10'd0 : s0 + {9'd0, kk != 4'd0};
    wire [3:0] kn    = (start || kk == 4'd0) ? (start ? 4'd0 : 4'd8) : kk - 4'd1;
    wire [9:0] a43   = (x2 == 10'd857) ? 10'd0 : (s0n == 10'd639) ? 10'd639 : s0n + 10'd1;
    wire [1:0] l43   = (x2 <= 10'd2 || x2 == 10'd857) ? vline[1:0] + 2'd1 : vline[1:0];
    reg [11:0] rq_prev = 12'd0, h = 12'd0;
    reg  [3:0] k1 = 4'd0;
    reg        adv1 = 1'b0;
    (* use_dsp = "no" *) reg [7:0] or8 = 8'd0, og8 = 8'd0, ob8 = 8'd0;   // small constant products: LUTs
    wire [11:0] hn = adv1 ? rq_prev : h;
    wire [3:0] kw  = geof[1] ? 4'd0 : k1;        // sharp: weight 0 on the next pixel
    function [7:0] blend(input [3:0] a, input [3:0] b, input [3:0] k);
        reg [11:0] n;
        reg [24:0] q;
        begin
            n = 12'd17 * ((4'd9 - k) * a + k * b);                       // <= 2295
            q = ({13'd0, n} + 25'd4) * 25'd7282;                          // (n + 4) / 9 = (n + 4) * 7282 / 65536, exact here
            blend = q[23:16];
        end
    endfunction
    always @(posedge clk27) begin
        avail_s <= {avail_s[0], avail25};
        mode27_a <= pic_mode; mode27 <= mode27_a;   // quasi-static register, two stages
        geo27_a <= geometry; geo27 <= geo27_a;
        // the switch takes effect in the vertical blanking (more than a line without DE), so every
        // active frame comes from one source and one geometry
        if (!vin_de && gap > 11'd900) begin
            show <= en27_s[1] && mode27 == 2'd1 && avail_s[1];
            geof <= geo27;
        end
        rq <= exact ? lbuf[{vline[1:0], vx}] : lbuf[{l43, a43}];
        rq_in <= next_x >= 10'd40 && next_x < 10'd680;
        xpos <= (vin_de && !de27_d) ? 10'd1 : (xpos == 10'd857) ? 10'd0 : xpos + 10'd1;
        s0 <= s0n; kk <= kn;
        rq_prev <= rq; k1 <= kn; adv1 <= adv;
        h <= hn;
        or8 <= blend(hn[11:8], rq[11:8], kw);
        og8 <= blend(hn[7:4],  rq[7:4],  kw);
        ob8 <= blend(hn[3:0],  rq[3:0],  kw);
    end
    wire [7:0] pr = exact ? (rq_in ? {rq[11:8], rq[11:8]} : 8'd0) : or8;
    wire [7:0] pg = exact ? (rq_in ? {rq[7:4],  rq[7:4]}  : 8'd0) : og8;
    wire [7:0] pb = exact ? (rq_in ? {rq[3:0],  rq[3:0]}  : 8'd0) : ob8;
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
    // The MEGA65 side takes one sample per tick of the board top's sample counter (sample_toggle,
    // clk_cpu).  That counter is NOT exactly 48 kHz (47,943 Hz at 40.5 MHz, 47,957 Hz at 54 MHz: it does
    // not count in the tick cycle), so everything here is paced by that tick (ctick, synchronised into
    // clk25): the YM resampler computes the value at each tick, the VERA-side FIFO is popped at each tick,
    // and the result goes to clk_cpu as one held value per tick (toggle handshake), never through a FIFO
    // that could run full.  [v2 ran its own exact 48 kHz and an 8-entry FIFO towards clk_cpu: the FIFO ran
    // full every ~70 ms and the reader read the slot being overwritten -> torn samples = the clicks.]
    // VERA side (clk25g): psg + pcm (17 bits) x 2 = the X16 mix weight, resampled at instants that are
    // uniform in VERA's time (a 32-bit phase accumulator, nominal 47,950 Hz of real time on average, the
    // stop included), trimmed by +-1/2048 from the FIFO's fill level (once per frame) so it follows the tick's real rate.
    (* ASYNC_REG = "TRUE" *) reg [2:0] st25_s = 3'b000;
    reg        ctick = 1'b0;
    always @(posedge clk25) begin
        st25_s <= {st25_s[1:0], sample_toggle};
        ctick  <= st25_s[2] != st25_s[1];
    end

    wire signed [17:0] v2l = {asl[23:7], 1'b0}, v2r = {asr[23:7], 1'b0};
    localparam [31:0] INC_G = 32'd8196123;   // round(2^32 * 47950 / (3600/143 MHz * 525/526)): NTSC lock
    localparam [31:0] INC_U = 32'd8180541;   // round(2^32 * 47950 / (3600/143 MHz)): ungated
    reg  [31:0] gacc = 32'd0;
    reg  [1:0]  trim = 2'd0;                 // 0 nominal, 1 faster, 2 slower
    wire [31:0] g_inc = gate_mode ? INC_G : INC_U;
    wire [31:0] g_step = (trim == 2'd1) ? g_inc + (g_inc >> 11) : (trim == 2'd2) ? g_inc - (g_inc >> 11) : g_inc;
    reg         gtick = 1'b0;
    reg  [4:0]  vf_w = 5'd0;
    reg  [4:0]  vf_r_p = 5'd0;               // (clk25 register, the same clock family as clk25g)
    wire [4:0]  vf_lvl = vf_w - vf_r_p;
    always @(posedge clk25g) begin
        {gtick, gacc} <= {1'b0, gacc} + {1'b0, g_step};
        // the trim is decided once per VERA frame, at a fixed point of it (2 clocks after VERA's vsync rose), so
        // it never changes inside a frame and VERA's one-line stop (the level dips by 1.5) cannot modulate it
        if (gcnt_r == 24'd2) trim <= (vf_lvl >= 5'd10) ? 2'd2 : (vf_lvl <= 5'd6) ? 2'd1 : 2'd0;
    end
    wire               vrs_stb;
    wire signed [18:0] vrs_l, vrs_r;
    vera65_rs #(.W(18), .KQ(32'd1048576), .YM_ROM(0)) vrs(.clk(clk25g), .in_strobe(astb), .in_l(v2l), .in_r(v2r),
        .out_tick(gtick), .out_strobe(vrs_stb), .out_l(vrs_l), .out_r(vrs_r));
    // FIFO gated -> ungated (one clock, the writer stops with VERA): 16 entries
    reg signed [18:0] vf_l [0:15];
    reg signed [18:0] vf_r [0:15];
    always @(posedge clk25g) if (vrs_stb) begin vf_l[vf_w[3:0]] <= vrs_l; vf_r[vf_w[3:0]] <= vrs_r; vf_w <= vf_w + 5'd1; end

    wire               yrs_stb;
    wire signed [16:0] yrs_l, yrs_r;
    vera65_rs #(.W(16), .KQ(32'd1192755), .YM_ROM(1)) yrs(.clk(clk25), .in_strobe(ystb), .in_l(yl), .in_r(yr),
        .out_tick(ctick), .out_strobe(yrs_stb), .out_l(yrs_l), .out_r(yrs_r));

    // mix at each tick: VERA's resampled sample (FIFO, kept around 8 deep) + YM, as the X16 mixer
    reg        vf_run = 1'b0;
    reg signed [18:0] vcur_l = 0, vcur_r = 0;
    reg signed [15:0] mix_l = 0, mix_r = 0;
    reg        mix_t = 1'b0;                 // toggles when mix_l / mix_r are new (held until the next tick)
    reg        mix_stb = 1'b0;
    function signed [15:0] sat16(input signed [20:0] v);
        sat16 = (v > 21'sd32767) ? 16'sd32767 : (v < -21'sd32768) ? -16'sd32768 : v[15:0];
    endfunction
    // (signed operands throughout: a concatenation is unsigned and would make >>> a logical shift)
    wire signed [20:0] vsum_l = $signed({{2{vcur_l[18]}}, vcur_l}) + $signed({{4{yrs_l[16]}}, yrs_l});
    wire signed [20:0] vsum_r = $signed({{2{vcur_r[18]}}, vcur_r}) + $signed({{4{yrs_r[16]}}, yrs_r});
    // the X16 core's output stage (x16-k325t k325t/rtl/x16_audio_out.v): the sum at gain 1, then the
    // emulator's limiter (ceiling 29204 = -1 dBFS: fast gain cut, slow recovery) -- LEVEL 16 = that level
    wire               lim_stb;
    wire signed [15:0] lim_l, lim_r;
    vera65_limiter #(.IW(21), .MIX_SHIFT(0), .LIMIT(1), .CEIL(29204)) lim(.clk(clk25), .rst(rst25), .in_strobe(yrs_stb),
        .in_l(vsum_l), .in_r(vsum_r), .out_strobe(lim_stb), .out_l(lim_l), .out_r(lim_r), .limiting());
    always @(posedge clk25) begin
        mix_stb <= 1'b0;
        if (ctick) begin
            if (!vf_run) begin
                if (vf_lvl >= 5'd8) vf_run <= 1'b1;
            end else if (vf_lvl == 5'd0 || vf_lvl > 5'd15) begin
                vf_run <= 1'b0; vf_r_p <= vf_w;      // underflow / overflow (start-up, mode changes): refill
            end else begin
                vcur_l <= vf_l[vf_r_p[3:0]]; vcur_r <= vf_r[vf_r_p[3:0]]; vf_r_p <= vf_r_p + 5'd1;
            end
        end
`ifdef VERA65_AUDIO_CONTROL
        // failing control of the sound test only: VERA's latest raw sample, taken at real-time instants
        // (no resampling in VERA's time, no FIFO) -- must show VERA's one-line stops as a comb
        if (ctick) begin vcur_l <= {v2l[17], v2l}; vcur_r <= {v2r[17], v2r}; end
`endif
        if (lim_stb) begin mix_l <= lim_l; mix_r <= lim_r; mix_t <= !mix_t; mix_stb <= 1'b1; end
    end

    // to clk_cpu: the held mix value, taken two clk_cpu cycles after its toggle arrived (the value stays
    // unchanged until the next tick, ~20 us); the core's mixer takes it at its next tick (one sample late)
    (* ASYNC_REG = "TRUE" *) reg [1:0] mix_s = 2'b00;
    (* ASYNC_REG = "TRUE" *) reg [1:0] irq_s = 2'b11;
    reg        mix_sd = 1'b0, st_d = 1'b0;
    reg  [7:0] lvl_cpu = 8'd16;
    wire signed [24:0] gl = $signed(hold_l) * $signed({1'b0, lvl_cpu});
    wire signed [24:0] gr = $signed(hold_r) * $signed({1'b0, lvl_cpu});
    function signed [19:0] sat20(input signed [24:0] v);
        sat20 = (v > 25'sd524287) ? 20'sd524287 : (v < -25'sd524288) ? -20'sd524288 : v[19:0];
    endfunction
    always @(posedge clk_cpu) begin
        mix_s <= {mix_s[0], mix_t};
        mix_sd <= mix_s[1];
        if (mix_s[1] != mix_sd) begin hold_l <= mix_l; hold_r <= mix_r; end
        lvl_cpu <= level;                       // px register, quasi-static
        st_d <= sample_toggle;
        if (sample_toggle != st_d) begin
            aud_l <= enable_cpu ? sat20(gl) : 20'sd0;
            aud_r <= enable_cpu ? sat20(gr) : 20'sd0;
        end
        if (!enable_cpu) begin aud_l <= 20'sd0; aud_r <= 20'sd0; end
        irq_s <= {irq_s[0], irq25_n};
    end
    assign irq_n = !(enable_cpu && !irq_s[1]);
endmodule

`default_nettype wire
