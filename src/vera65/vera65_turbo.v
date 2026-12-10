// vera65_turbo.v - turbo access mode of the VERA-compatible extension (MEGA65 core, QMTech K325T).
//
// An opt-in fast path from the extension's dispatcher (pixelclock) into VERA's internal bus (VERA's
// clock).  It is used only while software has set TURBO ($DF4B bit 0); otherwise it is idle and VERA
// sees exactly the strobes of vera65_bus (the X16-timed path): t_read = t_write = 0, port_b = 0 and
// VERA's bus_* inputs come from vera65_bus.
//
// Dispatcher side (clk_px): entries {we, register, data} are pushed into a 16-entry queue in order.
// A write is complete for the CPU when it is in the queue (posted); a read's data comes back through
// rd_done / rd_data when VERA has acted on it, i.e. after every entry before it.  `idle`: every pushed
// entry has been executed and VERA's pipeline has settled (the X16-timed path may start again).
//
// VERA side (clk25 = VERA's gated clock): one entry per issue edge, as a one-clock act pulse
// (t_write / t_read into vera_top_t, address / data on VERA's bus_* inputs, which come from this
// engine while tsel = 1).  Spacing between act edges, by the class of earlier accesses (measured
// minimum of VERA's pipeline in the turbo study; each one clock less fails there):
//   any access   the next access 1 clock later at the earliest; after a CTRL ($05) write 2 (the
//                class decode of the next access must see the new DCSEL)
//   FETCH        DATA0/1 access or ADDRx write (FX address mode 0): a later write N_W, a later read
//                N_R clocks after it (VERA's fetch-ahead must have landed)
//   FX           an FX register (DCSEL >= 2, $09-$0C), or a DATA / ADDR access in an FX address mode:
//                every later access N_FX clocks after it (the affine helper's second fetch)
//   SPI          an access to SPIDATA ($1E) waits until the SPI shifter is idle, and comes 2 clocks
//                after the previous $1E access at the earliest (its busy flag is visible from then)
// The engine does not issue while vera65_bus has a strobe or its gap running (slow_busy).  A read
// samples VERA's register mux at its act edge, before VERA applies the read's side effects (as the
// X16 CPU latches the data bus at the end of its cycle).
// Done pointer: the issued pointer delayed by N_FX + 2 clocks (a shift register), i.e. every entry
// before it was issued at least N_FX clocks ago and VERA has finished with it.  It lags the write
// pointer by at most 16 queued + N_FX + 2 issued entries (plus a reset discard), well inside the 6-bit
// pointers, so `idle` (write pointer = done pointer) is exact.  [The first version set the done pointer only when the
// engine was quiet; a stream of more than 32 entries without a pause let it lag by 32 and alias
// (H4 toggle run: an X16-timed write started while turbo entries were still queued).]
// port_b = tsel: while the engine owns the bus, VERA's CPU interface uses VRAM port B and takes no
// renderer slots (vram_if_t).
//
// Machine reset (rst_in, synchronised to VERA's clock, the same as VERA's own reset input): queued
// entries are discarded (not issued); a discarded read is answered with $00.  Accesses issued before
// that stay executed.  The dispatcher pushes nothing while the CPU is in reset.
//
// Clock crossings (vera_clk25 <-> pixelclock, bounded by set_max_delay in the constraints): write
// pointer, issued pointer and done pointer in Gray code through 2 flip-flops; the queue memory
// (written in clk_px, read in clk25 only at entries whose write pointer has crossed); the read result
// as a toggle through 2 flip-flops with its data held in clk25 until the next read.
`default_nettype none

module vera65_turbo #(
    parameter integer N_W  = 2,
    parameter integer N_R  = 4,
    parameter integer N_FX = 9,
    parameter integer N_CTRL = 2,         // from a CTRL write to any access
    parameter integer N_SPI = 2           // from a $1E access to the next $1E access
) (
    // dispatcher side (clk_px)
    input  wire       clk_px,
    input  wire       push,               // only while !full
    input  wire       push_we,
    input  wire [4:0] push_a,
    input  wire [7:0] push_d,
    output wire       full,
    output wire       idle,
    output reg        rd_done = 1'b0,     // one clock: rd_data holds the answer of the read in flight
    output reg  [7:0] rd_data = 8'h00,

    // VERA side (clk25: VERA's clock)
    input  wire       clk25,
    input  wire       rst_in,             // machine reset (level, any clock)
    input  wire       slow_busy,          // vera65_bus busy25
    input  wire [4:0] slow_a,
    input  wire [4:0] slow_rdaddr,
    input  wire [4:0] slow_wraddr,
    input  wire [7:0] slow_wrdata,
    output wire [4:0] bus_a,
    output wire [4:0] bus_rdaddr,
    output wire [4:0] bus_wraddr,
    output wire [7:0] bus_wrdata,
    input  wire [7:0] bus_rddata,
    output reg        t_read  = 1'b0,
    output reg        t_write = 1'b0,
    output wire       port_b,
    input  wire       spi_busy,
    input  wire [1:0] fx_mode,
    input  wire [5:0] dc_select
);
    // pointers: 6 bits (16 entries; the done pointer may lag the write pointer by up to about 30)
    function [5:0] g2b(input [5:0] g);
        integer j;
        begin
            g2b[5] = g[5];
            for (j = 4; j >= 0; j = j - 1) g2b[j] = g2b[j + 1] ^ g[j];
        end
    endfunction
    function [5:0] b2g(input [5:0] b);
        b2g = b ^ (b >> 1);
    endfunction

    // ================================================================ queue + dispatcher side
    reg  [13:0] fmem [0:15];
    reg  [5:0]  wptr = 6'd0, wptr_g = 6'd0;
    reg  [5:0]  rptr_g = 6'd0, done_g = 6'd0;           // clk25
    (* ASYNC_REG = "TRUE" *) reg [5:0] rg_s0 = 6'd0, rg_s1 = 6'd0, dg_s0 = 6'd0, dg_s1 = 6'd0;
    wire [5:0]  rptr_px = g2b(rg_s1);
    wire [5:0]  done_px = g2b(dg_s1);
    assign full = (wptr - rptr_px) >= 6'd16;            // free space counted from the issued pointer
    assign idle = (wptr == done_px);

    reg        rd_tog25 = 1'b0;                         // clk25
    reg  [7:0] rd_data25 = 8'h00;                       // clk25, held until the next answer
    (* ASYNC_REG = "TRUE" *) reg [1:0] ack_s = 2'b00;
    reg        rd_seen = 1'b0;

    always @(posedge clk_px) begin
        rg_s0 <= rptr_g; rg_s1 <= rg_s0;
        dg_s0 <= done_g; dg_s1 <= dg_s0;
        ack_s <= {ack_s[0], rd_tog25};
        if (push) begin
            fmem[wptr[3:0]] <= {push_we, push_a, push_d};
            wptr   <= wptr + 6'd1;
            wptr_g <= b2g(wptr + 6'd1);
        end
        rd_done <= 1'b0;
        if (ack_s[1] != rd_seen) begin
            rd_seen <= ack_s[1];
            rd_done <= 1'b1;
            rd_data <= rd_data25;
        end
    end

    // ================================================================ engine (clk25)
    (* ASYNC_REG = "TRUE" *) reg [5:0] wg_s0 = 6'd0, wg_s1 = 6'd0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] rst_s = 2'b00;
    wire        flush   = rst_s[1];
    reg  [5:0]  rptr = 6'd0;
    wire [5:0]  wptr25  = g2b(wg_s1);
    wire        f_empty = (wptr25 == rptr);
    wire [13:0] head    = fmem[rptr[3:0]];
    wire [13:0] last    = fmem[wptr25[3:0] - 4'd1];     // a read can only be the last entry pushed
    wire        h_we    = head[13];
    wire [4:0]  h_a     = head[12:8];
    wire [7:0]  h_d     = head[7:0];

    reg        tsel = 1'b0;
    reg  [4:0] t_a = 5'd0, t_rdaddr = 5'd0, t_wraddr = 5'd0;
    reg  [7:0] t_wrdata = 8'd0;
    // clocks since the last issue of any access / of the last access of each class (saturating);
    // kept per class: a FETCH two accesses back can still be in flight
    reg  [3:0] since = 4'd15, since_fetch = 4'd15, since_fx = 4'd15, since_ctrl = 4'd15, since_spi = 4'd15;
    reg        rd_now = 1'b0;
    reg  [5:0] rhist [0:N_FX];                          // issued pointer, delayed (done pointer)
    integer    hi;
    initial for (hi = 0; hi <= N_FX; hi = hi + 1) rhist[hi] = 6'd0;

    localparam C_SIMPLE = 2'd0, C_FETCH = 2'd1, C_FX = 2'd2, C_CTRL = 2'd3;
    wire h_data  = (h_a == 5'h03) || (h_a == 5'h04);
    wire h_addrw = h_we && (h_a <= 5'h02);
    wire h_fxreg = (h_a >= 5'h09) && (h_a <= 5'h0C) && (dc_select >= 6'd2);
    wire h_spi   = (h_a == 5'h1E);
    wire [1:0] h_class = (h_fxreg || ((fx_mode != 2'd0) && (h_data || h_addrw))) ? C_FX :
                         (h_data || h_addrw) ? C_FETCH :
                         (h_we && h_a == 5'h05) ? C_CTRL : C_SIMPLE;
    wire spacing_ok = (since >= 4'd1) && (since_ctrl >= N_CTRL[3:0]) && (since_fx >= N_FX[3:0]) &&
                      (since_fetch >= (h_we ? N_W[3:0] : N_R[3:0]));
    wire spi_ok     = !h_spi || (!spi_busy && since_spi >= N_SPI[3:0]);
    wire issue      = !f_empty && !flush && !slow_busy && spacing_ok && spi_ok;
    wire settled    = f_empty && (since >= N_FX[3:0]) && !rd_now;

    always @(posedge clk25) begin
        wg_s0 <= wptr_g; wg_s1 <= wg_s0;
        rst_s <= {rst_s[0], rst_in};
        t_read <= 1'b0; t_write <= 1'b0;
        if (since != 4'd15)       since       <= since + 4'd1;
        if (since_fetch != 4'd15) since_fetch <= since_fetch + 4'd1;
        if (since_fx != 4'd15)    since_fx    <= since_fx + 4'd1;
        if (since_ctrl != 4'd15)  since_ctrl  <= since_ctrl + 4'd1;
        if (since_spi != 4'd15)   since_spi   <= since_spi + 4'd1;
        if (rd_now) begin                                   // the read's act edge: sample the mux
            rd_now    <= 1'b0;
            rd_data25 <= bus_rddata;
            rd_tog25  <= !rd_tog25;
        end
        if (flush && !f_empty) begin                        // machine reset: discard, answer a read
            rptr   <= wptr25;
            rptr_g <= b2g(wptr25);
            if (!last[13]) begin rd_data25 <= 8'h00; rd_tog25 <= !rd_tog25; end
        end
        if (issue) begin
            rptr   <= rptr + 6'd1;
            rptr_g <= b2g(rptr + 6'd1);
            since  <= 4'd1;
            if (h_class == C_FETCH) since_fetch <= 4'd1;
            if (h_class == C_FX)    since_fx    <= 4'd1;
            if (h_class == C_CTRL)  since_ctrl  <= 4'd1;
            if (h_spi)              since_spi   <= 4'd1;
            tsel   <= 1'b1;
            if (h_we) begin
                t_write <= 1'b1; t_wraddr <= h_a; t_wrdata <= h_d;
            end else begin
                t_read <= 1'b1; t_rdaddr <= h_a; t_a <= h_a; rd_now <= 1'b1;
            end
        end
        rhist[0] <= rptr;
        for (hi = 1; hi <= N_FX; hi = hi + 1) rhist[hi] <= rhist[hi - 1];
        done_g <= b2g(rhist[N_FX]);
        if (settled) tsel <= 1'b0;
    end

    assign bus_a      = tsel ? t_a      : slow_a;
    assign bus_rdaddr = tsel ? t_rdaddr : slow_rdaddr;
    assign bus_wraddr = tsel ? t_wraddr : slow_wraddr;
    assign bus_wrdata = tsel ? t_wrdata : slow_wrdata;
`ifdef VERA65_CTL_NO_PORTB
    assign port_b     = 1'b0;     // failing control of the picture test only: the bus on VERA's single port
`else
    assign port_b     = tsel;
`endif
endmodule

`default_nettype wire
