// vera65_ym.v - YM2151 (IKAOPM, BSD-2, Raki) of the VERA-compatible extension, on the UNGATED clk25.
// phiM = 3.579545 MHz (the X16's) as a clock enable of clk25 = 3600/143 MHz: a 32-bit phase accumulator,
// average 3,579,545.0 Hz, jitter one clk25 (39.7 ns).  Adapted from x16-k325t sys/x16_ym.v.
//
// Bus: the same request / ready toggle handshake as vera65_bus (requester clock clk_req = pixelclock).
// IKAOPM (FULLY_SYNCHRONOUS) re-synchronises CS/RD/WR/A0/D with two flip-flops; a write is held in
// one shared bus latch until IKAOPM moves it into its address / data register at a phi1 edge (phi1 =
// phiM / 2, 559 ns), 1..1.5 phi1 periods after the write was seen (IKAOPM_reg.v areg/dreg_rq_synced1).
// A second write before that would overwrite the latch.  So every access holds its strobe STROBE clk25
// and the next access starts no earlier than SPACE clk25 after the previous one started: 32 clk25 =
// 1.27 us >= 1.5 phi1 + synchroniser (0.92 us).  (An X16 at 8 MHz spaces two YM writes by >= 7 cycles =
// 0.875 us.)  Writes are posted (acknowledged at the start), a read is acknowledged with the data
// sampled at the end of its strobe (the status register: busy = bit 7, timer flags).
`default_nettype none

module vera65_ym #(
    parameter [31:0]  PHASE_INC = 32'd610690585,   // round(2^32 * 3.579545 MHz / (3600/143 MHz))
    parameter integer STROBE    = 8,
    parameter integer SPACE     = 32
) (
    input  wire        clk25,
    input  wire        rst,            // clk25 level (synchronised machine reset)
    // requester side
    input  wire        clk_req,
    input  wire        req_toggle,
    input  wire        req_we,
    input  wire        req_a0,
    input  wire  [7:0] req_d,
    output reg         rdy_toggle = 1'b0,
    output reg   [7:0] rdata = 8'h00,
    // clk25
    output wire        irq_n,
    output reg signed [15:0] left = 16'sd0,
    output reg signed [15:0] right = 16'sd0,
    output reg         sample_strobe = 1'b0    // one clk25: a new {left, right} pair
);
    reg [31:0] ph = 32'd0;
    reg        phim_en = 1'b0;
    always @(posedge clk25) {phim_en, ph} <= {1'b0, ph} + {1'b0, PHASE_INC};

    // ---- bus FSM (clk25)
    (* ASYNC_REG = "TRUE" *) reg [1:0] req_s = 2'b00;
    reg        req_done = 1'b0, ack25 = 1'b0;
    reg  [7:0] rdata25 = 8'h00;
    reg        cs = 1'b0, we = 1'b0, a0 = 1'b0;
    reg  [7:0] d = 8'h00;
    reg  [7:0] cnt = 8'd0;          // clocks since the strobe started (saturates)
    wire [7:0] q;
    always @(posedge clk25) begin
        req_s <= {req_s[0], req_toggle};
        if (cnt != 8'hFF) cnt <= cnt + 8'd1;
        if (cs && cnt == STROBE - 1) begin
            cs <= 1'b0;
            if (!we) begin rdata25 <= q; ack25 <= req_done; end
        end
        if (!cs && cnt >= SPACE - 1 && req_s[1] != req_done) begin
            req_done <= req_s[1];
            cs <= 1'b1; we <= req_we; a0 <= req_a0; d <= req_d; cnt <= 8'd0;
            if (req_we) ack25 <= req_s[1];   // posted write
        end
    end
    (* ASYNC_REG = "TRUE" *) reg [1:0] ack_s = 2'b00;
    always @(posedge clk_req) begin
        ack_s <= {ack_s[0], ack25};
        if (ack_s[1] != rdy_toggle) begin rdy_toggle <= ack_s[1]; rdata <= rdata25; end
    end

    wire signed [15:0] l, r;
    wire ls, rs;
    IKAOPM #(.FULLY_SYNCHRONOUS(1), .FAST_RESET(1), .USE_BRAM(0)) opm(
        .i_EMUCLK(clk25), .i_phiM_PCEN_n(!phim_en), .i_IC_n(!rst), .o_phi1(),
        .i_CS_n(!cs), .i_RD_n(!(cs && !we)), .i_WR_n(!(cs && we)), .i_A0(a0),
        .i_D(d), .o_D(q), .o_D_OE(), .o_CT2(), .o_CT1(), .o_IRQ_n(irq_n),
        .o_SH1(), .o_SH2(), .o_SO(),
        .o_EMU_R_SAMPLE(rs), .o_EMU_L_SAMPLE(ls), .o_EMU_R_EX(), .o_EMU_L_EX(),
        .o_EMU_R(r), .o_EMU_L(l));
    reg signed [15:0] l_new = 16'sd0;
    always @(posedge clk25) begin
        sample_strobe <= 1'b0;
        if (ls) l_new <= l;
        if (rs) begin left <= l_new; right <= r; sample_strobe <= 1'b1; end
    end
endmodule

`default_nettype wire
