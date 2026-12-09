// vera65_rs.v - polyphase windowed-sinc resampler (stereo) for the VERA-compatible extension.
// The FIR engine of x16-k325t's x16_audio_mix.v / audio_48k.v (our X16-compatible core), unchanged in
// structure, generalised: input period P clocks (KQ = round(2^16 * 8192 / P)), ROM selected by YM_ROM.
//   - in_strobe: a new input pair (in_l / in_r valid in the same clock); 64-entry history
//   - out_tick : an output instant; the value at (newest sample - 16 periods + clocks since it / P)
//                is computed from 32 taps x 2 neighbouring phases (33 phases, linear interpolation
//                between them), 128 MAC cycles per instant; out_strobe pulses when out_l / out_r are new.
// The position is exact to one clock: clocks since the newest input sample, in units of P.
// Latency 16 input periods.  Ticks must be at least 140 clocks apart.
`default_nettype none

module vera65_rs #(
    parameter integer W      = 18,             // input width (signed)
    parameter [31:0]  KQ     = 32'd1048576,     // 2^16 * 8192 / P  (P = 512: 1048576)
    parameter integer YM_ROM = 0                // 0: VERA-rate ROM (cutoff 22 kHz at 48,828 Hz), 1: YM ROM (21 kHz at 55,930 Hz)
) (
    input  wire                 clk,
    input  wire                 in_strobe,
    input  wire signed [W-1:0]  in_l, in_r,
    input  wire                 out_tick,
    output reg                  out_strobe = 1'b0,
    output reg  signed [W:0]    out_l = 0,
    output reg  signed [W:0]    out_r = 0
);
    reg signed [W-1:0] hl [0:63];
    reg signed [W-1:0] hr [0:63];
    reg [5:0] wp = 6'd0;
    reg [9:0] since = 10'd1023;
    integer i;
    initial for (i = 0; i < 64; i = i + 1) begin hl[i] = 0; hr[i] = 0; end
    always @(posedge clk) begin
        if (in_strobe) begin hl[wp] <= in_l; hr[wp] <= in_r; wp <= wp + 6'd1; since <= 10'd0; end
        else if (since != 10'd1023) since <= since + 10'd1;
    end

    reg [10:0] rom_a = 11'd0;
    wire signed [17:0] rom_q;
    generate if (YM_ROM) begin : g_ym
        vera65_fir_ym_rom coefs(.clk(clk), .a(rom_a), .q(rom_q));
    end else begin : g_vera
        vera65_fir_vera_rom coefs(.clk(clk), .a(rom_a), .q(rom_q));
    end endgenerate

    wire [41:0] pos_w = since * KQ;                  // Q16 of the position in 1/256 phase
    wire [25:0] pos_q8 = pos_w[41:16];
    wire [12:0] pos_c = (pos_q8 > 26'd8191) ? 13'd8191 : pos_q8[12:0];

    reg        run = 1'b0, ch = 1'b0, pass = 1'b0;
    reg [4:0]  j = 5'd0, p0 = 5'd0;
    reg [5:0]  base = 6'd0;
    reg [7:0]  a = 8'd0;
    reg        v1 = 1'b0, v2 = 1'b0, v3 = 1'b0, last1 = 1'b0, last2 = 1'b0, last3 = 1'b0;
    reg        ch1 = 1'b0, ch2 = 1'b0, ch3 = 1'b0, pass1 = 1'b0, pass2 = 1'b0, pass3 = 1'b0;
    reg signed [W-1:0] x1 = 0, x2 = 0;
    reg signed [W+17:0] prod = 0;
    reg signed [W+23:0] acc = 0;
    reg signed [W+7:0] y0l = 0, y1l = 0, y0r = 0, y1r = 0;
    reg        fin = 1'b0, fin_d = 1'b0;
    always @(posedge clk) begin
        if (out_tick && !run) begin
            run <= 1'b1; ch <= 1'b0; pass <= 1'b0; j <= 5'd0;
            base <= wp - 6'd1; p0 <= pos_c[12:8]; a <= pos_c[7:0];
        end else if (run) begin
            j <= j + 5'd1;
            if (j == 5'd31) begin
                pass <= !pass;
                if (pass) begin ch <= !ch; if (ch) run <= 1'b0; end
            end
        end
        rom_a <= {(run ? ({1'b0, p0} + {5'd0, pass}) : 6'd0), 5'd0} + {6'd0, (run ? j : 5'd0)};
        v1 <= run; last1 <= run && j == 5'd31; ch1 <= ch; pass1 <= pass;
        x1 <= ch ? hr[base - {1'b0, j}] : hl[base - {1'b0, j}];
        v2 <= v1; last2 <= last1; ch2 <= ch1; pass2 <= pass1; x2 <= x1;
        v3 <= v2; last3 <= last2; ch3 <= ch2; pass3 <= pass2;
        prod <= x2 * rom_q;
        fin <= 1'b0;
        if (v3) begin
            if (last3) begin
                if (!ch3 && !pass3) y0l <= (acc + prod + 32768) >>> 16;
                if (!ch3 &&  pass3) y1l <= (acc + prod + 32768) >>> 16;
                if ( ch3 && !pass3) y0r <= (acc + prod + 32768) >>> 16;
                if ( ch3 &&  pass3) begin y1r <= (acc + prod + 32768) >>> 16; fin <= 1'b1; end
                acc <= 0;
            end else acc <= acc + prod;
        end
    end
    // interpolate between the two phases; the filter overshoots the input range by < 12 %: W+1 bits
    wire signed [W+8:0]  dlt_l = y1l - y0l, dlt_r = y1r - y0r;
    wire signed [W+17:0] il = dlt_l * $signed({1'b0, a});
    wire signed [W+17:0] ir = dlt_r * $signed({1'b0, a});
    wire signed [W+8:0]  fl = y0l + (il >>> 8), fr = y0r + (ir >>> 8);
    localparam signed [W+8:0] MAXV = (1 <<< W) - 1;
    function signed [W:0] clampw(input signed [W+8:0] v);
        clampw = (v > MAXV) ? MAXV[W:0] : (v < -MAXV) ? -MAXV[W:0] : v[W:0];
    endfunction
    always @(posedge clk) begin
        fin_d <= fin;
        out_strobe <= 1'b0;
        if (fin_d) begin
            out_strobe <= 1'b1;
            out_l <= clampw(fl); out_r <= clampw(fr);
        end
    end
endmodule

`default_nettype wire
